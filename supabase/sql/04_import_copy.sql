-- 04: copy the imported CSV text into the real tables. Run after the CSV upload.
-- Safe to re-run before switch-over: it empties the real tables and copies again.
-- If any value cannot be read, nothing changes and the error names the value.
begin;

do $$ begin
  if exists (select 1 from app.meta where key = 'live' and value = 'yes') then
    raise exception 'The shop is marked live. This import would wipe real data, so it is blocked.';
  end if;
end $$;

create or replace function import.txt(v text) returns text language sql immutable set search_path = '' as
$$ select trim(coalesce(v, '')) $$;

create or replace function import.num(v text) returns numeric language plpgsql immutable set search_path = '' as $$
declare s text := regexp_replace(coalesce(v, ''), '[,₹ ]', '', 'g');
begin
  if s = '' then return null; end if;
  return s::numeric;
exception when others then raise exception 'Not a number: "%"', v;
end $$;

-- accepts only yyyy-mm-dd, optionally with a time, read as India time (see the guide, step 6)
create or replace function import.ts(v text) returns timestamptz language plpgsql stable set search_path = '' as $$
declare s text := trim(coalesce(v, ''));
begin
  if s = '' then return null; end if;
  if s !~ '^\d{4}-\d{2}-\d{2}([ T]\d{1,2}:\d{2}(:\d{2}(\.\d+)?)?)?$' then
    raise exception 'Date "%" is not yyyy-mm-dd hh:mm:ss. Re-format the column in Sheets and import again.', v;
  end if;
  return s::timestamp at time zone 'Asia/Kolkata';
end $$;

create or replace function import.polygon(v text) returns jsonb language plpgsql immutable set search_path = '' as $$
declare j jsonb;
begin
  if trim(coalesce(v, '')) = '' then return null; end if;
  j := v::jsonb;
  if jsonb_typeof(j) = 'object' then
    return coalesce(j -> 'coordinates', j -> 'geometry' -> 'coordinates');
  end if;
  return j;
exception when others then raise exception 'A zone shape could not be read: %...', left(v, 60);
end $$;

truncate app.settings, app.categories, app.items, app.zones, app.sessions, app.addresses, app.customers,
         app.order_lines, app.orders, app.payments, app.topups, app.adjustments, app.waitlist, app.login_failures
         restart identity;

insert into app.settings (key, value, notes)
select distinct on (import.txt("Key")) import.txt("Key"), import.txt("Value"), import.txt("Notes")
  from import.settings where import.txt("Key") <> ''
 order by import.txt("Key"), _row desc;

insert into app.categories (name, te, icon, image, sort)
select import.txt("Category"), import.txt("Telugu"), import.txt("Icon"), import.txt("Image"),
       coalesce(import.num("Sort"), 0)::int
  from import.categories where import.txt("Category") <> '';

insert into app.items (id, te, en, unit, step, min_qty, max_qty, price, available, sort, icon, image, category,
                       translit, tags, pack_note, off1kg_pct, off2kg_pct)
select import.txt("ID"), import.txt("Telugu"), import.txt("English"), coalesce(nullif(import.txt("Unit"), ''), 'kg'),
       coalesce(nullif(import.num("Step"), 0), 1),
       coalesce(nullif(import.num("Min"), 0), nullif(import.num("Step"), 0), 1),
       coalesce(nullif(import.num("Max"), 0), 10),
       coalesce(import.num("Price"), 0), import.txt("Available") ilike 'y%',
       coalesce(import.num("Sort"), 0)::int, import.txt("Icon"), import.txt("Image"), import.txt("Category"),
       import.txt("Translit"), import.txt("Tags"), import.txt("PackNote"),
       coalesce(import.num("Off1kgPct"), 0), coalesce(import.num("Off2kgPct"), 0)
  from import.items where import.txt("ID") <> '';

insert into app.zones (name, max_km, min_order, delivery_fee, free_above, tier, active, polygon, notes)
select import.txt("Zone"), coalesce(import.num("MaxKm"), 0), coalesce(import.num("MinOrder"), 0),
       coalesce(import.num("DeliveryFee"), 0), coalesce(import.num("FreeAbove"), 0),
       coalesce(nullif(import.num("Tier"), 0), 99)::int, upper(import.txt("Active")) <> 'N',
       import.polygon("Polygon"), import.txt("Notes")
  from import.zones where import.txt("Zone") <> '';

-- if a phone appears twice, the first row wins (that is the one the app uses today)
insert into app.customers (phone, name, pin_hash, pin_fails, joined)
select distinct on (app.norm_phone("Phone"))
       app.norm_phone("Phone"), import.txt("Name"),
       case when import.txt("PinHash") <> '' then app.hash_pin(lower(import.txt("PinHash"))) end,
       coalesce(import.num("PinFails"), 0)::int, coalesce(import.ts("Joined"), now())
  from import.customers where app.norm_phone("Phone") ~ '^[0-9]{10}$'
 order by app.norm_phone("Phone"), _row;

-- existing logins, so customers are not logged out (skipped if you did not upload Sessions)
insert into app.sessions (token_hash, phone, created_at)
select app.sha256_hex(s.token), s.phone, s.created
  from (select import.txt("Token") as token, app.norm_phone("Phone") as phone,
               coalesce(import.ts("Created"), now()) as created from import.sessions
        union all
        select import.txt("Token"), app.norm_phone("Phone"), now() from import.customers) s
 where length(s.token) >= 20 and exists (select 1 from app.customers c where c.phone = s.phone)
on conflict (token_hash) do nothing;

insert into app.addresses (id, phone, label, lat, lng, flat, landmark, leave_at, receiver_name, receiver_phone,
                           distance_km, zone, active, created_at)
select import.txt("AddrID"), app.norm_phone("Phone"), coalesce(nullif(import.txt("Label"), ''), 'Home'),
       import.num("Lat"), import.num("Lng"), import.txt("Flat"), import.txt("Landmark"),
       coalesce(nullif(import.txt("LeaveAt"), ''), 'At door'), import.txt("ReceiverName"),
       app.norm_phone("ReceiverPhone"), import.num("DistanceKm"), import.txt("Zone"),
       import.txt("Active") <> 'N', coalesce(import.ts("Created"), now())
  from import.addresses a
 where import.txt("AddrID") <> '' and import.num("Lat") is not null and import.num("Lng") is not null
   and exists (select 1 from app.customers c where c.phone = app.norm_phone(a."Phone"));

-- one order header per OrderID (from its first row) ...
insert into app.orders (id, placed_at, delivery_date, phone, name, addr_id, label, address, landmark, leave_at,
                        receiver, receiver_phone, lat, lng, distance_km, zone, pay_id, pay_mode)
select distinct on (import.txt("OrderID"))
       import.txt("OrderID"), coalesce(import.ts("PlacedAt"), now()), (import.ts("DeliveryDate") at time zone 'Asia/Kolkata')::date,
       app.norm_phone("Phone"), import.txt("Name"), import.txt("AddrID"),
       coalesce(nullif(import.txt("Label"), ''), import.txt("Area")), import.txt("Address"),
       import.txt("Landmark"), import.txt("LeaveAt"), import.txt("Receiver"), app.norm_phone("ReceiverPhone"),
       import.num("Lat"), import.num("Lng"), import.num("DistanceKm"), import.txt("Zone"),
       import.txt("PayID"), import.txt("PayMode")
  from import.orders where import.txt("OrderID") <> ''
 order by import.txt("OrderID"), _row;

-- ... and one line per row
insert into app.order_lines (order_id, line_no, item_id, item, qty, unit, price, line_total, list_total,
                             discount_pct, status)
select import.txt("OrderID"), row_number() over (partition by import.txt("OrderID") order by _row),
       import.txt("ItemID"), import.txt("Item"), coalesce(import.num("Qty"), 0), import.txt("Unit"),
       coalesce(import.num("Price"), 0), coalesce(import.num("LineTotal"), 0), import.num("ListTotal"),
       coalesce(import.num("DiscountPct"), 0), coalesce(nullif(import.txt("Status"), ''), 'Placed')
  from import.orders where import.txt("OrderID") <> '';

insert into app.payments (id, kind, order_id, phone, name, created_at, due, payable, status, tapped_at, note)
select import.txt("PayID"), import.txt("Kind"), import.txt("OrderID"), app.norm_phone("Phone"), import.txt("Name"),
       coalesce(import.ts("Created"), now()), coalesce(import.num("Due"), 0), coalesce(import.num("Payable"), 0),
       coalesce(nullif(import.txt("Status"), ''), 'Unpaid'), import.ts("TappedAt"), import.txt("Note")
  from import.payments where import.txt("PayID") <> '';

insert into app.topups (created_at, phone, name, amount, utr, status, note)
select coalesce(import.ts("Time"), now()), app.norm_phone("Phone"), import.txt("Name"),
       coalesce(import.num("Amount"), 0), import.txt("UTR"),
       coalesce(nullif(import.txt("Status"), ''), 'Pending'), import.txt("Note")
  from import.topups where app.norm_phone("Phone") <> '' order by _row;

insert into app.adjustments (created_at, phone, amount, reason)
select coalesce(import.ts("Time"), now()), app.norm_phone("Phone"), coalesce(import.num("Amount"), 0),
       import.txt("Reason")
  from import.adjustments where app.norm_phone("Phone") <> '' order by _row;

insert into app.waitlist (created_at, name, phone, lat, lng, distance_km, note)
select coalesce(import.ts("Time"), now()), import.txt("Name"), app.norm_phone("Phone"), import.num("Lat"),
       import.num("Lng"), import.num("DistanceKm"), import.txt("Note")
  from import.waitlist where app.norm_phone("Phone") <> '' order by _row;

commit;

-- 07: the functions your Google Sheet uses. Only the secret server key can call them. Safe to re-run.
-- Run after 06.
begin;

create or replace function app.s(r jsonb, k text) returns text language sql immutable set search_path = '' as
$$ select trim(coalesce(r ->> k, '')) $$;

create or replace function app.n(r jsonb, k text) returns numeric language plpgsql immutable set search_path = '' as $$
declare v text := regexp_replace(coalesce(r ->> k, ''), '[,₹ ]', '', 'g');
begin
  if v = '' then return null; end if;
  return v::numeric;
exception when others then
  raise exception '"%" is not a number (column %, row %)', r ->> k, k, coalesce(r ->> '_row', '?');
end $$;

create or replace function app.sheet_time(v timestamptz) returns text language sql stable set search_path = '' as
$$ select coalesce(to_char(v at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '') $$;

-- "Publish prices": replaces settings, categories, items and zones with what the Sheet holds, all or nothing
create or replace function public.sync_publish(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_items int;
begin
  if coalesce(jsonb_array_length(p -> 'items'), 0) = 0 or coalesce(jsonb_array_length(p -> 'settings'), 0) = 0
     or coalesce(jsonb_array_length(p -> 'zones'), 0) = 0 then
    raise exception 'Items, Settings or Zones is empty, so nothing was published.';
  end if;

  delete from app.settings where true;
  insert into app.settings (key, value, notes)
  select distinct on (app.s(r, 'Key')) app.s(r, 'Key'), app.s(r, 'Value'), app.s(r, 'Notes')
    from jsonb_array_elements(p -> 'settings') with ordinality x(r, n)
   where app.s(r, 'Key') <> '' order by app.s(r, 'Key'), n desc;

  delete from app.categories where true;
  insert into app.categories (name, te, icon, image, sort)
  select app.s(r, 'Category'), app.s(r, 'Telugu'), app.s(r, 'Icon'), app.s(r, 'Image'), coalesce(app.n(r, 'Sort'), 0)::int
    from jsonb_array_elements(coalesce(p -> 'categories', '[]'::jsonb)) r where app.s(r, 'Category') <> '';

  delete from app.items where true;
  insert into app.items (id, te, en, unit, step, min_qty, max_qty, price, available, sort, icon, image, category,
                         translit, tags, pack_note, off1kg_pct, off2kg_pct)
  select app.s(r, 'ID'), app.s(r, 'Telugu'), app.s(r, 'English'), coalesce(nullif(app.s(r, 'Unit'), ''), 'kg'),
         coalesce(nullif(app.n(r, 'Step'), 0), 1),
         coalesce(nullif(app.n(r, 'Min'), 0), nullif(app.n(r, 'Step'), 0), 1),
         coalesce(nullif(app.n(r, 'Max'), 0), 10), coalesce(app.n(r, 'Price'), 0), app.s(r, 'Available') ilike 'y%',
         coalesce(app.n(r, 'Sort'), 0)::int, app.s(r, 'Icon'), app.s(r, 'Image'), app.s(r, 'Category'),
         app.s(r, 'Translit'), app.s(r, 'Tags'), app.s(r, 'PackNote'),
         coalesce(app.n(r, 'Off1kgPct'), 0), coalesce(app.n(r, 'Off2kgPct'), 0)
    from jsonb_array_elements(p -> 'items') r where app.s(r, 'ID') <> '';
  get diagnostics v_items = row_count;

  delete from app.zones where true;
  insert into app.zones (name, max_km, min_order, delivery_fee, free_above, tier, active, polygon, notes)
  select app.s(r, 'Zone'), coalesce(app.n(r, 'MaxKm'), 0), coalesce(app.n(r, 'MinOrder'), 0),
         coalesce(app.n(r, 'DeliveryFee'), 0), coalesce(app.n(r, 'FreeAbove'), 0),
         coalesce(nullif(app.n(r, 'Tier'), 0), 99)::int, upper(app.s(r, 'Active')) <> 'N',
         case when app.s(r, 'Polygon') = '' then null
              when jsonb_typeof(app.s(r, 'Polygon')::jsonb) = 'object'
                then coalesce(app.s(r, 'Polygon')::jsonb -> 'coordinates',
                              app.s(r, 'Polygon')::jsonb -> 'geometry' -> 'coordinates')
              else app.s(r, 'Polygon')::jsonb end,
         app.s(r, 'Notes')
    from jsonb_array_elements(p -> 'zones') r where app.s(r, 'Zone') <> '';

  return jsonb_build_object('items', v_items);
end $$;

-- "Send to app": order status, payment status and note
create or replace function public.sync_status(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb; v_pay int := 0; v_lines int := 0; v_missing jsonb := '[]'::jsonb; v_n int;
begin
  for r in select * from jsonb_array_elements(coalesce(p -> 'payments', '[]'::jsonb)) loop
    update app.payments x set status = app.s(r, 'status'), note = app.s(r, 'note')
     where x.id = app.s(r, 'id');
    get diagnostics v_n = row_count;
    v_pay := v_pay + v_n;
    if v_n = 0 then v_missing := v_missing || to_jsonb(app.s(r, 'id')); end if;
  end loop;
  for r in select * from jsonb_array_elements(coalesce(p -> 'lines', '[]'::jsonb)) loop
    update app.order_lines x set status = app.s(r, 'status')
     where x.order_id = app.s(r, 'orderId') and x.item_id = app.s(r, 'itemId');
    get diagnostics v_n = row_count;
    v_lines := v_lines + v_n;
    if v_n = 0 then v_missing := v_missing || to_jsonb(app.s(r, 'orderId') || ' ' || app.s(r, 'itemId'));
    else update app.orders o set updated_at = now() where o.id = app.s(r, 'orderId'); end if;
  end loop;
  return jsonb_build_object('payments', v_pay, 'lines', v_lines, 'missing', v_missing);
end $$;

-- the Adjustments tab is the master: the app's list becomes exactly the Sheet's list
create or replace function public.sync_adjustments(p jsonb, p_allow_empty boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_n int := coalesce(jsonb_array_length(p), 0);
begin
  if v_n = 0 and not p_allow_empty and exists (select 1 from app.adjustments) then
    raise exception 'The Adjustments tab is empty but the app has adjustments. Nothing was changed.';
  end if;
  delete from app.adjustments a
   where a.sheet_key is null or a.sheet_key not in (select app.s(r, 'key') from jsonb_array_elements(p) r);
  insert into app.adjustments (sheet_key, created_at, phone, amount, reason)
  select app.s(r, 'key'), coalesce(nullif(app.s(r, 'time'), '')::timestamptz, now()),
         app.norm_phone(r ->> 'phone'), coalesce(app.n(r, 'amount'), 0), app.s(r, 'reason')
    from jsonb_array_elements(p) r
  on conflict (sheet_key) do update
    set created_at = excluded.created_at, phone = excluded.phone, amount = excluded.amount, reason = excluded.reason;
  return jsonb_build_object('adjustments', v_n);
end $$;

-- everything that changed since p_since, shaped like your Sheet tabs. PINs are never sent.
-- (needs 08_feedback.sql and 10_riders.sql run first)
create or replace function public.sync_pull(p_since timestamptz default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_since timestamptz := coalesce(p_since, '2000-01-01'::timestamptz); v_now timestamptz := now(); v_out jsonb;
begin
  select jsonb_build_object(
    'now', app.sheet_time(v_now),
    'orders', (select coalesce(jsonb_agg(jsonb_build_object(
        'OrderID', o.id, 'PlacedAt', app.sheet_time(o.placed_at), 'DeliveryDate', o.delivery_date, 'Phone', o.phone,
        'Name', o.name, 'Area', o.label, 'Address', o.address, 'ItemID', l.item_id, 'Item', l.item, 'Qty', l.qty,
        'Unit', l.unit, 'Price', l.price, 'LineTotal', l.line_total, 'Status', l.status, 'AddrID', o.addr_id,
        'Label', o.label, 'Landmark', o.landmark, 'LeaveAt', o.leave_at, 'Receiver', o.receiver,
        'ReceiverPhone', o.receiver_phone, 'Lat', o.lat, 'Lng', o.lng, 'DistanceKm', o.distance_km, 'Zone', o.zone,
        'MapLink', case when o.lat is null then ''
                   else 'https://www.google.com/maps/search/?api=1&query=' || o.lat || ',' || o.lng end,
        'ListTotal', l.list_total, 'DiscountPct', case when l.item_id = 'FEE' then null else l.discount_pct end,
        'PayID', o.pay_id, 'PayMode', o.pay_mode,
        'DeliveredAt', app.sheet_time(o.delivered_at), 'Rider', o.route, 'Issue', o.issue) order by o.placed_at, o.id, l.line_no), '[]'::jsonb)
      from app.orders o join app.order_lines l on l.order_id = o.id
     where o.updated_at >= v_since
        or exists (select 1 from app.order_lines m where m.order_id = o.id and m.updated_at >= v_since)),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
        'PayID', p.id, 'Kind', p.kind, 'OrderID', p.order_id, 'Phone', p.phone, 'Name', p.name,
        'Created', app.sheet_time(p.created_at), 'Due', p.due, 'Payable', p.payable, 'Status', p.status,
        'TappedAt', app.sheet_time(p.tapped_at), 'Note', p.note) order by p.created_at, p.id), '[]'::jsonb)
      from app.payments p where p.updated_at >= v_since),
    'customers', (select coalesce(jsonb_agg(jsonb_build_object(
        'Phone', c.phone, 'Name', c.name, 'Joined', app.sheet_time(c.joined), 'PinFails', c.pin_fails)
        order by c.joined, c.phone), '[]'::jsonb)
      from app.customers c where c.updated_at >= v_since),
    'addresses', (select coalesce(jsonb_agg(jsonb_build_object(
        'AddrID', a.id, 'Phone', a.phone, 'Label', a.label, 'Lat', a.lat, 'Lng', a.lng, 'Flat', a.flat,
        'Landmark', a.landmark, 'LeaveAt', a.leave_at, 'ReceiverName', a.receiver_name,
        'ReceiverPhone', a.receiver_phone, 'DistanceKm', a.distance_km, 'Zone', a.zone,
        'Active', case when a.active then 'Y' else 'N' end, 'Created', app.sheet_time(a.created_at))
        order by a.created_at, a.id), '[]'::jsonb)
      from app.addresses a where a.updated_at >= v_since),
    'waitlist', (select coalesce(jsonb_agg(jsonb_build_object(
        'Time', app.sheet_time(w.created_at), 'Name', w.name, 'Phone', w.phone, 'Lat', w.lat, 'Lng', w.lng,
        'DistanceKm', w.distance_km, 'Note', w.note) order by w.id), '[]'::jsonb)
      from app.waitlist w where w.created_at >= v_since),
    'feedback', (select coalesce(jsonb_agg(jsonb_build_object(
        'FbID', f.id::text, 'Time', app.sheet_time(f.created_at), 'Phone', f.phone, 'Name', f.name,
        'OrderID', f.order_id, 'Rating', f.rating, 'Tags', f.tags, 'Comment', f.comment,
        'CallMe', case when f.call_me then 'Y' else '' end) order by f.id), '[]'::jsonb)
      from app.feedback f where f.updated_at >= v_since)
  ) into v_out;
  return v_out;
end $$;

-- unlock after 5 wrong tries (the PIN stays the same)
drop function if exists public.sync_pin(text, boolean);  -- earlier version
create or replace function public.sync_unlock(p_phone text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update app.customers c set pin_fails = 0 where c.phone = app.norm_phone(p_phone);
  if not found then raise exception 'No customer with this number.'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- forgotten PIN: a random temporary one, valid 24 hours; logs the customer out everywhere
create or replace function public.sync_temp_pin(p_phone text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); v_name text; v_pin text;
begin
  v_pin := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 10000)::text, 4, '0');
  update app.customers c set pin_hash = app.hash_pin(app.pin_digest(v_phone, v_pin)), pin_fails = 0,
         temp_pin = true, temp_pin_expires = now() + interval '24 hours'
   where c.phone = v_phone returning c.name into v_name;
  if not found then raise exception 'No customer with this number.'; end if;
  delete from app.sessions s where s.phone = v_phone;
  return jsonb_build_object('pin', v_pin, 'name', v_name, 'phone', v_phone);
end $$;

create or replace function public.sync_go_live() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update app.meta set value = 'yes' where key = 'live';
  return jsonb_build_object('live', true);
end $$;

create or replace function public.keep_alive() returns jsonb
language sql security definer set search_path = '' as
$$ select jsonb_build_object('now', now(), 'items', (select count(*) from app.items)) $$;

/* ---------- only the secret server key may call these ---------- */
revoke execute on all functions in schema app from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
do $$
declare f text;
begin
  foreach f in array array['sync_publish(jsonb)', 'sync_status(jsonb)', 'sync_adjustments(jsonb,boolean)',
    'sync_pull(timestamptz)', 'sync_unlock(text)', 'sync_temp_pin(text)', 'sync_go_live()', 'keep_alive()'] loop
    execute 'revoke execute on function public.' || f || ' from public, anon, authenticated';
    execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;

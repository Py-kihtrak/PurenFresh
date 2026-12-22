-- 10: riders, delivery stops and the QR code on each bag. Run after 09. Safe to re-run.
-- Then re-run 07 (its sync_pull sends the new order columns to the Sheet).
-- Riders sign in with phone + PIN like customers, but in their own tables: a rider is never a customer login.
-- A rider sees only their own stops, only for today (Asia/Kolkata), and never any payment or total.
begin;

/* ---------- tables ---------- */
create table if not exists app.riders (
  phone            text primary key check (phone ~ '^[0-9]{10}$'),
  name             text not null default '',
  pin_hash         text,                 -- bcrypt of app.pin_digest, same as customers
  pin_fails        int  not null default 0,
  temp_pin         boolean not null default false,
  temp_pin_expires timestamptz,
  active           boolean not null default true,
  updated_at       timestamptz not null default now()
);

create table if not exists app.rider_sessions (
  token_hash   text primary key,         -- only a fingerprint of the sign-in token
  phone        text not null references app.riders(phone) on delete cascade,
  created_at   timestamptz not null default now(),
  last_used_at timestamptz not null default now()
);
create index if not exists rider_sessions_phone_idx on app.rider_sessions (phone);

alter table app.riders enable row level security;
alter table app.rider_sessions enable row level security;
drop trigger if exists touch on app.riders;
create trigger touch before update on app.riders for each row execute function app.touch();
grant all on app.riders, app.rider_sessions to service_role;

alter table app.orders add column if not exists qr_code      text;
alter table app.orders add column if not exists rider        text not null default '';  -- rider's phone, '' = none
alter table app.orders add column if not exists route        text not null default '';  -- the Routes tab's name for it
alter table app.orders add column if not exists stop_no      int;
alter table app.orders add column if not exists bags         int  not null default 1;
alter table app.orders add column if not exists delivered_at timestamptz;
alter table app.orders add column if not exists delivered_by text not null default '';
alter table app.orders add column if not exists issue        text not null default '';
alter table app.orders add column if not exists issue_at     timestamptz;
create unique index if not exists orders_qr_code_key on app.orders (qr_code);
create index if not exists orders_rider_date_idx on app.orders (rider, delivery_date);

/* ---------- helpers ---------- */
create or replace function app.today() returns date language sql stable set search_path = '' as
$$ select (now() at time zone 'Asia/Kolkata')::date $$;

-- 8 random characters from 32 that cannot be misread (no 0, 1, I, O): about 10^12 codes, never sequential
create or replace function app.new_qr() returns text language plpgsql volatile set search_path = '' as $$
declare a text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; b bytea; v text; i int;
begin
  loop
    b := extensions.gen_random_bytes(8); v := '';
    for i in 0..7 loop v := v || substr(a, 1 + get_byte(b, i) % 32, 1); end loop;
    exit when not exists (select 1 from app.orders o where o.qr_code = v);
  end loop;
  return v;
end $$;

alter table app.orders alter column qr_code set default app.new_qr();
-- open orders get a code now; delivered and cancelled history does not need one
update app.orders o set qr_code = app.new_qr()
 where o.qr_code is null and exists (select 1 from app.order_lines l where l.order_id = o.id and l.status = 'Placed');

-- Placed, Delivered or Cancelled for the whole order (the delivery fee line does not count)
create or replace function app.order_state(p_id text) returns text language sql stable set search_path = '' as
$$ select case when bool_or(l.status = 'Delivered') then 'Delivered' when bool_or(l.status = 'Placed') then 'Placed' else 'Cancelled' end
     from app.order_lines l where l.order_id = p_id and l.item_id <> 'FEE' and l.status <> 'Replaced' $$;

-- still to do for the rider: not delivered, and either no issue or "Not home - try later"
create or replace function app.stop_pending(o app.orders) returns boolean language sql stable set search_path = '' as
$$ select app.order_state(o.id) = 'Placed' and (o.issue = '' or o.issue like 'Not home%') $$;

-- one stop as the rider sees it: no payment, no prices, no totals
create or replace function app.stop_json(o app.orders) returns jsonb language sql stable set search_path = '' as $$
select jsonb_build_object(
  'id', o.id, 'qr', o.qr_code, 'stop', o.stop_no, 'route', o.route, 'date', o.delivery_date,
  'receiver', o.receiver, 'rphone', o.receiver_phone, 'flat', o.address, 'landmark', o.landmark,
  'leave', o.leave_at, 'place', o.label, 'lat', o.lat, 'lng', o.lng, 'bags', o.bags,
  'status', app.order_state(o.id), 'pending', app.stop_pending(o),
  'deliveredAt', case when o.delivered_at is null then null else app.ms(o.delivered_at) end,
  'issue', o.issue, 'issueAt', case when o.issue_at is null then null else app.ms(o.issue_at) end,
  'items', coalesce((select jsonb_agg(jsonb_build_object('item', l.item, 'te', coalesce(i.te, ''), 'qty', l.qty, 'unit', l.unit)
                                      order by l.line_no)
                       from app.order_lines l left join app.items i on i.id = l.item_id
                      where l.order_id = o.id and l.item_id <> 'FEE' and l.status not in ('Replaced', 'Cancelled')), '[]'::jsonb)) $$;

-- the rider's stops for today: stop order, with "Not home" ones moved to the end
create or replace function app.rider_stops(p_phone text) returns setof app.orders language sql stable set search_path = '' as $$
select o.* from app.orders o
 where o.rider = p_phone and o.delivery_date = app.today() and o.stop_no is not null
 order by (o.issue like 'Not home%' and o.delivered_at is null), case when o.issue like 'Not home%' then o.issue_at end nulls first,
          o.stop_no, o.id $$;

create or replace function app.rider_today(p_phone text) returns jsonb language sql stable set search_path = '' as $$
select jsonb_build_object(
  'name', (select r.name from app.riders r where r.phone = p_phone),
  'mustChangePin', (select r.temp_pin from app.riders r where r.phone = p_phone),
  'date', app.today(), 'now', app.ms(now()), 'undoMins', 10,
  'route', coalesce((select s.route from app.rider_stops(p_phone) s where s.route <> '' limit 1), ''),
  'stops', coalesce((select jsonb_agg(app.stop_json(s)) from app.rider_stops(p_phone) s), '[]'::jsonb)) $$;

-- true if this token belongs to this active rider and was used in the last 30 days
create or replace function app.check_rider(p_phone text, p_token text) returns boolean
language plpgsql volatile set search_path = '' as $$
begin
  update app.rider_sessions s set last_used_at = now()
   where s.token_hash = app.sha256_hex(coalesce(p_token, '')) and s.phone = p_phone
     and s.last_used_at > now() - interval '30 days'
     and exists (select 1 from app.riders r where r.phone = p_phone and r.active);
  return found;
end $$;

create or replace function app.require_rider(p_phone text, p_token text) returns void
language plpgsql volatile set search_path = '' as $$
begin
  if not coalesce(app.check_rider(p_phone, p_token), false) then raise exception 'Please sign in again.'; end if;
end $$;

-- an order on this rider's route today, locked for the change
create or replace function app.rider_order(p_phone text, p_order_id text) returns app.orders
language plpgsql volatile set search_path = '' as $$
declare o app.orders%rowtype;
begin
  select * into o from app.orders x
   where x.id = p_order_id and x.rider = p_phone and x.delivery_date = app.today() for update;
  if not found then raise exception 'This order is not on your route today.'; end if;
  return o;
end $$;

/* ---------- functions the rider page calls ---------- */
-- answers {ok:false} instead of raising on a wrong PIN, so the wrong-try counter is kept
create or replace function public.rider_login(p_phone text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p_phone);
  v_key   text := 'rider:' || app.client_ip();
  r       app.riders%rowtype;
  v_fails int;
  v_token text := gen_random_uuid()::text;
begin
  delete from app.login_failures f where f.failed_at < now() - interval '1 day';
  if v_key is not null and (select count(*) from app.login_failures f
       where f.ip = v_key and f.failed_at > now() - interval '1 hour') >= 30 then
    return app.fail('Too many tries. Please wait an hour or call the shop.');
  end if;
  select * into r from app.riders x where x.phone = v_phone for update;
  if not found or not r.active then
    if v_key is not null then insert into app.login_failures (ip) values (v_key); end if;
    return app.fail('This number is not on the riders list. Call the shop.');
  end if;
  if r.pin_hash is null then return app.fail('No PIN yet. Ask the shop for a temporary PIN.'); end if;
  if r.pin_fails >= 5 then return app.fail('Too many wrong tries. Ask the shop for a temporary PIN.'); end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$'
     or extensions.crypt(app.pin_digest(v_phone, p_pin), r.pin_hash) is distinct from r.pin_hash then
    v_fails := r.pin_fails + 1;
    update app.riders x set pin_fails = v_fails where x.phone = v_phone;
    if v_key is not null then insert into app.login_failures (ip) values (v_key); end if;
    return app.fail(case when v_fails >= 5 then 'Too many wrong tries. Ask the shop for a temporary PIN.'
                         else 'Wrong PIN. ' || (5 - v_fails) || ' tries left.' end);
  end if;
  if r.temp_pin and r.temp_pin_expires < now() then
    return app.fail('This temporary PIN has expired. Ask the shop for a new one.');
  end if;
  if r.pin_fails > 0 then update app.riders x set pin_fails = 0 where x.phone = v_phone; end if;
  insert into app.rider_sessions (token_hash, phone) values (app.sha256_hex(v_token), v_phone);
  return app.ok(jsonb_build_object('token', v_token, 'today', app.rider_today(v_phone)));
end $$;

-- after signing in with a temporary PIN
create or replace function public.rider_set_pin(p_phone text, p_token text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); r app.riders%rowtype;
begin
  perform app.require_rider(v_phone, p_token);
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then raise exception 'Choose a 4-digit PIN.'; end if;
  select * into r from app.riders x where x.phone = v_phone for update;
  if not r.temp_pin then raise exception 'Ask the shop to change your PIN.'; end if;
  if extensions.crypt(app.pin_digest(v_phone, p_pin), r.pin_hash) = r.pin_hash then
    raise exception 'Choose a PIN different from the temporary one.';
  end if;
  update app.riders x set pin_hash = app.hash_pin(app.pin_digest(v_phone, p_pin)), pin_fails = 0,
         temp_pin = false, temp_pin_expires = null
   where x.phone = v_phone;
  return app.ok(app.rider_today(v_phone));
end $$;

create or replace function public.rider_logout(p_phone text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  delete from app.rider_sessions s
   where s.token_hash = app.sha256_hex(coalesce(p_token, '')) and s.phone = app.norm_phone(p_phone);
  return app.ok(null);
end $$;

create or replace function public.rider_today(p_phone text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  perform app.require_rider(v_phone, p_token);
  return app.ok(app.rider_today(v_phone));
end $$;

-- tapping again after a lost connection is harmless: an order already delivered just answers ok
create or replace function public.rider_deliver(p_phone text, p_token text, p_order_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); o app.orders%rowtype;
begin
  perform app.require_rider(v_phone, p_token);
  o := app.rider_order(v_phone, p_order_id);
  if app.order_state(o.id) = 'Cancelled' then raise exception 'This order was cancelled. Bring it back to the shop.'; end if;
  if o.delivered_at is null then
    update app.order_lines l set status = 'Delivered' where l.order_id = o.id and l.status = 'Placed';
    update app.orders x set delivered_at = now(), delivered_by = v_phone where x.id = o.id;
  end if;
  return app.ok(app.rider_today(v_phone));
end $$;

-- takes back a Delivered tap or a reported issue, within 10 minutes
create or replace function public.rider_undo(p_phone text, p_token text, p_order_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); o app.orders%rowtype;
begin
  perform app.require_rider(v_phone, p_token);
  o := app.rider_order(v_phone, p_order_id);
  if o.delivered_at is not null then
    if o.delivered_by <> v_phone or o.delivered_at < now() - interval '10 minutes' then
      raise exception 'It is too late to undo this. Call the shop.';
    end if;
    update app.order_lines l set status = 'Placed' where l.order_id = o.id and l.status = 'Delivered';
    update app.orders x set delivered_at = null, delivered_by = '' where x.id = o.id;
  elsif o.issue <> '' then
    if o.issue_at < now() - interval '10 minutes' then raise exception 'It is too late to undo this. Call the shop.'; end if;
    update app.orders x set issue = '', issue_at = null where x.id = o.id;
  end if;
  return app.ok(app.rider_today(v_phone));
end $$;

create or replace function public.rider_issue(p_phone text, p_token text, p_order_id text, p_reason text, p_note text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p_phone);
  v_note  text := left(trim(coalesce(p_note, '')), 200);
  o app.orders%rowtype;
begin
  perform app.require_rider(v_phone, p_token);
  if coalesce(p_reason, '') not in ('Not home - try later', 'Refused', 'Damaged', 'Other') then
    raise exception 'Choose a reason.';
  end if;
  if p_reason = 'Other' and v_note = '' then raise exception 'Write what happened.'; end if;
  o := app.rider_order(v_phone, p_order_id);
  if o.delivered_at is not null then raise exception 'This order is already marked delivered. Undo it first.'; end if;
  update app.orders x set issue = p_reason || case when v_note <> '' then ': ' || v_note else '' end, issue_at = now()
   where x.id = o.id;
  return app.ok(app.rider_today(v_phone));
end $$;

/* ---------- the QR code on a bag: /o/<code> ---------- */
-- a signed-in rider gets the stop and warnings; anyone else only the status, a masked name and the flat
create or replace function public.scan_order(p_code text, p_phone text default '', p_token text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_code  text := upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Za-z]', '', 'g'));
  v_phone text := app.norm_phone(p_phone);
  o app.orders%rowtype;
  v_state text; v_mine boolean; v_next app.orders%rowtype;
begin
  if v_phone <> '' and coalesce(app.check_rider(v_phone, p_token), false) then
    select * into o from app.orders x where x.qr_code = v_code;
    if not found then return app.fail('This code is not on any order.'); end if;
    v_state := app.order_state(o.id);
    v_mine := o.rider = v_phone and o.delivery_date = app.today();
    select * into v_next from app.rider_stops(v_phone) s where app.stop_pending(s) limit 1;
    return app.ok(jsonb_build_object('view', 'rider',
      'stop', case when v_mine then app.stop_json(o)
                   else jsonb_build_object('id', o.id, 'stop', o.stop_no, 'route', o.route, 'date', o.delivery_date,
                                           'bags', o.bags, 'status', v_state) end,
      'flags', jsonb_build_object(
        'cancelled', v_state = 'Cancelled',
        'notToday', o.delivery_date <> app.today(),
        'otherRoute', o.rider <> v_phone,
        'otherName', case when o.rider <> v_phone then coalesce((select r.name from app.riders r where r.phone = o.rider),
                                                               nullif(o.route, ''), 'no rider yet') end,
        'wrongStop', v_mine and app.stop_pending(o) and v_next.id is distinct from o.id,
        'nextStop', v_next.stop_no)));
  end if;
  perform app.throttle('scan', 60);
  select * into o from app.orders x where x.qr_code = v_code;
  if not found then return app.fail('This code is not on any order.'); end if;
  return app.ok(jsonb_build_object('view', 'customer', 'code', v_code, 'status', app.order_state(o.id),
    'date', o.delivery_date, 'name', upper(left(coalesce(nullif(o.receiver, ''), o.name), 1)) || '•••', 'flat', o.address));
end $$;

-- the customer's own bill after the last 4 digits of the ordering number; never the address or phone.
-- 5 tries per hour per internet address and per code. Signed in as that customer: no digits needed.
create or replace function public.order_check(p_code text, p_last4 text default '', p_phone text default '', p_token text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_code  text := upper(regexp_replace(coalesce(p_code, ''), '[^0-9A-Za-z]', '', 'g'));
  v_phone text := app.norm_phone(p_phone);
  v_ip    text := app.client_ip();
  o app.orders%rowtype; v_ok boolean := false;
begin
  select * into o from app.orders x where x.qr_code = v_code;
  if found and v_phone <> '' and o.phone = v_phone and coalesce(app.check_session(v_phone, p_token), false) then
    v_ok := true;
  else
    if (v_ip is not null and (select count(*) from app.login_failures f
          where f.ip = 'order_check:' || v_ip and f.failed_at > now() - interval '1 hour') >= 5)
       or (select count(*) from app.login_failures f
          where f.ip = 'order_code:' || v_code and f.failed_at > now() - interval '1 hour') >= 5 then
      return app.fail('Too many tries. Please wait an hour or WhatsApp us.');
    end if;
    if v_ip is not null then insert into app.login_failures (ip) values ('order_check:' || v_ip); end if;
    insert into app.login_failures (ip) values ('order_code:' || v_code);
    v_ok := o.id is not null and coalesce(p_last4, '') ~ '^[0-9]{4}$' and right(o.phone, 4) = p_last4;
  end if;
  if not v_ok then return app.fail('That does not match. Use the last 4 digits of the number the order was placed from.'); end if;
  return app.ok(jsonb_build_object('status', app.order_state(o.id), 'date', o.delivery_date, 'id', o.id,
    'deliveredAt', case when o.delivered_at is null then null else app.ms(o.delivered_at) end,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('item', l.item, 'te', coalesce(i.te, ''), 'qty', l.qty, 'unit', l.unit,
                                                           'total', l.line_total) order by l.line_no)
                         from app.order_lines l left join app.items i on i.id = l.item_id
                        where l.order_id = o.id and l.item_id <> 'FEE' and l.status not in ('Replaced', 'Cancelled')), '[]'::jsonb),
    'fee', coalesce((select sum(l.line_total) from app.order_lines l
                      where l.order_id = o.id and l.item_id = 'FEE' and l.status not in ('Replaced', 'Cancelled')), 0),
    'total', coalesce((select sum(l.line_total) from app.order_lines l
                        where l.order_id = o.id and l.status not in ('Replaced', 'Cancelled')), 0)));
end $$;

/* ---------- functions only your Sheet may call ---------- */
-- "Publish prices": the Riders tab is the list. Riders left out are switched off; their PINs are kept.
create or replace function public.sync_riders(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb; v_phone text; v_seen text[] := '{}'; v_n int := 0;
begin
  for r in select * from jsonb_array_elements(coalesce(p, '[]'::jsonb)) loop
    if app.s(r, 'Phone') = '' and app.s(r, 'Name') = '' then continue; end if;
    v_phone := app.norm_phone(r ->> 'Phone');
    if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Riders tab: "%" is not a 10-digit mobile number.', r ->> 'Phone'; end if;
    if v_phone = any (v_seen) then raise exception 'Riders tab: % is listed twice.', v_phone; end if;
    v_seen := v_seen || v_phone;
    insert into app.riders (phone, name, active) values (v_phone, left(app.s(r, 'Name'), 40), app.s(r, 'Active') ilike 'y%')
    on conflict (phone) do update set name = excluded.name, active = excluded.active;
    v_n := v_n + 1;
  end loop;
  update app.riders x set active = false where x.active and not (x.phone = any (v_seen));
  delete from app.rider_sessions s where not exists (select 1 from app.riders x where x.phone = s.phone and x.active);
  return jsonb_build_object('riders', v_n, 'active', (select count(*) from app.riders x where x.active));
end $$;

-- forgotten PIN: a random temporary one, valid 24 hours; signs the rider out everywhere
create or replace function public.sync_rider_temp_pin(p_phone text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); v_name text; v_pin text;
begin
  v_pin := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 10000)::text, 4, '0');
  update app.riders x set pin_hash = app.hash_pin(app.pin_digest(v_phone, v_pin)), pin_fails = 0,
         temp_pin = true, temp_pin_expires = now() + interval '24 hours'
   where x.phone = v_phone and x.active returning x.name into v_name;
  if not found then raise exception 'No active rider with this number. Add them to the Riders tab and Publish prices first.'; end if;
  delete from app.rider_sessions s where s.phone = v_phone;
  return jsonb_build_object('pin', v_pin, 'name', v_name, 'phone', v_phone);
end $$;

-- "Send to riders": p = {date, stops:[{id, rider (phone or ''), route, stop, bags}]}.
-- Orders of that date left out lose their rider and stop. Answers each order's QR code for the labels.
create or replace function public.sync_routes(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_date date := nullif(app.s(p, 'date'), '')::date;
  r jsonb; v_rider text; v_qr text; v_codes jsonb := '{}'::jsonb; v_missing jsonb := '[]'::jsonb;
begin
  if v_date is null then raise exception 'No delivery date was sent.'; end if;
  update app.orders o set rider = '', route = '', stop_no = null
   where o.delivery_date = v_date and (o.rider <> '' or o.route <> '' or o.stop_no is not null)
     and o.id not in (select app.s(x, 'id') from jsonb_array_elements(coalesce(p -> 'stops', '[]'::jsonb)) x);
  for r in select * from jsonb_array_elements(coalesce(p -> 'stops', '[]'::jsonb)) loop
    v_rider := app.norm_phone(r ->> 'rider');
    if v_rider <> '' and not exists (select 1 from app.riders x where x.phone = v_rider and x.active) then
      raise exception 'Rider % is not an active rider. Check the Riders tab and Publish prices.', v_rider;
    end if;
    update app.orders o set rider = v_rider, route = left(app.s(r, 'route'), 40),
           stop_no = nullif(app.n(r, 'stop'), 0)::int,
           bags = greatest(1, least(20, coalesce(app.n(r, 'bags'), 1)::int)),
           qr_code = coalesce(o.qr_code, app.new_qr())
     where o.id = app.s(r, 'id') and o.delivery_date = v_date
    returning o.qr_code into v_qr;
    if found then v_codes := v_codes || jsonb_build_object(app.s(r, 'id'), v_qr);
    else v_missing := v_missing || to_jsonb(app.s(r, 'id')); end if;
  end loop;
  return jsonb_build_object('sent', (select count(*) from jsonb_object_keys(v_codes)), 'qr', v_codes, 'missing', v_missing);
end $$;

/* ---------- who may call what ---------- */
revoke execute on all functions in schema app from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
do $$
declare f text;
begin
  foreach f in array array['rider_login(text,text)', 'rider_set_pin(text,text,text)', 'rider_logout(text,text)',
    'rider_today(text,text)', 'rider_deliver(text,text,text)', 'rider_undo(text,text,text)',
    'rider_issue(text,text,text,text,text)', 'scan_order(text,text,text)', 'order_check(text,text,text,text)'] loop
    execute 'revoke execute on function public.' || f || ' from public';
    execute 'grant execute on function public.' || f || ' to anon, authenticated, service_role';
  end loop;
  foreach f in array array['sync_riders(jsonb)', 'sync_rider_temp_pin(text)', 'sync_routes(jsonb)'] loop
    execute 'revoke execute on function public.' || f || ' from public, anon, authenticated';
    execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;

-- 06: the shop's rules (moved from Code.gs) and the functions the website calls. Safe to re-run.
-- Run after 05. Public functions answer {ok:true,data:...}. Problems are raised as plain messages,
-- which also undoes any half-done work.
begin;

-- temporary PINs (given from the Sheet) must be changed by the customer and stop working after 24 hours
alter table app.customers add column if not exists temp_pin boolean not null default false;
alter table app.customers add column if not exists temp_pin_expires timestamptz;

create or replace function app.ok(d jsonb) returns jsonb language sql immutable set search_path = '' as
$$ select jsonb_build_object('ok', true, 'data', d) $$;

create or replace function app.setting(k text, d text default '') returns text language sql stable set search_path = '' as
$$ select coalesce((select nullif(trim(s.value), '') from app.settings s where s.key = k), d) $$;

create or replace function app.setting_num(k text, d numeric default 0) returns numeric language sql stable set search_path = '' as
$$ select case when v ~ '^-?[0-9]+(\.[0-9]+)?$' then v::numeric else d end from (select app.setting(k, '') as v) x $$;

-- next delivery day: tomorrow before the cutoff hour (India time), else the day after
create or replace function app.next_date() returns date language sql stable set search_path = '' as
$$ select (n.t)::date + case when extract(hour from n.t) < app.setting_num('cutoffHour', 23) then 1 else 2 end
   from (select now() at time zone 'Asia/Kolkata' as t) n $$;

create or replace function app.img_url(v text) returns text language plpgsql immutable set search_path = '' as $$
declare s text := trim(coalesce(v, '')); m text;
begin
  if s = '' then return ''; end if;
  m := coalesce(substring(s from '/d/([A-Za-z0-9_-]{20,})'), substring(s from '[?&]id=([A-Za-z0-9_-]{20,})'),
                case when s ~ '^[A-Za-z0-9_-]{25,}$' then s end);
  if m is not null then return 'https://drive.google.com/thumbnail?id=' || m || '&sz=w200'; end if;
  if s ~* '^[A-Za-z0-9_.-]+\.(webp|png|jpe?g)$' or s like 'https://%' then return s; end if;
  return '';
end $$;

/* ---------- distance and delivery zones ---------- */
create or replace function app.km(lat1 float8, lng1 float8, lat2 float8, lng2 float8) returns float8
language sql immutable set search_path = '' as
$$ select 6371 * 2 * atan2(sqrt(x.a), sqrt(1 - x.a)) from (
     select power(sin(radians(lat2 - lat1) / 2), 2)
          + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2) as a) x $$;

-- ray casting; ring = [[lng,lat],...]
create or replace function app.in_ring(p_lat float8, p_lng float8, ring jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
declare ins boolean := false; n int := coalesce(jsonb_array_length(ring), 0); i int; j int;
        xi float8; yi float8; xj float8; yj float8;
begin
  j := n - 1;
  for i in 0 .. n - 1 loop
    xi := (ring -> i ->> 0)::float8; yi := (ring -> i ->> 1)::float8;
    xj := (ring -> j ->> 0)::float8; yj := (ring -> j ->> 1)::float8;
    if (yi > p_lat) <> (yj > p_lat) then
      if p_lng < (xj - xi) * (p_lat - yi) / (yj - yi) + xi then ins := not ins; end if;
    end if;
    j := i;
  end loop;
  return ins;
end $$;

create or replace function app.in_poly(p_lat float8, p_lng float8, rings jsonb) returns boolean
language sql immutable set search_path = '' as
$$ select app.in_ring(p_lat, p_lng, rings -> 0) and not exists (
     select 1 from jsonb_array_elements(rings) with ordinality r(ring, n)
      where r.n > 1 and app.in_ring(p_lat, p_lng, r.ring)) $$;

-- lowest tier wins; zones without a shape are circles around the delivery centre
create or replace function app.zone_at(p_lat float8, p_lng float8) returns app.zones
language sql stable set search_path = '' as
$$ select z.* from app.zones z
    where z.active and (z.polygon is not null or z.max_km > 0)
      and case when z.polygon is not null then app.in_poly(p_lat, p_lng, z.polygon)
          else app.km(
                 coalesce(nullif(app.setting_num('zoneLat'), 0), app.setting_num('baseLat'))::float8,
                 coalesce(nullif(app.setting_num('zoneLng'), 0), app.setting_num('baseLng'))::float8,
                 p_lat, p_lng) <= z.max_km end
    order by z.tier, z.max_km limit 1 $$;

/* ---------- what the page shows ---------- */
create or replace function app.settings_public() returns jsonb language sql stable set search_path = '' as
$$ select coalesce(jsonb_object_agg(s.key,
          case when s.key not in ('whatsapp', 'upiId', 'upiName', 'fssai') and trim(s.value) ~ '^-?[0-9]+(\.[0-9]+)?$'
               then to_jsonb(trim(s.value)::numeric) else to_jsonb(s.value) end), '{}'::jsonb)
     || jsonb_build_object('cutoffHour', app.setting_num('cutoffHour', 23), 'minTopup', app.setting_num('minTopup', 0),
          'maxAddresses', coalesce(nullif(app.setting_num('maxAddresses'), 0), 5))
   from app.settings s
   -- the real base location never leaves the database
   where s.key not in ('baseLat', 'baseLng', 'zoneLat', 'zoneLng', 'shopLat', 'shopLng', 'buyBufferPct') $$;

create or replace function app.catalog_items() returns jsonb language sql stable set search_path = '' as
$$ select coalesce(jsonb_agg(jsonb_build_object(
     'id', i.id, 'te', i.te, 'en', i.en, 'unit', i.unit, 'step', i.step, 'min', i.min_qty, 'max', i.max_qty,
     'price', i.price, 'avail', i.available, 'sort', i.sort, 'icon', i.icon, 'image', app.img_url(i.image),
     'cat', i.category, 'translit', i.translit, 'tags', i.tags, 'note', i.pack_note,
     'off1', i.off1kg_pct, 'off2', i.off2kg_pct) order by i.sort, i.id), '[]'::jsonb)
   from app.items i $$;

create or replace function app.catalog_cats() returns jsonb language sql stable set search_path = '' as
$$ select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'te', c.te, 'icon', c.icon,
     'image', app.img_url(c.image), 'sort', c.sort) order by c.sort, c.name), '[]'::jsonb)
   from app.categories c $$;

create or replace function app.catalog_zones() returns jsonb language sql stable set search_path = '' as
$$ select coalesce(jsonb_agg(jsonb_build_object('name', z.name, 'max', z.max_km, 'min', z.min_order,
     'fee', z.delivery_fee, 'free', z.free_above, 'tier', z.tier, 'poly', z.polygon) order by z.tier, z.max_km), '[]'::jsonb)
   from app.zones z where z.active and (z.polygon is not null or z.max_km > 0) $$;

create or replace function app.addresses_json(p_phone text) returns jsonb language sql stable set search_path = '' as
$$ select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'label', a.label, 'lat', a.lat, 'lng', a.lng, 'flat', a.flat,
     'landmark', a.landmark, 'leaveAt', a.leave_at, 'rname', a.receiver_name, 'rphone', a.receiver_phone,
     'km', coalesce(a.distance_km, 0)) order by a.created_at, a.id), '[]'::jsonb)
   from app.addresses a where a.phone = p_phone and a.active $$;

-- credits (paid payments, top-ups, adjustments) minus orders; negative = still to pay
create or replace function app.wallet(p_phone text) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_paid numeric; v_topcheck numeric; v_owed numeric; v_pending numeric; v_legacy numeric;
        v_adj numeric; v_spent numeric; v_count int; v_bal numeric;
begin
  select coalesce(sum(p.due) filter (where p.status = 'Paid'), 0),
         coalesce(sum(p.due) filter (where p.kind = 'Topup' and p.status = 'Check'), 0),
         coalesce(sum(p.due) filter (where p.kind = 'Order' and p.status in ('Unpaid', 'Check')), 0)
    into v_paid, v_topcheck, v_owed from app.payments p where p.phone = p_phone;
  select coalesce(sum(t.amount) filter (where t.status = 'Pending'), 0),
         coalesce(sum(t.amount) filter (where t.status = 'Verified'), 0)
    into v_pending, v_legacy from app.topups t where t.phone = p_phone;
  v_pending := v_pending + v_topcheck;
  select coalesce(sum(a.amount), 0) into v_adj from app.adjustments a where a.phone = p_phone;
  select coalesce(sum(l.line_total), 0), count(distinct o.id) into v_spent, v_count
    from app.orders o join app.order_lines l on l.order_id = o.id
   where o.phone = p_phone and l.status in ('Placed', 'Delivered');
  v_bal := v_paid + v_legacy + v_adj + v_pending - v_spent;
  return jsonb_build_object('balance', v_bal, 'available', greatest(0, v_bal + v_owed), 'pending', v_pending,
                            'owed', v_owed, 'orderCount', v_count);
end $$;

create or replace function app.pay_json(p_id text, p_phone text) returns jsonb language sql stable set search_path = '' as
$$ select jsonb_build_object('id', p.id, 'kind', p.kind, 'due', p.due, 'payable', p.payable, 'status', p.status)
   from app.payments p where p.id = p_id and p.phone = p_phone $$;

-- one order as the page expects it; p_only limits to lines with that status
create or replace function app.order_json(p_id text, p_only text default null) returns jsonb
language sql stable set search_path = '' as
$$ select jsonb_build_object(
     'id', o.id, 'date', o.delivery_date, 'status', (array_agg(l.status order by l.line_no))[1], 't', app.ms(o.placed_at),
     'addrId', o.addr_id, 'label', o.label, 'flat', o.address, 'receiver', o.receiver, 'zone', o.zone,
     'payId', o.pay_id, 'payMode', o.pay_mode,
     'fee', coalesce(sum(l.line_total) filter (where l.item_id = 'FEE'), 0),
     'total', coalesce(sum(l.line_total), 0),
     'lines', coalesce(jsonb_agg(jsonb_build_object(
        'id', l.item_id, 'te', coalesce(nullif(i.te, ''), l.item), 'en', coalesce(nullif(i.en, ''), l.item),
        'unit', l.unit, 'qty', l.qty, 'price', l.price, 'total', l.line_total,
        'list', coalesce(nullif(l.list_total, 0), l.line_total), 'pct', l.discount_pct) order by l.line_no)
        filter (where l.item_id <> 'FEE'), '[]'::jsonb),
     'pay', app.pay_json(o.pay_id, o.phone))
   from app.orders o
   join app.order_lines l on l.order_id = o.id and l.status <> 'Replaced' and (p_only is null or l.status = p_only)
   left join app.items i on i.id = l.item_id
   where o.id = p_id
   group by o.id $$;

create or replace function app.init(p_phone text) returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_date date := app.next_date();
  v_disp jsonb := jsonb_build_object('lat', coalesce(nullif(app.setting_num('shopLat'), 0), 17.493004),
                                     'lng', coalesce(nullif(app.setting_num('shopLng'), 0), 78.546807));
  c app.customers%rowtype;
  v_out jsonb;
  v_last jsonb;
begin
  v_out := jsonb_build_object('settings', app.settings_public(), 'items', app.catalog_items(), 'cats', app.catalog_cats(),
    'zones', app.catalog_zones(), 'base', v_disp, 'center', v_disp, 'shop', v_disp, 'deliveryDate', v_date,
    'customer', null, 'addresses', '[]'::jsonb,
    'wallet', jsonb_build_object('balance', 0, 'available', 0, 'pending', 0, 'owed', 0, 'orderCount', 0),
    'current', '[]'::jsonb, 'openPays', '[]'::jsonb, 'last', null);
  select * into c from app.customers x where x.phone = p_phone;
  if not found then return v_out; end if;

  select app.order_json(o.id) into v_last from app.orders o
   where o.phone = p_phone and exists (select 1 from app.order_lines l where l.order_id = o.id and l.status <> 'Replaced')
   order by o.placed_at desc limit 1;

  return v_out || jsonb_build_object(
    'customer', jsonb_build_object('phone', c.phone, 'name', c.name, 'hasPin', c.pin_hash is not null,
                                   'mustChangePin', c.temp_pin),
    'addresses', app.addresses_json(p_phone),
    'wallet', app.wallet(p_phone),
    'current', (select coalesce(jsonb_agg(app.order_json(o.id, 'Placed') order by o.placed_at), '[]'::jsonb)
                  from app.orders o where o.phone = p_phone and o.delivery_date = v_date
                   and exists (select 1 from app.order_lines l where l.order_id = o.id and l.status = 'Placed')),
    'openPays', (select coalesce(jsonb_agg(app.pay_json(q.id, p_phone)), '[]'::jsonb) from (
                   select p.id from app.payments p where p.phone = p_phone and p.kind = 'Topup' and p.status = 'Unpaid'
                    order by p.created_at desc, p.id desc limit 1) q),
    'last', case when v_last is null then null
                 else jsonb_build_object('lines', v_last -> 'lines', 'addrId', v_last -> 'addrId') end);
end $$;

/* ---------- guards ---------- */
create or replace function app.require_session(p_phone text, p_token text) returns void
language plpgsql volatile set search_path = '' as $$
begin
  if not coalesce(app.check_session(p_phone, p_token), false) then raise exception 'Please log in again.'; end if;
end $$;

-- limits how often one internet address can do an open action
create or replace function app.throttle(p_action text, p_max int) returns void
language plpgsql volatile set search_path = '' as $$
declare v_key text := p_action || ':' || app.client_ip();
begin
  if v_key is null then return; end if;
  if (select count(*) from app.login_failures f where f.ip = v_key and f.failed_at > now() - interval '1 hour') >= p_max then
    raise exception 'Too many tries. Please wait an hour or WhatsApp us.';
  end if;
  insert into app.login_failures (ip) values (v_key);
end $$;

create or replace function app.new_session(p_phone text) returns text language plpgsql volatile set search_path = '' as $$
declare t text := gen_random_uuid()::text;
begin
  insert into app.sessions (token_hash, phone) values (app.sha256_hex(t), p_phone);
  return t;
end $$;

-- validates an address and adds or updates it; returns its id
create or replace function app.save_addr(p_phone text, a jsonb) returns text
language plpgsql volatile set search_path = '' as $$
declare
  v_lat float8; v_lng float8; v_km numeric; z app.zones%rowtype;
  v_flat text := left(trim(coalesce(a ->> 'flat', '')), 160);
  v_rname text := left(trim(coalesce(a ->> 'rname', '')), 60);
  v_rphone text := app.norm_phone(a ->> 'rphone');
  v_label text := left(coalesce(nullif(a ->> 'label', ''), 'Home'), 20);
  v_land text := left(trim(coalesce(a ->> 'landmark', '')), 160);
  v_leave text := left(coalesce(nullif(a ->> 'leaveAt', ''), 'At door'), 40);
  v_id text := nullif(a ->> 'id', '');
  v_max numeric := coalesce(nullif(app.setting_num('maxAddresses'), 0), 5);
begin
  if coalesce(a ->> 'lat', '') !~ '^-?[0-9]+(\.[0-9]+)?$' or coalesce(a ->> 'lng', '') !~ '^-?[0-9]+(\.[0-9]+)?$' then
    raise exception 'Please place the pin on your location.';
  end if;
  v_lat := (a ->> 'lat')::float8; v_lng := (a ->> 'lng')::float8;
  if v_lat = 0 or v_lng = 0 then raise exception 'Please place the pin on your location.'; end if;
  z := app.zone_at(v_lat, v_lng);
  if z.name is null then
    raise exception 'Sorry, we don''t deliver to this spot yet. We cover %. Tap "Tell me when you deliver here".',
      app.setting('areaText', 'nearby areas');
  end if;
  if v_flat = '' then raise exception 'Please enter flat / house number.'; end if;
  if (v_rname <> '' or v_rphone <> '') and (v_rname = '' or v_rphone !~ '^[6-9][0-9]{9}$') then
    raise exception 'Enter receiver name and a valid 10-digit number.';
  end if;
  v_km := round(app.km(app.setting_num('baseLat')::float8, app.setting_num('baseLng')::float8, v_lat, v_lng)::numeric, 1);

  if v_id is not null then
    update app.addresses x set label = v_label, lat = v_lat, lng = v_lng, flat = v_flat, landmark = v_land,
           leave_at = v_leave, receiver_name = v_rname, receiver_phone = v_rphone, distance_km = v_km,
           zone = z.name, active = true
     where x.id = v_id and x.phone = p_phone;
    if not found then raise exception 'Address not found.'; end if;
    return v_id;
  end if;
  if (select count(*) from app.addresses x where x.phone = p_phone and x.active) >= v_max then
    raise exception 'You can save up to % addresses. Delete one first.', v_max;
  end if;
  v_id := 'A' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDDHH24MISS') || substr(replace(gen_random_uuid()::text, '-', ''), 1, 6);
  insert into app.addresses (id, phone, label, lat, lng, flat, landmark, leave_at, receiver_name, receiver_phone, distance_km, zone)
  values (v_id, p_phone, v_label, v_lat, v_lng, v_flat, v_land, v_leave, v_rname, v_rphone, v_km, z.name);
  return v_id;
end $$;

-- new payment with a short ID and a paise amount no other open payment is using
create or replace function app.new_payment(p_kind text, p_order text, p_phone text, p_name text, p_due numeric)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_prefix text := 'PNF-' || to_char(now() at time zone 'Asia/Kolkata', 'DDMM') || '-';
        v_seq int; v_id text; v_paise int; v_tries int := 0; v_payable numeric;
begin
  perform pg_advisory_xact_lock(hashtext('app.payments'));  -- one payment number at a time
  -- continues after the highest number already used for this day and month, so IDs never repeat
  select coalesce(max(substr(p.id, length(v_prefix) + 1)::int), 0) + 1 into v_seq
    from app.payments p
   where left(p.id, length(v_prefix)) = v_prefix and substr(p.id, length(v_prefix) + 1) ~ '^[0-9]+$';
  v_id := v_prefix || case when v_seq < 1000 then lpad(v_seq::text, 3, '0') else v_seq::text end;
  v_paise := 1 + (v_seq * 37) % 99;
  while v_tries < 99 and exists (select 1 from app.payments p where p.status in ('Unpaid', 'Check')
          and round(p.payable * 100) = round(p_due * 100) - v_paise) loop
    v_paise := v_paise % 99 + 1; v_tries := v_tries + 1;
  end loop;
  v_payable := round(p_due * 100 - v_paise) / 100;
  if v_payable <= 0 then v_payable := p_due; end if;
  insert into app.payments (id, kind, order_id, phone, name, due, payable)
  values (v_id, p_kind, p_order, p_phone, p_name, p_due, v_payable);
  return jsonb_build_object('id', v_id, 'kind', p_kind, 'due', p_due, 'payable', v_payable, 'status', 'Unpaid');
end $$;

/* ---------- functions the website calls ---------- */
create or replace function public.get_init(p_phone text default '', p_token text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  if v_phone <> '' and coalesce(app.check_session(v_phone, p_token), false) then return app.ok(app.init(v_phone)); end if;
  return app.ok(app.init(''));
end $$;

-- same checks as file 02, now also returning the shop data so the page needs one trip only
create or replace function public.login(p_phone text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p_phone);
  v_ip    text := app.client_ip();
  c       app.customers%rowtype;
  v_fails int;
begin
  delete from app.login_failures f where f.failed_at < now() - interval '1 day';
  if v_ip is not null and (select count(*) from app.login_failures f
       where f.ip = v_ip and f.failed_at > now() - interval '1 hour') >= 30 then
    return app.fail('Too many tries. Please wait an hour or WhatsApp us.');
  end if;
  select * into c from app.customers x where x.phone = v_phone for update;
  if not found then
    if v_ip is not null then insert into app.login_failures (ip) values (v_ip); end if;
    return app.fail('No account with this number yet. Add vegetables and checkout to sign up.');
  end if;
  if c.pin_hash is null then return app.fail('No PIN set for this number yet. WhatsApp us and we will help you log in.'); end if;
  if c.pin_fails >= 5 then return app.fail('Too many wrong tries. WhatsApp us to reset your PIN.'); end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$'
     or extensions.crypt(app.pin_digest(v_phone, p_pin), c.pin_hash) is distinct from c.pin_hash then
    v_fails := c.pin_fails + 1;
    update app.customers x set pin_fails = v_fails where x.phone = v_phone;
    if v_ip is not null then insert into app.login_failures (ip) values (v_ip); end if;
    return app.fail(case when v_fails >= 5 then 'Too many wrong tries. WhatsApp us to reset your PIN.'
                         else 'Wrong PIN. ' || (5 - v_fails) || ' tries left.' end);
  end if;
  if c.temp_pin and c.temp_pin_expires < now() then
    return app.fail('This temporary PIN has expired. WhatsApp us for a new one.');
  end if;
  if c.pin_fails > 0 then update app.customers x set pin_fails = 0 where x.phone = v_phone; end if;
  return app.ok(jsonb_build_object('token', app.new_session(v_phone), 'init', app.init(v_phone)));
end $$;

create or replace function public.logout(p_phone text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  delete from app.sessions s
   where s.token_hash = app.sha256_hex(p_token) and s.phone = app.norm_phone(p_phone);
  return app.ok(app.init(''));
end $$;

create or replace function public.register(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p ->> 'phone');
  v_pin text := coalesce(p ->> 'pin', '');
  v_name text := left(trim(coalesce(p ->> 'name', '')), 60);
  c app.customers%rowtype;
  v_token text;
begin
  if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a valid 10-digit mobile number.'; end if;
  if v_name = '' then raise exception 'Please enter your name.'; end if;
  if v_pin !~ '^[0-9]{4}$' then raise exception 'Choose a 4-digit PIN.'; end if;
  perform app.throttle('register', 10);
  perform pg_advisory_xact_lock(hashtext('app.register.' || v_phone));
  select * into c from app.customers x where x.phone = v_phone;
  if found then
    if c.pin_hash is not null or exists (select 1 from app.sessions s where s.phone = v_phone) then
      raise exception 'This number is already registered. Please log in with your PIN.';
    end if;
    update app.customers x set name = v_name, pin_hash = app.hash_pin(app.pin_digest(v_phone, v_pin)), pin_fails = 0
     where x.phone = v_phone;
  else
    insert into app.customers (phone, name, pin_hash) values (v_phone, v_name, app.hash_pin(app.pin_digest(v_phone, v_pin)));
  end if;
  v_token := app.new_session(v_phone);
  -- a bad address raises, which also undoes the account above
  if jsonb_typeof(p -> 'addr') = 'object' then perform app.save_addr(v_phone, (p -> 'addr') - 'id'); end if;
  return app.ok(jsonb_build_object('token', v_token, 'init', app.init(v_phone)));
end $$;

create or replace function public.set_pin(p_phone text, p_token text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  perform app.require_session(v_phone, p_token);
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then raise exception 'Choose a 4-digit PIN.'; end if;
  update app.customers x set pin_hash = app.hash_pin(app.pin_digest(v_phone, p_pin)), pin_fails = 0,
         temp_pin = false, temp_pin_expires = null
   where x.phone = v_phone and x.pin_hash is null;
  if not found then raise exception 'A PIN is already set. WhatsApp us to change it.'; end if;
  return app.ok(app.init(v_phone));
end $$;

create or replace function public.save_address(p_phone text, p_token text, p_address jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); v_id text;
begin
  perform app.require_session(v_phone, p_token);
  perform 1 from app.customers x where x.phone = v_phone for update;
  v_id := app.save_addr(v_phone, coalesce(p_address, '{}'::jsonb));
  return app.ok(app.init(v_phone) || jsonb_build_object('savedId', v_id));
end $$;

create or replace function public.delete_address(p_phone text, p_token text, p_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  perform app.require_session(v_phone, p_token);
  update app.addresses x set active = false where x.id = p_id and x.phone = v_phone;
  return app.ok(app.init(v_phone));
end $$;

-- every price, discount, fee and total is worked out here; the page only sends item ids and quantities
drop function if exists public.place_order(text, text, jsonb, text, text);  -- earlier version
-- p_expected = the total the customer saw; the order is refused if it no longer matches
create or replace function public.place_order(p_phone text, p_token text, p_lines jsonb, p_addr_id text,
                                              p_edit_id text default '', p_expected numeric default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p_phone);
  c app.customers%rowtype;
  ad app.addresses%rowtype;
  z app.zones%rowtype;
  it app.items%rowtype;
  l record;
  v_date date := app.next_date();
  v_lines jsonb := '[]'::jsonb;
  v_q numeric; v_list numeric; v_raw float8; v_total numeric; v_pct numeric;
  v_sub numeric := 0; v_fee numeric; v_all numeric; v_credit numeric; v_due numeric;
  v_km numeric; v_id text; v_wallet jsonb; v_pay jsonb; v_n int; v_receiver text; v_rphone text;
begin
  perform app.require_session(v_phone, p_token);
  -- one order at a time per customer, so wallet credit cannot be spent twice
  select * into c from app.customers x where x.phone = v_phone for update;
  select * into ad from app.addresses a where a.id = p_addr_id and a.phone = v_phone and a.active;
  if not found then raise exception 'Please choose a delivery address.'; end if;
  z := app.zone_at(ad.lat, ad.lng);
  if z.name is null then raise exception 'This address is outside our delivery area.'; end if;
  v_km := round(app.km(app.setting_num('baseLat')::float8, app.setting_num('baseLng')::float8, ad.lat, ad.lng)::numeric, 1);
  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) not between 1 and 200 then
    raise exception 'Your cart is empty.';
  end if;
  if (select count(*) <> count(distinct e ->> 'id') from jsonb_array_elements(p_lines) e) then
    raise exception 'Your cart has a repeated item. Please refresh.';
  end if;

  for l in select e ->> 'id' as id, e ->> 'qty' as qty, n from jsonb_array_elements(p_lines) with ordinality x(e, n) order by n loop
    select * into it from app.items i where i.id = l.id;
    if not found or not it.available then raise exception 'An item is no longer available. Please refresh.'; end if;
    v_q := case when l.qty ~ '^[0-9]+(\.[0-9]+)?$' then l.qty::numeric else 0 end;
    v_q := round(least(it.max_qty, greatest(it.min_qty, v_q)), 3);
    if it.unit = 'kg' then   -- price is per 500 g; 1 kg+ and 2 kg+ discounts apply to the whole line
      v_raw := it.price::float8 * v_q::float8 / 0.5::float8;
      v_pct := case when v_q >= 2 then it.off2kg_pct when v_q >= 1 then it.off1kg_pct else 0 end;
      v_total := floor(v_raw * (1::float8 - v_pct::float8 / 100::float8) + 0.5::float8);
      v_list := floor(v_raw + 0.5::float8);
    else
      v_total := floor(it.price::float8 * v_q::float8 + 0.5::float8); v_list := v_total; v_pct := 0;
    end if;
    v_sub := v_sub + v_total;
    v_lines := v_lines || jsonb_build_object('id', it.id, 'item', it.en, 'qty', v_q, 'unit', it.unit,
                 'price', it.price, 'total', v_total, 'list', v_list, 'pct', v_pct);
  end loop;

  if z.min_order > 0 and v_sub < z.min_order then raise exception 'Minimum order for this address is ₹%.', z.min_order; end if;
  v_fee := case when v_sub >= z.free_above then 0 else z.delivery_fee end;
  v_all := v_sub + v_fee;
  if p_expected is not null and abs(v_all - p_expected) > 0.01 then
    raise exception 'Prices have changed. Please check your bill and place the order again.';
  end if;

  if coalesce(p_edit_id, '') <> '' then
    -- replace the old order; its unpaid payment is cancelled, a paid one stays as wallet credit
    update app.order_lines x set status = 'Replaced'
     where x.order_id = p_edit_id and x.status = 'Placed'
       and exists (select 1 from app.orders o where o.id = x.order_id and o.phone = v_phone and o.delivery_date = v_date);
    if not found then raise exception 'This order can no longer be changed.'; end if;
    update app.orders o set updated_at = now() where o.id = p_edit_id;
    update app.payments p set status = 'Cancelled'
     where p.order_id = p_edit_id and p.phone = v_phone and p.status in ('Unpaid', 'Check');
  end if;

  v_wallet := app.wallet(v_phone);
  v_credit := greatest(0, (v_wallet ->> 'balance')::numeric + (v_wallet ->> 'owed')::numeric);
  v_due := greatest(0, v_all - v_credit);
  v_id := 'O' || to_char(now() at time zone 'Asia/Kolkata', 'YYMMDDHH24MISS') || right(v_phone, 3)
          || substr(replace(gen_random_uuid()::text, '-', ''), 1, 4);
  v_receiver := coalesce(nullif(ad.receiver_name, ''), c.name);
  v_rphone := case when ad.receiver_name <> '' then ad.receiver_phone else v_phone end;
  if v_due > 0 then v_pay := app.new_payment('Order', v_id, v_phone, c.name, v_due); end if;

  insert into app.orders (id, delivery_date, phone, name, addr_id, label, address, landmark, leave_at, receiver,
                          receiver_phone, lat, lng, distance_km, zone, pay_id, pay_mode)
  values (v_id, v_date, v_phone, c.name, ad.id, ad.label, ad.flat, ad.landmark, ad.leave_at, v_receiver, v_rphone,
          ad.lat, ad.lng, v_km, z.name, coalesce(v_pay ->> 'id', ''),
          case when v_pay is null then 'Wallet' when v_due < v_all then 'UPI + credit' else 'UPI' end);
  insert into app.order_lines (order_id, line_no, item_id, item, qty, unit, price, line_total, list_total, discount_pct)
  select v_id, n, e ->> 'id', e ->> 'item', (e ->> 'qty')::numeric, e ->> 'unit', (e ->> 'price')::numeric,
         (e ->> 'total')::numeric, (e ->> 'list')::numeric, (e ->> 'pct')::numeric
    from jsonb_array_elements(v_lines) with ordinality x(e, n);
  if v_fee > 0 then
    v_n := jsonb_array_length(v_lines) + 1;
    insert into app.order_lines (order_id, line_no, item_id, item, qty, unit, price, line_total)
    values (v_id, v_n, 'FEE', 'Delivery fee', 1, 'fee', v_fee, v_fee);
  end if;
  return app.ok(app.init(v_phone) || jsonb_build_object('placedId', v_id, 'payment', v_pay));
end $$;

create or replace function public.cancel_order(p_phone text, p_token text, p_order_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); v_date date := app.next_date();
begin
  perform app.require_session(v_phone, p_token);
  perform 1 from app.customers x where x.phone = v_phone for update;
  update app.order_lines x set status = 'Cancelled'
   where x.order_id = p_order_id and x.status = 'Placed'
     and exists (select 1 from app.orders o where o.id = x.order_id and o.phone = v_phone and o.delivery_date = v_date);
  if not found then raise exception 'This order can no longer be changed.'; end if;
  update app.orders o set updated_at = now() where o.id = p_order_id;
  update app.payments p set status = 'Cancelled'
   where p.order_id = p_order_id and p.phone = v_phone and p.status in ('Unpaid', 'Check');
  return app.ok(app.init(v_phone));
end $$;

create or replace function public.request_topup(p_phone text, p_token text, p_amount numeric) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); c app.customers%rowtype;
        v_amount numeric := round(coalesce(p_amount, 0)); v_pay jsonb;
begin
  perform app.require_session(v_phone, p_token);
  select * into c from app.customers x where x.phone = v_phone for update;
  if v_amount < app.setting_num('minTopup') or v_amount < 1 then
    raise exception 'Minimum top-up is ₹%.', app.setting_num('minTopup');
  end if;
  if v_amount > 100000 then raise exception 'Please enter a smaller amount.'; end if;
  if (select count(*) from app.payments p where p.phone = v_phone and p.status = 'Unpaid'
        and p.created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many tries. Please wait an hour or WhatsApp us.';
  end if;
  v_pay := app.new_payment('Topup', '', v_phone, c.name, v_amount);
  return app.ok(app.init(v_phone) || jsonb_build_object('payment', v_pay));
end $$;

-- customer tapped "I've paid": you check it in the Payments tab and set Status to Paid
create or replace function public.i_paid(p_phone text, p_token text, p_pay_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  perform app.require_session(v_phone, p_token);
  if not exists (select 1 from app.payments p where p.id = p_pay_id and p.phone = v_phone) then
    raise exception 'Payment not found.';
  end if;
  update app.payments p set status = 'Check', tapped_at = now()
   where p.id = p_pay_id and p.phone = v_phone and p.status = 'Unpaid';
  return app.ok(app.init(v_phone));
end $$;

create or replace function public.join_waitlist(p_name text, p_phone text, p_lat float8, p_lng float8) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a valid 10-digit mobile number.'; end if;
  perform app.throttle('waitlist', 10);
  insert into app.waitlist (name, phone, lat, lng, distance_km)
  values (left(coalesce(p_name, ''), 60), v_phone, p_lat, p_lng,
          round(app.km(app.setting_num('baseLat')::float8, app.setting_num('baseLng')::float8, p_lat, p_lng)::numeric, 1));
  return app.ok(jsonb_build_object('ok', true));
end $$;

-- after logging in with a temporary PIN
create or replace function public.change_pin(p_phone text, p_token text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone); c app.customers%rowtype;
begin
  perform app.require_session(v_phone, p_token);
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then raise exception 'Choose a 4-digit PIN.'; end if;
  select * into c from app.customers x where x.phone = v_phone for update;
  if not c.temp_pin then raise exception 'WhatsApp us to change your PIN.'; end if;
  if extensions.crypt(app.pin_digest(v_phone, p_pin), c.pin_hash) = c.pin_hash then
    raise exception 'Choose a PIN different from the temporary one.';
  end if;
  update app.customers x set pin_hash = app.hash_pin(app.pin_digest(v_phone, p_pin)), pin_fails = 0,
         temp_pin = false, temp_pin_expires = null
   where x.phone = v_phone;
  return app.ok(app.init(v_phone));
end $$;

-- replaces the version in file 02, adding the adjustment ID: order history + wallet statement for the last 60 days (balance computed over all time)
create or replace function public.my_history(p_phone text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone  text := app.norm_phone(p_phone);
  v_cutoff bigint := app.ms(now() - interval '60 days');
  v_orders jsonb;
  v_tx     jsonb;
begin
  if not coalesce(app.check_session(v_phone, p_token), false) then
    return app.fail('Please log in again.');
  end if;

  with ord as (
    select o.id, o.placed_at, o.delivery_date, o.addr_id, o.label, o.address, o.receiver, o.zone, o.pay_id, o.pay_mode,
           (array_agg(l.status order by l.line_no))[1] as status,
           coalesce(sum(l.line_total) filter (where l.item_id = 'FEE'), 0) as fee,
           coalesce(sum(l.line_total), 0) as total,
           coalesce(jsonb_agg(jsonb_build_object(
             'id', l.item_id, 'te', coalesce(nullif(i.te, ''), l.item), 'en', coalesce(nullif(i.en, ''), l.item),
             'unit', l.unit, 'qty', l.qty, 'price', l.price, 'total', l.line_total,
             'list', coalesce(nullif(l.list_total, 0), l.line_total), 'pct', l.discount_pct) order by l.line_no)
             filter (where l.item_id <> 'FEE'), '[]'::jsonb) as lines
      from app.orders o
      join app.order_lines l on l.order_id = o.id and l.status <> 'Replaced'
      left join app.items i on i.id = l.item_id
     where o.phone = v_phone
     group by o.id
  ),
  recent as (
    select * from ord where app.ms(ord.placed_at) >= v_cutoff order by ord.placed_at desc limit 40
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'date', r.delivery_date, 'status', r.status, 't', app.ms(r.placed_at), 'addrId', r.addr_id,
           'label', r.label, 'flat', r.address, 'receiver', r.receiver, 'zone', r.zone, 'payId', r.pay_id,
           'payMode', r.pay_mode, 'lines', r.lines, 'fee', r.fee, 'total', r.total,
           'pay', case when p.id is null then null else jsonb_build_object(
             'id', p.id, 'kind', p.kind, 'due', p.due, 'payable', p.payable, 'status', p.status) end)
           order by r.placed_at desc), '[]'::jsonb)
    into v_orders
    from recent r
    left join app.payments p on p.id = r.pay_id and p.phone = v_phone;

  with tx as (
    select app.ms(t.created_at) as t, 'topup'::text as kind, 'Wallet top-up'::text as label,
           null::date as date, null::text as place, t.amount, t.status, null::text as ref
      from app.topups t where t.phone = v_phone
    union all
    select app.ms(coalesce(p.tapped_at, p.created_at)), 'pay',
           case when p.status = 'Paid' and p.kind <> 'Topup' then 'Payment ' else 'Wallet top-up ' end || p.id,
           null, null, p.due, case when p.status = 'Paid' then 'Paid' else 'Pending' end, null
      from app.payments p
     where p.phone = v_phone and (p.status = 'Paid' or (p.kind = 'Topup' and p.status = 'Check'))
    union all
    select app.ms(o.placed_at), 'order', 'Order for ' || o.delivery_date, o.delivery_date, o.label,
           -sum(l.line_total), (array_agg(l.status order by l.line_no))[1], null
      from app.orders o
      join app.order_lines l on l.order_id = o.id and l.status <> 'Replaced'
     where o.phone = v_phone
     group by o.id
    having (array_agg(l.status order by l.line_no))[1] in ('Placed', 'Delivered')
    union all
    select app.ms(a.created_at), 'adj', coalesce(nullif(a.reason, ''), 'Adjustment'), null, null, a.amount, 'Done', a.sheet_key
      from app.adjustments a where a.phone = v_phone
  ),
  numbered as (select tx.*, row_number() over (order by tx.t, tx.kind, tx.label) as n from tx),
  running as (
    select numbered.*, sum(case when numbered.status <> 'Rejected' then numbered.amount else 0 end)
             over (order by numbered.n) as balance
      from numbered
  ),
  recent as (select * from running where running.t >= v_cutoff order by running.n desc limit 80)
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           't', r.t, 'kind', r.kind, 'label', r.label, 'date', r.date, 'place', r.place,
           'amount', r.amount, 'status', r.status, 'balance', r.balance, 'ref', r.ref)) order by r.n desc), '[]'::jsonb)
    into v_tx
    from recent r;

  return jsonb_build_object('ok', true, 'data', jsonb_build_object('orders', v_orders, 'tx', v_tx));
end $$;

/* ---------- who may call what ---------- */
revoke execute on all functions in schema app from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
do $$
declare f text;
begin
  foreach f in array array['get_init(text,text)', 'login(text,text)', 'logout(text,text)', 'register(jsonb)',
    'set_pin(text,text,text)', 'change_pin(text,text,text)', 'save_address(text,text,jsonb)', 'delete_address(text,text,text)',
    'place_order(text,text,jsonb,text,text,numeric)', 'cancel_order(text,text,text)', 'request_topup(text,text,numeric)',
    'i_paid(text,text,text)', 'join_waitlist(text,text,double precision,double precision)', 'my_history(text,text)'] loop
    execute 'revoke execute on function public.' || f || ' from public';
    execute 'grant execute on function public.' || f || ' to anon, authenticated, service_role';
  end loop;
  -- Supabase's own "switch row security on for new tables" helper does not need to be callable
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated';
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

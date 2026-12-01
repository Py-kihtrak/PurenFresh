-- 02: phone + PIN login, logout and "my orders". Run after 01. Do NOT run it again after file 06 (06 replaces these).
-- The public functions run with the owner's rights (SECURITY DEFINER) and only return the caller's own data.
-- They always answer {ok:true,data:...} or {ok:false,error:"..."}. They must not "raise" on a wrong
-- PIN, because that would undo the wrong-try counter.
begin;

create or replace function app.norm_phone(v text) returns text language sql immutable set search_path = '' as
$$ select right(regexp_replace(coalesce(v, ''), '[^0-9]', '', 'g'), 10) $$;

create or replace function app.sha256_hex(v text) returns text language sql immutable set search_path = '' as
$$ select encode(extensions.digest(convert_to(v, 'UTF8'), 'sha256'), 'hex') $$;

-- same fingerprint your Apps Script makes today, so existing PINs keep working
create or replace function app.pin_digest(p_phone text, p_pin text) returns text language sql immutable set search_path = '' as
$$ select app.sha256_hex('pnf:' || p_phone || ':' || p_pin) $$;

-- what gets stored: that fingerprint, hashed again with slow, salted bcrypt
create or replace function app.hash_pin(p_digest text) returns text language sql volatile set search_path = '' as
$$ select extensions.crypt(p_digest, extensions.gen_salt('bf', 10)) $$;

create or replace function app.ms(v timestamptz) returns bigint language sql stable set search_path = '' as
$$ select coalesce(floor(extract(epoch from v) * 1000), 0)::bigint $$;

create or replace function app.fail(msg text) returns jsonb language sql immutable set search_path = '' as
$$ select jsonb_build_object('ok', false, 'error', msg) $$;

create or replace function app.client_ip() returns text language sql stable set search_path = '' as
$$ select nullif(trim(coalesce(x.h ->> 'cf-connecting-ip', split_part(x.h ->> 'x-forwarded-for', ',', 1))), '')
   from (select nullif(current_setting('request.headers', true), '')::json as h) x $$;

-- true if this token belongs to this phone and was used in the last 180 days
create or replace function app.check_session(p_phone text, p_token text) returns boolean
language plpgsql volatile set search_path = '' as $$
begin
  update app.sessions s set last_used_at = now()
   where s.token_hash = app.sha256_hex(p_token) and s.phone = p_phone
     and s.last_used_at > now() - interval '180 days';
  return found;
end $$;

create or replace function public.login(p_phone text, p_pin text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_phone text := app.norm_phone(p_phone);
  v_ip    text := app.client_ip();
  c       app.customers%rowtype;
  v_token text;
  v_fails int;
begin
  delete from app.login_failures f where f.failed_at < now() - interval '1 day';
  if v_ip is not null and (select count(*) from app.login_failures f
       where f.ip = v_ip and f.failed_at > now() - interval '1 hour') >= 30 then
    return app.fail('Too many tries. Please wait an hour or WhatsApp us.');
  end if;

  -- "for update" makes parallel guesses wait their turn, so the 5-try limit holds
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

  if c.pin_fails > 0 then update app.customers x set pin_fails = 0 where x.phone = v_phone; end if;
  v_token := gen_random_uuid()::text;
  insert into app.sessions (token_hash, phone) values (app.sha256_hex(v_token), v_phone);
  return jsonb_build_object('ok', true, 'data', jsonb_build_object('token', v_token, 'name', c.name));
end $$;

create or replace function public.logout(p_phone text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  delete from app.sessions s
   where s.token_hash = app.sha256_hex(p_token) and s.phone = app.norm_phone(p_phone);
  return jsonb_build_object('ok', true, 'data', null);
end $$;

-- order history + wallet statement for the last 60 days (balance computed over all time)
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
           null::date as date, null::text as place, t.amount, t.status
      from app.topups t where t.phone = v_phone
    union all
    select app.ms(coalesce(p.tapped_at, p.created_at)), 'pay',
           case when p.status = 'Paid' and p.kind <> 'Topup' then 'Payment ' else 'Wallet top-up ' end || p.id,
           null, null, p.due, case when p.status = 'Paid' then 'Paid' else 'Pending' end
      from app.payments p
     where p.phone = v_phone and (p.status = 'Paid' or (p.kind = 'Topup' and p.status = 'Check'))
    union all
    select app.ms(o.placed_at), 'order', 'Order for ' || o.delivery_date, o.delivery_date, o.label,
           -sum(l.line_total), (array_agg(l.status order by l.line_no))[1]
      from app.orders o
      join app.order_lines l on l.order_id = o.id and l.status <> 'Replaced'
     where o.phone = v_phone
     group by o.id
    having (array_agg(l.status order by l.line_no))[1] in ('Placed', 'Delivered')
    union all
    select app.ms(a.created_at), 'adj', coalesce(nullif(a.reason, ''), 'Adjustment'), null, null, a.amount, 'Done'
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
           'amount', r.amount, 'status', r.status, 'balance', r.balance)) order by r.n desc), '[]'::jsonb)
    into v_tx
    from recent r;

  return jsonb_build_object('ok', true, 'data', jsonb_build_object('orders', v_orders, 'tx', v_tx));
end $$;

-- open exactly these three to the website; keep every helper closed
revoke execute on all functions in schema app from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
revoke execute on function public.login(text, text), public.logout(text, text), public.my_history(text, text) from public;
grant execute on function public.login(text, text), public.logout(text, text), public.my_history(text, text)
  to anon, authenticated, service_role;

commit;

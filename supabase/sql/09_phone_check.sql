-- 09: create account says straight away when a mobile number already has an account.
-- Run after 06. Safe to re-run. Until it is run, the page still catches this on the last step.
begin;

-- true only when register() would refuse the number. 30 checks an hour from one internet address.
create or replace function public.phone_taken(p_phone text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_phone text := app.norm_phone(p_phone);
begin
  if v_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a valid 10-digit mobile number.'; end if;
  perform app.throttle('phone_taken', 30);
  return app.ok(jsonb_build_object('taken', exists (
    select 1 from app.customers c where c.phone = v_phone
       and (c.pin_hash is not null or exists (select 1 from app.sessions s where s.phone = v_phone)))));
end $$;

revoke execute on function public.phone_taken(text) from public;
grant execute on function public.phone_taken(text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

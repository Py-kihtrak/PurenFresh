-- 05: checks. Run ONE block at a time (select it, then Run) and read the result.

-- A. Counts. "in_csv" and "in_app" should match; any gap is listed by block B.
select 'items' as what, (select count(*) from import.items where trim("ID") <> '') as in_csv, (select count(*) from app.items) as in_app
union all select 'zones', (select count(*) from import.zones where trim("Zone") <> ''), (select count(*) from app.zones)
union all select 'customers', (select count(*) from import.customers where trim("Phone") <> ''), (select count(*) from app.customers)
union all select 'addresses', (select count(*) from import.addresses where trim("AddrID") <> ''), (select count(*) from app.addresses)
union all select 'orders', (select count(distinct trim("OrderID")) from import.orders where trim("OrderID") <> ''), (select count(*) from app.orders)
union all select 'order lines', (select count(*) from import.orders where trim("OrderID") <> ''), (select count(*) from app.order_lines)
union all select 'payments', (select count(*) from import.payments where trim("PayID") <> ''), (select count(*) from app.payments)
union all select 'topups', (select count(*) from import.topups where trim("Phone") <> ''), (select count(*) from app.topups)
union all select 'adjustments', (select count(*) from import.adjustments where trim("Phone") <> ''), (select count(*) from app.adjustments)
union all select 'waitlist', (select count(*) from import.waitlist where trim("Phone") <> ''), (select count(*) from app.waitlist);

-- B. Rows that were left out (bad or repeated phone, address with no customer or no map pin). Empty = good.
select 'customer: bad phone' as problem, _row, "Phone" as value from import.customers
 where trim("Phone") <> '' and app.norm_phone("Phone") !~ '^[0-9]{10}$'
union all
select 'customer: repeated phone', min(_row), app.norm_phone("Phone") from import.customers
 where trim("Phone") <> '' group by app.norm_phone("Phone") having count(*) > 1
union all
select 'address left out', a._row, a."AddrID" from import.addresses a
 where trim(a."AddrID") <> '' and not exists (select 1 from app.addresses x where x.id = trim(a."AddrID"));

-- C. Wallet balance per customer, using the same sum as the app today. Spot-check a few against the Sheet.
select c.phone, c.name,
  coalesce((select sum(due) from app.payments p where p.phone = c.phone and p.status = 'Paid'), 0)
+ coalesce((select sum(due) from app.payments p where p.phone = c.phone and p.kind = 'Topup' and p.status = 'Check'), 0)
+ coalesce((select sum(amount) from app.topups t where t.phone = c.phone and t.status in ('Pending', 'Verified')), 0)
+ coalesce((select sum(amount) from app.adjustments a where a.phone = c.phone), 0)
- coalesce((select sum(l.line_total) from app.orders o join app.order_lines l on l.order_id = o.id
             where o.phone = c.phone and l.status in ('Placed', 'Delivered')), 0) as balance
from app.customers c order by balance;

-- D. Security: every row must say false, false.
select t.table_schema, t.table_name,
       has_schema_privilege('anon', t.table_schema, 'usage')          as visitor_can_reach_schema,
       has_table_privilege('anon', format('%I.%I', t.table_schema, t.table_name),
                           'select, insert, update, delete')          as visitor_has_table_rights
  from information_schema.tables t
 where t.table_schema in ('app', 'import', 'public')
 order by 1, 2;

-- E. Security: the functions any visitor may call. After file 02: login, logout, my_history.
--    After 06 to 10, exactly these 26 (see GOLIVE.md part A and RIDERS.md):
--    cancel_order, change_pin, delete_address, get_init, i_paid, join_waitlist, login, logout, my_feedback, my_history,
--    order_check, phone_taken, place_order, register, request_topup, rider_deliver, rider_issue, rider_login, rider_logout,
--    rider_set_pin, rider_today, rider_undo, save_address, scan_order, set_pin, submit_feedback.
--    Never a sync_... function: those are for the Sheet's secret key only.
select p.proname as visitor_can_call
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
 order by 1;

-- F. LAST, once A to E look right: erase the uploaded CSV copies.
-- truncate import.settings, import.items, import.categories, import.zones, import.customers, import.sessions,
--          import.payments, import.waitlist, import.addresses, import.orders, import.topups, import.adjustments;

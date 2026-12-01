# Supabase setup (Phase 2)

Your live site and Sheet keep working as they are. Nothing here changes them.
Supabase renames buttons now and then; if a label differs, look for the closest one.

## 1. Create the project (skip if done)
- [ ] Sign up at supabase.com.
- [ ] New project. Name: `purenfresh`. Plan: Free.
- [ ] Region: **South Asia (Mumbai) ap-south-1**. It cannot be changed later.
- [ ] Set a strong database password and save it in a password manager.
- [ ] Already have a project? Check its region under Project Settings. If it is not Mumbai, make a new one.

## 2. API settings
- [ ] Data API stays **enabled**.
- [ ] Exposed schemas: `public` is fine. **Never add `app` or `import`.**
- [ ] If asked whether to expose new tables automatically, choose **No**.

## 3. Create the tables
In **SQL Editor**, open a new query, paste the whole file, click **Run**. One file at a time, in order.
- [ ] `sql/01_tables.sql` (run once only)
- [ ] `sql/02_login_history.sql`
- [ ] `sql/03_import_tables.sql` (run once only)

Each should end with "Success". If not, stop and send me the error text.

## 4. Test login with a made-up customer
- [ ] Run this in SQL Editor (phone 9000000000, PIN 4321):

```sql
insert into app.customers (phone, name, pin_hash)
values ('9000000000', 'Test', app.hash_pin(app.pin_digest('9000000000', '4321')));
select public.login('9000000000', '4321');
```
The result should show `"ok": true` and a token.

## 5. Test from outside, as the website would
You need two values from Project Settings (API / API Keys):
the **Project URL** and the **publishable** key (older name: `anon`). These two are safe to put in a web page.
**Never share or paste the secret / `service_role` key or the database password.**

In PowerShell, replace the two placeholders and run:

```powershell
$u='https://YOUR-PROJECT.supabase.co'; $k='YOUR-PUBLISHABLE-KEY'
```
```powershell
Invoke-RestMethod -Method Post -Uri "$u/rest/v1/rpc/login" -Headers @{apikey=$k} -ContentType 'application/json' -Body '{"p_phone":"9000000000","p_pin":"4321"}'
```
Expected: `ok` is True.

```powershell
Invoke-RestMethod -Uri "$u/rest/v1/customers" -Headers @{apikey=$k}
```
Expected: **an error** (table not found). If you see any data, stop and tell me.

- [ ] Remove the test customer: `delete from app.customers where phone = '9000000000';`

## 6. Export CSVs from Google Sheets
Work in a **copy** of the Sheet (File > Make a copy), so formatting changes never touch the live one.

In the copy:
- [ ] Select each date column, then Format > Number > Custom date and time, as `yyyy-mm-dd hh:mm:ss`
      (year-month-day hour:minute:second, 24-hour). Columns: Customers `Joined`; Sessions `Created`;
      Addresses `Created`; Orders `PlacedAt`; Payments `Created`, `TappedAt`; Topups `Time`;
      Adjustments `Time`; Waitlist `Time`.
- [ ] Orders `DeliveryDate` should look like `2026-12-02`.
- [ ] Check `Lat` / `Lng` columns show at least 6 decimals.
- [ ] Remove any columns you added yourself (the upload rejects unknown headings). Tell me what they were.
- [ ] For each tab below: File > Download > Comma-separated values.

Save the files **outside the project folder** (they hold customer data; the project folder gets published).

| Sheet tab | Upload into table |
|---|---|
| Settings | `import.settings` |
| Items | `import.items` |
| Categories | `import.categories` |
| Zones | `import.zones` |
| Customers | `import.customers` |
| Sessions (optional: keeps people logged in) | `import.sessions` |
| Addresses | `import.addresses` |
| Orders | `import.orders` |
| Payments | `import.payments` |
| Topups | `import.topups` |
| Adjustments | `import.adjustments` |
| Waitlist | `import.waitlist` |

Skip any tab that has only headings.

## 7. Upload
- [ ] **Table Editor**, change the schema dropdown from `public` to `import`.
- [ ] Open a table, then Insert > Import data from CSV, and pick the matching file.
- [ ] Uploaded the wrong file? Run `truncate import.TABLENAME;` and upload again.

## 8. Copy into the real tables and check
- [ ] Run `sql/04_import_copy.sql`. Confirm if Supabase warns about a destructive query: it only empties the new tables.
      An error names the bad value; fix it in the Sheet copy, re-upload that tab, run 04 again.
- [ ] Run `sql/05_checks.sql` one block at a time:
  - A: counts match.
  - B: empty, or rows you are happy to leave out.
  - C: a few wallet balances match what those customers see today.
  - D: all `false`.
  - E: only `login`, `logout`, `my_history`.
- [ ] Run the commented-out line in block F to erase the uploaded copies.
- [ ] Delete the CSV files and the Sheet copy.

## 9. Tell me
- "Tables are ready", plus the results of A, D and E (no customer details).
- The Project URL and publishable key.

## Good to know
- This import is a rehearsal. We import fresh data again at switch-over, after cutoff.
- Not built yet (Phase 3): sign-up, placing and cancelling orders, addresses, payments, top-ups, loading the
  shop, the Sheet sync and the keep-alive. Do not point the website at Supabase yet.
- Unlock a customer after 5 wrong PINs: `update app.customers set pin_fails = 0 where phone = '98XXXXXXXX';`

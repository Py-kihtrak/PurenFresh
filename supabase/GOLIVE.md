# Phase 3: test, then switch over

Parts A to C do not touch your live site or live Sheet. Do not merge the `supabase` branch before part D.

## A. Add the shop functions (Supabase SQL Editor)
- [ ] Run `sql/06_shop_functions.sql`, then `sql/07_sheet_sync.sql`. Both are safe to re-run.
- [ ] Run block D of `sql/05_checks.sql`: still all `false`.
- [ ] Run block E. Expect these 14 and nothing else:
      cancel_order, change_pin, delete_address, get_init, i_paid, join_waitlist, login, logout, my_history,
      place_order, register, request_topup, save_address, set_pin.
      After files 08 to 10 (feedback, phone check, riders) the list is 26: add my_feedback, submit_feedback,
      phone_taken, order_check, scan_order, rider_deliver, rider_issue, rider_login, rider_logout, rider_set_pin,
      rider_today, rider_undo. The rider steps are in `RIDERS.md`.

## B. Connect a TEST Sheet
- [ ] Make a fresh copy of your live Sheet (File > Make a copy). The script is copied with it.
- [ ] In the copy: Extensions > Apps Script. Replace all of `Code.gs` with `apps-script/Code.gs`. Save.
- [ ] Reload the Sheet. In **Veg Admin > Setup** run 1, then 2, then (after **Veg Admin > Publish prices**) 3.
      Google asks for permission the first time (spreadsheet, external connection, triggers).
- [ ] Step 2 asks for the **secret** key: Project Settings > API Keys > Publishable and secret API keys,
      the one starting `sb_secret_` (create one if there is none). Type it only into that box.
      It should answer "Connected". If it fails with 401 about use in a browser, stop and tell me: Supabase
      blocks secret keys from callers that look like a browser, and Apps Script may be treated as one.
- [ ] Leave the legacy keys as they are until syncing works. Legacy keys are being retired in early 2027.
- [ ] Do **not** run "Mark shop live" in the test copy.

Anyone who can **edit** a connected Sheet can open its script and read the secret key. Share edit access only
with people you would trust with all customer data.

## C. Test the new website on your computer
In PowerShell, from the project folder:

```powershell
python -m http.server 8000
```
Open http://localhost:8000. Tick each one, and check it appears in the test Sheet:
- [ ] Shop loads with your items and prices.
- [ ] An existing customer logs in with their usual PIN; history and wallet look right.
- [ ] New account with an address; an address outside the area is refused.
- [ ] Place an order. Total, delivery fee and payment ID look right.
- [ ] Tap "I've paid" (do not actually pay). Payments shows `Check` within 5 minutes.
- [ ] Set it to `Paid` in the Sheet. The sheet says "Sent to app" and the website shows paid after a reload.
- [ ] Edit the order, then skip an order. Old lines show `Replaced` / `Cancelled`.
- [ ] Wallet top-up, then an order that uses the credit.
- [ ] Add an Adjustments row, run "Send to app", check the wallet shows its reason and `ADJ-` ID.
- [ ] Give a temporary PIN, log in with it, choose a new PIN, log out and log in again.
- [ ] Change a price, "Publish prices", reload the website.
- [ ] Build buy list; mark a day delivered.
- [ ] Wrong PIN 5 times locks; "Unlock a customer" frees it.

## D. Switch over (just after the 11 PM cutoff; allow an hour)
1. [ ] In the test Sheet: Veg Admin > Setup > Stop automatic sync. Then delete the test Sheet,
       so old test statuses can never reach the app.
2. [ ] In the **live** Sheet's script: Deploy > Manage deployments > Archive. The old site stops taking orders.
3. [ ] Still with the old script, build the buy list and packing slips for the morning.
4. [ ] Back up: File > Make a copy of the live Sheet. Keep a copy of the old script text too (root `Code.gs`).
5. [ ] In Supabase run the `truncate import...` command (block F of file 05). Export fresh CSVs from the
       backup copy and upload them (SETUP.md steps 6 and 7). Run file 04, then check blocks A to D of file 05.
       This also removes all your test orders.
6. [ ] Live Sheet: paste `apps-script/Code.gs`, reload, run Setup 1, 2, Publish prices, Setup 3.
7. [ ] Setup > **Mark shop live**.
8. [ ] Merge the `supabase` branch into `main` and push. Wait for the site to deploy.
9. [ ] Place one small real order, see it in the Sheet, then cancel it.

**If something goes wrong:** put the old `Code.gs` back, create a new web app deployment, put its new link in
the old `index.html` on `main`, and push. Orders already placed in the new system are in your Sheet.
Customers who signed up in the new system would need to create their PIN again.

## Daily routine afterwards
| You want to | Do this |
|---|---|
| Change prices, items, zones or settings | Edit the tab, then **Publish prices** |
| Confirm a payment | Set `Status` in Payments (sends itself) |
| Change an order line's status | Set `Status` in Orders (sends itself) |
| Add refunds or adjustments | Add rows with Phone, Amount and Reason, then **Send to app** (it fills `TxnID`) |
| Buy list and packing | **Build buy list** (fetches latest orders first) |
| Customer locked out | **Unlock a customer** |
| Customer forgot PIN | Only if they message from their own number: **Give a temporary PIN**, send it with the WhatsApp link |

- Edit customer, address and order details in the app only. Sheet edits to those columns are overwritten
  the next time the record changes. Statuses, payment notes and adjustments are yours.
- Old `Topups` rows are no longer sent from the Sheet; use an adjustment instead.
- Google emails you if the 5-minute sync keeps failing. The Sheet copy is your backup, so do not ignore it.

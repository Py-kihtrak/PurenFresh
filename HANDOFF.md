# PurenFresh handoff (2026-12-15)

## Goal
Pure N Fresh: vegetable delivery web app for Hyderabad. Soft launch to a few people until FSSAI is done ("Applied", not licensed). Orders open 4 January.

Stack: single `index.html` (inline CSS/JS) + `links.html`; Supabase RPC backend (source of truth); Google Sheet + Apps Script as admin view; **Cloudflare Pages** hosting at `www.purenfresh.co.in`.

This session: final logo kit, new header/footer, links page, move to Cloudflare, delivery route planner, bulk-order contact.

## Completed (live on `main`, last commit `8844b14`)
- **Branding:** kit logos in `img/pure-n-fresh-*.svg`, favicons in the root, animated badge on the landing screen. Brand name recoloured to site cream `#F2E8CF`; header/footer green `#113F28`.
- **Header:** icon + name centred; the logo row scrolls away on phones (`--lh`, negative sticky `top`), the 56px delivery/login row stays. One row from 760px. **Footer:** stacked logo, gold headings.
- **Logo click:** `goHome()` returns to the shop from order, checkout, edit and sign-up pages. Keeps the bag, except when it holds an order being edited.
- **Bulk/regular orders:** strip under the banner (`introCard()`, `BULK_MSG`) and a button in `links.html`, both open WhatsApp prefilled. No backend.
- Netlify badge spacing and the UPI note removed from the bag bar.
- **Cloudflare Pages** project `purenfresh`: branch `main`, build `sh build.sh`, output `dist`. Served from India (MAA/BOM) on every test so far.
- **Netlify** now only does DNS and the 301 from `purenfresh.co.in` to `www` (first rule in `_redirects`).
- **Route planner:** `../apps-script/Routes.gs` (outside the repo), tests in `Routes.test.js` (`node Routes.test.js`, all passing, fake Sheet and Maps). Any number of riders via `ROUTE.riders`, one booking drop only if riders cannot finish on time, one shared link per 4 stops.

## Rider delivery system (built 22 Dec on `dev`, not committed, not run live)
- `supabase/sql/10_riders.sql`: `app.riders`, `app.rider_sessions` (30 days), order columns `qr_code` (8 random chars,
  32-letter alphabet), `rider` (phone), `route` (name), `stop_no`, `bags`, `delivered_at/by`, `issue`, `issue_at`.
  Public: `rider_login/set_pin/logout/today/deliver/undo/issue`, `scan_order`, `order_check`. Sheet only:
  `sync_riders`, `sync_rider_temp_pin`, `sync_routes`. `07` re-run adds DeliveredAt, Rider, Issue to `sync_pull`.
- `rider.html` serves `/rider` and `/o/<code>` (Cloudflare rule written by `build.sh` into `dist/_redirects`).
  Demo mode: rider 9876500002, PIN 1234; codes DEMOD101..DEMOD401; customer last 4 = 0 + last 3 of the id.
- Sheet: Riders tab (published with Publish prices), "Give a rider a temporary PIN", NOT PAID tick box on BuyList
  (unticked unpaid orders are not bought, packed or routed), rider names as Vehicles, one stop number per order,
  Bags column, "Send to riders" (Packing re-sort, Labels tab, re-plan warning). Tests: `node Riders.test.js`.
- Test steps: `supabase/RIDERS.md`. Not done: SQL never run (no local Postgres); live sign-in, scanning on a phone,
  the Cloudflare rewrite and printing.

## Current state
- Working tree clean except this file and untracked `.impeccable/` (design-checker settings, do not commit).
- Verified live: both pages, the apex redirect, private files hidden.
- `Routes.gs` is in the live Sheet and automatic sync is on (user confirmed 15 Dec). Not confirmed: the shared route link on a phone.
- Not confirmed: Airtel and Vi speed; bulk WhatsApp links on a phone; login/order/map on `www`; `Code.feedback.gs` live in the Sheet, "Mark shop live" clicked.
- QR code made and shared by the user. `https://www.purenfresh.co.in/links` must keep working.

## Dead ends / gotchas
- **Cloudflare Workers** hosting was rejected: Jio went to Amsterdam/Singapore. Pages uses different addresses and stays in India. `wrangler.jsonc` is only there for a possible future move.
- Do not move the nameservers to Cloudflare without re-testing: a proxied free zone would probably get the slow addresses. `www` must stay a plain CNAME to `purenfresh.pages.dev`.
- Cloudflare does not support 404 rules in `_redirects`. `build.sh` is the allowlist: **a new public file must be added there** or it will not be published.
- Do not delete the Netlify site or its DNS. Each push to `main` still costs 15 of 300 monthly Netlify credits unless its auto-publishing is stopped.
- Files are CRLF on disk (`core.autocrlf=true`): match line endings in scripted edits.
- `/img/*` is cached for 30 days: use a new filename when an image changes.
- Built-in browser pane throttles animation (about 3 frames in 2 s); slow badge there is not a bug.
- Apps Script Maps has no two-wheeler mode (plans by car roads). Google links allow 3 waypoints + destination on mobile browsers.
- Route settings live in `Routes.gs`, not the Settings tab: that tab is published to the app.
- Sheet sync never deletes: use Clear contents, not row deletion. Zone and Settings edits need **Publish prices**.
- House numbers such as `12-5-44` can turn into dates in Orders `Address`. User chose to skip the fix (15 Dec). The planner shows "CHECK HOUSE NUMBER IN THE APP" for those rows.
- `PROMO` must stay top-level.
- The logo kit folder has moved from Downloads; use the files in `img/`.

## Next steps
- [ ] Work on branch `dev` (preview `https://dev.purenfresh.pages.dev`, same real database), then merge into `main`.
- [ ] `../apps-script/Profit.gs` (new): Purchases, Expenses and Daily profit tabs. `Code.feedback.gs` has the menu lines and a safer default date in `askDate_`. Tests: `node Profit.test.js`. Not confirmed in the live Sheet.
- [ ] "Orders open from 4 January" (`PROMO.notice`) is only text: the shop accepts orders now. Proposed: block orders in `place_order` until the date, and drop the notice by itself on the day. Awaiting approval.
- [ ] Clear test orders from Supabase and the Sheet before opening.
- [ ] Run `supabase/sql/09_phone_check.sql` (sign-up says early when a number already has an account; the page works without it, but only says so on the last step).
- [ ] Check live: Forgot PIN panel (`openForgot`), login with a temporary PIN (Sheet menu -> Supabase -> normal login box, valid 24 hours), mandatory digits-only new PIN panel with Log out link (`sheet(h, true)`, `lockSheet`). All tested in demo mode only; the user tested a temporary PIN login live on 16 Dec.
- [ ] Supabase free plan has no automatic backups. The Sheet sync copies orders, customers, addresses and payments, but is not a restorable backup. Offered: a free regular backup before 4 January, or Pro at $25/month.
- [ ] Ask for bulk minimum quantity and notice period, then add them to the strip.
- [ ] Regular orders, brainstorm only: saved basket + chosen days, customer confirms and pays that day's price, Sheet lists who is due. Automatic wallet orders later.
- [ ] High-rise deliveries, brainstorm only: 10 customers per building and day, Rs 500 minimum outside zones. Open: fee, when to collect payment, rules approval.
- [ ] Small old bug: on small phones the category pills (`.rail` z-index 6) can cover the bag bar (`.bar` z-index 5).
- [ ] Clean-up: stop Netlify auto-publishing, remove the `trial` address, decide if `links.html` should leave `noindex`.

## Rules
- Customers and orders are never publicly readable. Secret key never in chat or the page.
- Brainstorm and get approval before big changes; show mockups first (temporary `preview/` folder, deleted after approval). Commit or push only when asked: the user runs the git commands.
- Concise answers; no invented claims.

## Key files
- `index.html`, `links.html`, `rider.html`
- `supabase/sql/10_riders.sql`, `supabase/RIDERS.md`, `../apps-script/Riders.test.js`
- `build.sh`, `_redirects`, `_headers`
- `../apps-script/Routes.gs`, `Routes.test.js`, `Code.feedback.gs` (`Code.gs` is the untouched original)
- `supabase/sql/06_shop_functions.sql` (zones, orders, `place_order`, `next_date`), `07_sheet_sync.sql`
- `supabase/GOLIVE.md`, `supabase/SETUP.md`

## Testing without the backend
Copy the site to the scratchpad, set `const SUPA_URL='';` (demo mode), serve with `python -I -m http.server`. Demo login: seed `localStorage` `veg_demo3` and `veg_me` (`token:'demo'`). Check at 360x740 and 1280x800.

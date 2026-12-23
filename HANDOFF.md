# PurenFresh handoff (2026-12-23)

## Goal
Pure N Fresh: vegetable delivery web app for Hyderabad. Soft launch to a few people until FSSAI is done ("Applied", not licensed). Orders open 4 January 2027, first delivery Tuesday 5 January.

Stack: single `index.html` (inline CSS/JS) + `links.html` + `rider.html`; Supabase RPC backend (source of truth); Google Sheet + Apps Script as admin view (`../apps-script`, outside the repo). Hosting, DNS, deploys and free-plan limits: see **`HOSTING.md`**.

## Live on `main` (last commit `e535354`, `www.purenfresh.co.in`)
- **Branding:** kit logos in `img/pure-n-fresh-*.svg`, favicons in the root, animated badge on the landing screen. Brand name cream `#F2E8CF`, header/footer green `#113F28`.
- **Header:** icon + name centred; on phones the logo row scrolls away (`--lh`, negative sticky `top`) and the 56px delivery/login row stays. One row from 760px. **Footer:** stacked logo, gold headings. `goHome()`: logo returns to the shop from every page (keeps the bag unless it holds an order being edited).
- **Links page** `links.html` (target of the shared QR code, must keep working at `/links`), with a bulk-order button.
- **Bulk/regular orders:** strip under the banner (`introCard()`, `BULK_MSG`) opens WhatsApp prefilled. No backend. Netlify badge spacing and the UPI note removed from the bag bar.
- **Sign-up:** class `rev` (was `back`, which shrank the panel to 44px). `nextSignup` checks `phoneTaken` on page 1 (5 s race) and shows "already has an account, Log in". Needs `09_phone_check.sql` in Supabase, otherwise the error only shows on the last step.
- **PINs:** Forgot PIN panel (`openForgot`) explains the temporary PIN, then WhatsApp or "I have a temporary PIN" (`openLogin({temp:true})`). Temporary PIN from the Sheet: valid 24 hours, replaces the old PIN, logs out every device. Next login opens a **mandatory** new-PIN panel (`openSetPin(true)`, `sheet(h,true)`, `lockSheet` makes the page inert; no Escape/backdrop close), digits only, with "Not you? Log out" (`#s_out`). 5 wrong PINs lock the account until Unlock or a temporary PIN.
- **Visual audit fixes:** rail padding, card text aligned with photos, map pin offset on phones, dead CSS removed.

## On `dev` only (commit `b6350cc`, preview `https://dev.purenfresh.pages.dev`)
**Rider delivery system**, not yet run live:
- `supabase/sql/10_riders.sql`: `app.riders`, `app.rider_sessions` (30 days), order columns `qr_code` (8 random chars, 32-letter alphabet), `rider`, `route`, `stop_no`, `bags`, `delivered_at/by`, `issue`, `issue_at`. Public: `rider_login/set_pin/logout/today/deliver/undo/issue`, `scan_order`, `order_check`. Sheet only: `sync_riders`, `sync_rider_temp_pin`, `sync_routes`. Re-run `07` to add DeliveredAt, Rider, Issue to `sync_pull`.
- `rider.html` serves `/rider` and `/o/<code>` (rule written by `build.sh` into `dist/_redirects`). Demo mode: rider 9876500002, PIN 1234; codes DEMOD101..DEMOD401; customer last 4 = 0 + last 3 of the id.
- Sheet: Riders tab (published with Publish prices), "Give a rider a temporary PIN", NOT PAID tick box on BuyList (unticked unpaid orders are not bought, packed or routed), rider names as Vehicles, one stop number per order, Bags column, "Send to riders" (Packing re-sort, re-plan warning), "Print labels" (50 x 75 mm pages, print or Save as PDF; QR drawn by `qrMatrix_` in Routes.gs, version 3-M, no outside QR service). Labels and RiderMessages tabs removed (WhatsApp backup under the Routes notes). Tests: `node Riders.test.js` (QR read-back with Reed-Solomon check).
- Test steps: `supabase/RIDERS.md`.

**SEO (2026-12-23, from a Screaming Frog crawl that found only the homepage, 40 words, no H1, no meta description):**
- `index.html`: title "Pure N Fresh | Fresh Vegetable Delivery in Hyderabad", meta description, canonical `https://www.purenfresh.co.in/`. `<html lang="en">` (was `te`); Telugu names wrapped in `lang="te"` (4 places). Removed `document.title=st.brand` so the script no longer shortens the title.
- Static `<section class="about">` after `</main>` with the only H1 ("Fresh vegetable delivery in Hyderabad") and ~80 words for crawlers that skip JavaScript. It hard-codes the 11 PM cutoff and the areas Neredmet, Sainikpuri, Alwal, Malkajgiri, ECIL: update it by hand if the Sheet changes them.
- New `robots.txt` (blocks `/rider`, `/o/`; points to the sitemap) and `sitemap.xml` (homepage only), both in `build.sh`.

## Apps Script (`../apps-script`, pasted into the Sheet by the user)
- `Code.feedback.gs` is the main script (`Code.gs` is the untouched original). Menu has Plan/Replan routes, Start purchases for a day, Update daily profit. `askDate_` defaults to today before noon, else tomorrow. `room_` adds rows (+500) before sync writes, so tabs never run out.
- `Routes.gs` (+ `Routes.test.js`): any number of riders via `ROUTE.riders`, riders finish by `doneHour` 9 and end at the last stop, one booking drop only if riders cannot finish, one shared link per 4 stops, no origin (starts from the rider's location). Live in the Sheet, sync on.
- `Profit.gs` (+ `Profit.test.js`): Purchases, Expenses, Daily tabs, created on first use of their menu items. Sales count only after "Mark a day as delivered". Adjustments starting "Top-up" are not losses. `pfRoom_` adds rows. Tested on a fake Sheet only.
- Run all tests: `node Routes.test.js`, `node Profit.test.js`, `node Riders.test.js`.

## Current state
- Uncommitted on `dev`: this file, `HOSTING.md` (new), `supabase/RIDERS.md`, `.gitignore` (ignores `.claude/handoff/`), SEO changes (`index.html`, `build.sh`, new `robots.txt`, `sitemap.xml`). Untracked `.impeccable/` (design-checker settings, never commit).
- Verified live: www, apex 301 to www, `dev` preview, private files hidden. `/rider` is 404 on www until `dev` is merged.
- Not verified: riders SQL in Supabase, rider sign-in, phone camera scan, `/o/<code>` rewrite, print pop-up from a real Sheet, printed label scanning; Profit tabs and row growth in the real Sheet; Airtel/Vi speed; bulk WhatsApp links on a phone.

## Decided (don't reopen)
- Keep Plus Jakarta Sans and the cream background (audit flags them; brand choice).
- Price for pc/bunch/pack is per 1 unit (Step only changes the +/- increment); kg Price is per 500 g. Total paid on Purchases is real money for the quantity actually bought.
- Labels print via Veg Admin > Print labels as PDF; QR from the script's own encoder. Riders never see payment.
- House numbers like `12-5-44` may turn into dates in Orders `Address`: fix skipped; the planner flags them.
- Hosting stays on Cloudflare Pages with DNS at Netlify (see `HOSTING.md` for why).

## Dead ends / gotchas
- Cloudflare **Workers** and moving nameservers to Cloudflare: Jio routed to Amsterdam/Singapore. Details in `HOSTING.md`.
- `build.sh` is the publish allowlist: a new public file must be added there.
- Line endings: CRLF on disk (`core.autocrlf=true`), except `build.sh`, `_redirects`, `Routes.gs`, `Routes.test.js` (LF). Match them in scripted edits.
- `/img/*` is cached 30 days: new filename when an image changes.
- Built-in browser pane throttles animation; a slow badge there is not a bug.
- Apps Script Maps has no two-wheeler mode. Google links allow 3 waypoints + destination on mobile.
- Route settings live in `Routes.gs`, not the Settings tab (that tab is published to the app).
- Sheet sync never deletes: use Clear contents, not row deletion. Zone and Settings edits need **Publish prices**. Don't rename Sheet tabs (scripts find them by name); hiding is fine.
- `PROMO` must stay top-level.

## Next steps
- [ ] Test the rider system on `dev` with `supabase/RIDERS.md`, then merge `dev` into `main`. Before debugging Sheet behaviour, confirm the newest `Code.feedback.gs` and `Routes.gs` are pasted in.
- [ ] Run `09_phone_check.sql` and `10_riders.sql` (+ re-run `07`) in Supabase if not done.
- [ ] Awaiting approval: block orders in `place_order` until 4 January and drop `PROMO.notice` by itself on the day. Today the shop accepts orders.
- [ ] Before opening: clear test orders (truncate orders, lines, payments, topups, adjustments, feedback, login_failures; keep customers). The user runs it.
- [ ] Supabase free plan has no automatic backups; offered a free regular backup before 4 January.
- [ ] Open offers: profit tracking option B (one Daily row per day: type Mandi total and Other costs, script fills the rest, auto update on delivered) vs A (current per-item Purchases) vs C (one Spend tab); optional "Day profit" column on Purchases; "Show daily tabs only" button.
- [ ] Ask for bulk minimum quantity and notice period, then add them to the strip.
- [ ] Brainstorm only: regular orders (saved basket + days); high-rise deliveries (10 customers per building and day, Rs 500 outside zones; open: fee, payment timing, rules).
- [ ] SEO: after the SEO work is live, check the page on a phone, submit `sitemap.xml` in Google Search Console, and track 3-5 terms (e.g. "vegetable delivery Neredmet"). Later: Google Business Profile (user will create it). Skipped on purpose: FAQ/product schema, OG images.
- [ ] Small bug: on small phones `.rail` (z-index 6) can cover the bag bar `.bar` (z-index 5).
- [ ] Clean-up: stop Netlify auto-publishing, remove the `trial` address, decide on `noindex` for `links.html`.

## Rules
- Work on `dev`; the user commits, pushes and merges. Brainstorm and get approval before big changes; mockups first in a temporary `preview/` folder, deleted after approval.
- Customers and orders are never publicly readable. Secret key never in chat or the page. Never put the user's personal phone number or PIN in files or git.
- Concise plain answers; no invented claims.

## Key files
- `index.html`, `links.html`, `rider.html`, `build.sh`, `_redirects`, `_headers`, `HOSTING.md`
- `supabase/sql/06_shop_functions.sql` (zones, orders, `place_order`), `07_sheet_sync.sql`, `09_phone_check.sql`, `10_riders.sql`; `supabase/RIDERS.md`, `GOLIVE.md`, `SETUP.md`
- `../apps-script/Code.feedback.gs`, `Routes.gs`, `Profit.gs` and their tests

## Testing without the backend
Copy the site to the scratchpad, set `const SUPA_URL='';` (demo mode), serve with `python -I -m http.server`. Demo login: seed `localStorage` `veg_demo3` and `veg_me` (`token:'demo'`). Check at 360x740 and 1280x800.

# PurenFresh handoff (2026-12-14)

## Goal
Pure N Fresh: vegetable delivery web app for Hyderabad, soft-launching to a few close people until FSSAI and paperwork are done (FSSAI is "Applied", not licensed). Orders open from 4 January.

Stack: single `index.html` (inline CSS/JS), Supabase RPC backend (source of truth), Google Sheet + Apps Script as admin view, Netlify hosting, domain `purenfresh.co.in` (Netlify DNS).

Now being discussed: **delivery to high-rise apartments** outside the delivery zones.

## Completed
- Welcome popup on every load for logged-out users, and "Orders open from 4 January" notice. Remove with `PROMO` in `index.html`.
- Dark header (`#12372A`).
- Order feedback: five faces after Delivered, reason chips, comment, call-me. RPCs `submit_feedback`, `my_feedback` (`supabase/sql/08_feedback.sql`), `sync_pull` returns `feedback` (`07_sheet_sync.sql`). User has run both SQL files.
- `../apps-script/Code.feedback.gs` (outside the repo): Feedback tab, email alert for ratings 3 and below. `Code.gs` is the untouched original.
- Domain connected to Netlify.

## Current state
- Branch `supabase`: clean before this file, last commit `6039d8a`, level with `origin/supabase`, 18 commits ahead of `main`.
- No tests exist. No failing checks known.
- `HANDOFF.md` (new) and the `_redirects` line that hides it from the live site are uncommitted.
- Not confirmed: `Code.feedback.gs` pasted into the live Sheet, test feedback email sent, automatic sync on, "Mark shop live" clicked, which branch Netlify deploys.
- High-rise feature: brainstorm only, no code.

### High-rise proposal (not yet approved)
- User's rule: minimum 10 orders, minimum value ₹500 if outside the zones.
- Suggested: 10 different customers, same delivery day, fixed slot with cut-off; "6 of 10" counter; missed slot rolls over or cancels free; ₹500 per order; Buildings list in the Sheet (published like Zones); one resident point person per building; pilot 2-3 buildings.
- Open: delivery fee; hold payment until unlocked or take upfront; approval of the rules.
- Research found no published per-society minimums.

## Dead ends / gotchas
- Sheet sync never deletes. Clear test data with **Clear contents**, not row deletion (deleted rows made new orders append far down). This caused the "orders not syncing" report; `PULL_SINCE` was a wrong first guess.
- Zone edits in the Sheet do nothing until **Publish prices**.
- `pin_hash` not appearing in the Sheet is by design.
- "Site not live" on home Wi-Fi was stale ISP DNS, not a Netlify fault.
- `PROMO` must stay top-level (nested scope gave `PROMO is not defined`).
- Screenshots crop at the 375 mobile preset; use 340x720.

## Next steps
- [ ] Get the user's decisions on the open high-rise questions.
- [ ] Read the out-of-zone path (`join_waitlist`, address save and order checks in `06_shop_functions.sql`, address screen in `index.html`).
- [ ] Present the design; build only after approval.
- [ ] Confirm go-live items: Sheet script, sync, test email, test order then clear, "Mark shop live".
- [ ] Later, optional: security headers in `_headers`, title/share/canonical tags for the domain, rotate Supabase secret key once the old Sheet is retired, merge `supabase` into `main`.

## Rules
- Customers and orders never publicly readable. Secret key never in chat or the page.
- Big changes only after approval. Commit only when asked.
- Concise answers; no invented claims.

## Key files
- `index.html`
- `supabase/sql/06_shop_functions.sql` (zones, addresses, orders, waitlist)
- `supabase/sql/07_sheet_sync.sql`, `08_feedback.sql`
- `supabase/GOLIVE.md`, `supabase/SETUP.md`
- `../apps-script/Code.feedback.gs`
- `_redirects`, `_headers`

## Testing without the backend
Copy the site to the scratchpad, set `const SUPA_URL='';` (demo mode), serve with `python -I -m http.server`.

# Hosting (reference, updated 2026-12-23)

## Addresses
| Address | Served by | Notes |
|---|---|---|
| `https://www.purenfresh.co.in` | Cloudflare Pages, project `purenfresh`, branch `main` | The live shop. Main address. |
| `https://purenfresh.co.in` | Netlify | Only a 301 to `www` (first rule in `_redirects`). |
| `https://dev.purenfresh.pages.dev` | Cloudflare Pages, branch `dev` | Preview for testing. Uses the **same real Supabase**. |
| `https://trial.purenfresh.co.in` | Cloudflare Pages | Left from the move. Can be removed. |
| `https://purenfresh.pages.dev` | Cloudflare Pages | Pages' own address; `www` points here. |
| `https://www.purenfresh.co.in/links` | Cloudflare Pages | Target of the printed/shared QR code. Must keep working. |

## DNS (managed in Netlify)
Nameservers are Netlify's (`dns1..4.p05.nsone.net`).
- `purenfresh.co.in`: NETLIFY record to `purenfresh.netlify.app`
- `www.purenfresh.co.in`: CNAME to `purenfresh.pages.dev` (plain, not proxied)
- `trial.purenfresh.co.in`: CNAME to `purenfresh.pages.dev`
Do not delete the Netlify site or its DNS zone: the apex redirect and all records live there.

## Cloudflare Pages settings
- Git: `Py-kihtrak/PurenFresh`. Production branch `main`; every other branch gets a preview at `<branch>.purenfresh.pages.dev`.
- Build command `sh build.sh`, output folder `dist`.
- `build.sh` copies only the public files (`index.html`, `links.html`, `rider.html`, `404.html`, favicons, `img/`, `_headers`) and writes Cloudflare's own `_redirects` (`/o/*` to `/rider`). Anything not listed is never published, so `supabase/`, `HANDOFF.md`, `HOSTING.md` stay private. **Add new public files there.**
- Custom domains: `www.purenfresh.co.in`, `trial.purenfresh.co.in`.
- `wrangler.jsonc` is only for a possible future Workers move; Pages ignores it.

## Deploying
1. Work and push on `dev`. Cloudflare builds the preview in a few minutes.
2. When it's checked, merge `dev` into `main` and push. The live site updates in a few minutes.
3. To undo a bad release: Cloudflare dashboard > Workers & Pages > `purenfresh` > Deployments, pick the previous production deployment, **Rollback**.
- `img/*` is cached for 30 days: give a changed image a new filename.
- Netlify still builds on every push to `main` unless its auto-publishing is stopped: each production deploy costs 15 of 300 free monthly credits.

## Free plan limits (as checked in December 2026)
- **Cloudflare Pages:** 500 builds a month, 1 build at a time, 20,000 files, 25 MiB per file. Static traffic not metered. No badge.
- **Netlify:** 300 credits a month; only needed for DNS and the redirect.
- **Supabase:** free plan, no automatic backups.

## Why it is set up this way
- Netlify's free plan showed a badge and limited deploys, so the shop moved to Cloudflare Pages (December 2026) with zero downtime: `www` was switched first, then the apex redirect.
- Speed: Pages addresses served Jio and Wi-Fi users from Chennai (MAA) and Mumbai (BOM). Cloudflare **Workers** and a Cloudflare-proxied free zone routed Jio to Amsterdam/Singapore, so they were rejected.
- So: keep DNS at Netlify and `www` as a plain CNAME. **Don't move the nameservers to Cloudflare** without re-testing the location (`/cdn-cgi/trace`, look at `colo=`) on Jio, Airtel and Vi.
- Cloudflare Pages `_redirects` doesn't support 404 rules, which is why `build.sh` is an allowlist instead.

## Checks
- Location: open `https://www.purenfresh.co.in/cdn-cgi/trace` and read `colo=` (MAA, BOM or HYD is good).
- Private files: `https://www.purenfresh.co.in/supabase/SETUP.md` must be 404.
- Redirect: `https://purenfresh.co.in/links` must go to `https://www.purenfresh.co.in/links`.

# Deploying the Rep Today landing site to Cloudflare Pages

The marketing site in this directory (`gtm/03-site/`) is **pure static HTML** - no
build step, no bundler, no framework.
The pages are not self-contained: deploy the directory whole.
All four read one stylesheet, `/site.css`, the fonts in `/fonts/` (cut from the app's bundled Bricolage Grotesque and Inter, each family's license beside them) and the Trainer poses in `/img/` (converted from the app's own art); `docs/asset-attribution.md` records where each came from.
Both landing pages load `/waitlist.js` (the Waitlist form, the Source links and the two web events) and `/session.js` (the pinned timer and step list that move as the page scrolls; it sends and stores nothing, and the page reads as a plain long page without it).
Nothing is fetched from a third party.
The four A/B report screenshots (`screenshot-*.png`) live in `artifacts/reports/landing-ab-screenshots/`, outside this directory, so the site no longer serves them; keep report artifacts out of here, because a deploy publishes every file in it.
Cloudflare Pages serves this directory as-is.

- `index.html` - variant **A** ("Open the app. The workout is already there."), served at the site root (`/`).
- `index-b.html` - variant **B** ("Missing a day never zeroes you out."), reachable at `/index-b` (or `/index-b.html`).
- `privacy.html` - the Privacy Policy, at `/privacy`.
- `support.html` - the support page with the contact email, at `/support`.

Both landing pages are the same layout, "the scroll is a session": Warm-Up, three Rounds, Cooldown and Done, with the sign-up form once, in Done.
B differs from A only in its title and description, its hero copy, and the score section, which sits first under the hero instead of in the Cooldown.
Edit both files together; `tools/waitlist/check-site.py` fails when their sign-up forms drift apart.

## Which route is live

The live route is the manual Wrangler deploy in section 1 (observed 2026-10-20: the live index page lags `main`'s `gtm/03-site/index.html`, and GitHub shows no Cloudflare Pages deployments or statuses), so merging to `main` publishes nothing by itself.
A deploy publishes everything under `gtm/03-site` on `main`, including any Waitlist change merged there.
The Waitlist went live with production deployment `fc6c12eb` on 2026-10-21 (from `main` 41c73df, after the captain saw the full live-versus-main difference and a preview); the record, including the production Kit form's custom fields, is `artifacts/reports/US-WL12/validation.md`.

## 1. Deploy from the CLI (Wrangler)

Run from the **repo root** so the directory argument matches:

```bash
npx wrangler pages deploy gtm/03-site --project-name reptoday-site
```

- First run: Wrangler prompts to log in and to create the `reptoday-site` project
  if it does not exist. Answer yes.
- `gtm/03-site` is both the root **and** the output directory - there is no build
  output subfolder because there is no build.
- `_headers` and `_redirects` at the top of `gtm/03-site` are picked up
  automatically by Pages.
  `_redirects` is required: it carries the four Waitlist Source links (see "The Source links" below).

## 2. Or wire it up in the Cloudflare dashboard (Git integration)

This route is not connected today; connecting it makes every merge to `main` a production deploy.

If you prefer auto-deploy on push instead of manual Wrangler runs, connect the
repo in **Workers & Pages -> Create -> Pages -> Connect to Git** and use exactly:

| Setting                     | Value                          |
| --------------------------- | ------------------------------ |
| Production branch           | `main`                         |
| Framework preset            | **None**                       |
| Build command               | *(leave empty)*                |
| Build output directory      | `gtm/03-site`                  |
| Root directory              | *(leave empty / repo root)*    |

There is no build command and no build output subdir: the output directory *is*
the source directory.

## 3. One manual step the captain must do (custom domain)

This is the only step that touches the Cloudflare account/DNS, and it is a
one-time click - **the crewmate deliberately does not do it.**

1. Open the `reptoday-site` Pages project -> **Custom domains** -> **Set up a
   custom domain**.
2. Enter `reptoday.app` and confirm.

Because **reptoday.app was purchased through Cloudflare**, DNS is already in this
same account, so Cloudflare adds the CNAME/route automatically - no manual DNS
records needed. Optionally repeat for `www.reptoday.app` and let Cloudflare
redirect it to the apex.

## The Source links (`_redirects`)

`_redirects` is required, not optional.
It rewrites the four Waitlist Source links (`/tiktok`, `/youtube`, `/reddit`, `/network`, each with or without a trailing slash) to the landing page, which reads the tag from the URL.
Without it the links rely on Pages' implicit fallback for unmatched paths, which a top-level `404.html` would turn off.
Its header comment explains why the target is `/` rather than `/index.html` and why the site must have no top-level `404.html`; `tools/waitlist/check-site.py` fails when a rewrite is missing or a `404.html` appears.
The two anonymous web events the pages send are described in `convex/README.md` ("Web events").

## HTTPS / TLS

Nothing to configure. `.app` is on the **HSTS preload list** (HTTPS-only in every
major browser), and Cloudflare Pages auto-provisions the TLS certificate and
serves every request over HTTPS. That is why `_headers` sets **no**
`Strict-Transport-Security` header by hand - it would be redundant.

## Look at it locally

```bash
python3 tools/waitlist/stub-receiver.py &
npx wrangler pages dev gtm/03-site --port 8788
```

`wrangler pages dev` serves `_redirects` and the extensionless paths (`/index-b`, `/privacy`, `/support`) the way Pages does; a plain file server does not.
The pages address their files from the site root (`/site.css`, `/fonts/...`), so opening an HTML file straight from disk shows it unstyled.
A local page posts its sign-up to the stub and never to Kit (`tools/waitlist/README.md`, "Try the site locally").

## Not in scope here

- **True A/B split between `index.html` and `index-b.html`.** Serving different
  variants to different visitors at the same `/` URL requires a **Cloudflare
  Worker** (or Pages Functions) doing cookie-stable bucketing. That is out of
  scope for this repo-side prep. Until then, variant B lives at its own path
  (`/index-b`) and A is the root.
- **Content-Security-Policy.** Omitted for now; see the comment in `_headers`.
  The Kit embed script is gone (the form is first-party, `waitlist.js`), but the form still
  posts to `app.kit.com`, frames Kit's reCAPTCHA check from there when Kit asks, and the web
  events post to the Convex site, so a verified CSP needs `connect-src` and `frame-src` for
  those origins.
  Authoring one is a follow-up.
- **`/waitlist.js` cache time on reptoday.app (known deviation, 2026-10-21).** `_headers` gives the
  script `max-age=0`, and `reptoday-site.pages.dev` serves exactly that, but reptoday.app's Cloudflare
  zone serves it with `max-age=14400`, so a returning visitor's browser can keep an old script for up to
  4 hours after a fix. The fix is a zone setting in the Cloudflare dashboard, not this directory:
  Caching > Configuration > Browser Cache TTL "Respect Existing Headers", or a Cache Rule for
  `/waitlist.js` that respects origin headers. Accepted for now.

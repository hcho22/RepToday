# US-SC09: The landing pages say 5 to 30

Validated on 2026-12-08 against a local preview.

## Change

- `gtm/03-site/index.html`: the hero, the duration-chip station and the Free plan list now say "a complete session, 5 to 30 minutes, no equipment", "anywhere from 5 to 30 minutes" and "All durations, 5 to 30 minutes".
- `gtm/03-site/index-b.html`: the duration-chip station and the Free plan list say the same.
- `privacy.html` and `support.html` claim no session length, before or after.
- The phone mockup's chips already ended at 30 minutes, so they are unchanged.

## Checks

- `grep -nE '60|45' gtm/03-site/*.html` returns only the two `1:45` clocks.
- `python3 tools/waitlist/check-site.py` prints `check-site: ok`, and `python3 tools/waitlist/test-check-site.py` passes its 24 tests.
- Local preview per `gtm/03-site/DEPLOY.md` ("Look at it locally"): `python3 tools/waitlist/stub-receiver.py` and `npx wrangler pages dev gtm/03-site --port 8788`, captured in an isolated headless Chrome at 1440 x 900 and 390 x 844, with each changed line scrolled to the middle of the viewport.

## Screenshots

| Variant | Line | 1440 px | 390 px |
| --- | --- | --- | --- |
| A (`/`) | Hero | `variant-a-1440px-1.png` | `variant-a-390px-1.png` |
| A (`/`) | Duration chip | `variant-a-1440px-2.png` | `variant-a-390px-2.png` |
| A (`/`) | Free plan | `variant-a-1440px-3.png` | `variant-a-390px-3.png` |
| B (`/index-b`) | Duration chip | `variant-b-1440px-1.png` | `variant-b-390px-1.png` |
| B (`/index-b`) | Free plan | `variant-b-1440px-2.png` | `variant-b-390px-2.png` |

Production publication is US-SC12 and needs the captain's approval; nothing was deployed.

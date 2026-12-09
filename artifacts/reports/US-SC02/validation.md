# US-SC02: stored 45/60 values snap to 30 - validation

A user who chose 60 minutes on an earlier build opens on 30, with five chips, and is asked nothing.
The stored default is rewritten to 30 once and recorded for the account; past records keep what they stored.
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: lengths and clamps"); the unit coverage is the matching row of `docs/test-coverage.md`.

## Environment

- Xcode 26.5 (17F42), a lane-owned iPhone 16 Simulator on iOS 18.6, erased once at the start, never between the two installs.
- `main` at `a232244` (CFBundleVersion 7, the build-7 equivalent) built from `git archive`, then this branch (also CFBundleVersion 7) installed over it with `simctl install`.
- Throwaway XCUITest walks (not committed) drove both builds with synthetic data; observed 2026-12-08.
  `simctl-installs.log` records both installs and the store before and after.

## Scenarios

| Requirement | Observed | Result | Evidence |
| --- | --- | --- | --- |
| On `main`: onboard choosing 60 | Today on Push Day, 60 selected ("Runs 57 of your 60 minutes") | Pass (baseline) | `before-main-today-60.png` |
| Stored before the upgrade | `{"defaultMinutes":60,"onboardingSeedMinutes":60}` | Pass (baseline) | `simctl-installs.log` |
| After installing this branch over it | No error, no prompt; Today on Push Day, 30 selected, five chips 5-30, no 60 chip | Pass | `after-upgrade-today-30.png`, `../US-SC03/xcuitest-log.txt` |
| Stored default rewritten once | `{"defaultMinutes":30,"onboardingSeedMinutes":30}`, one profile change waiting for the account | Pass | `simctl-installs.log`, `SessionLengthCapTests` |
| Past logs untouched | The 45-minute session finished after the upgrade logs `requestedMinutes` 45 | Pass | `simctl-installs.log`, `../US-SC03/` |
| No session past 30 | Today plans the 30-minute session ("31 minutes": planned within the engine's tolerance, as `main` plans 30); `assemble(60)` builds the 30-minute session | Pass | `after-upgrade-today-30.png`, `SessionLengthCapTests` |
| An account holding 60 | Combines onto a phone as 30 and the account's copy is rewritten to 30 | Pass (unit) | `UsingWithoutAnAccountTests` |
| The Coach's view of today | Reports 30 for a stored 60 default or a stored 60 choice | Pass (unit) | `SessionLengthCapTests` |

Not covered here: the account copy reaching the development Convex deployment (no live account in the walk; the outbox row and the fake-server combine test stand for it).

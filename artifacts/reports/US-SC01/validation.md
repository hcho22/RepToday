# US-SC01: five lengths, one owner - validation

The app offers 5, 10, 15, 20 and 30 minutes, from one owner (`Services/Engine/SessionLength.swift`).
Today's chips, onboarding's "How long do you usually have?" grid and the first onboarding screen's strip read it, and the strip's spoken label, "Sessions from 5 to 30 minutes", is built from it.
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: lengths and clamps"); the unit coverage is the matching row of `docs/test-coverage.md`.

## Environment

- Xcode 26.5 (17F42), a lane-owned iPhone 16 Simulator on iOS 18.6, erased before each walk, with synthetic onboarding answers (name "Riley", age 30, the on-device stub sign-in).
- A throwaway XCUITest walk (not committed) installed this branch's Debug build, walked onboarding from the first screen and opened Today; observed 2026-12-08.
- Four looks: system light and dark at the default text size (`large`) and at `accessibility-extra-extra-extra-large`.
  The app is dark-only (`UIUserInterfaceStyle: Dark`), so the light and dark captures render the same, as they do on `main`.

## Scenarios

| Requirement | Observed | Result | Evidence |
| --- | --- | --- | --- |
| Strip label from the owner | XCUITest read "Sessions from 5 to 30 minutes" in all four looks | Pass | `xcuitest-log.txt`, `OnboardingStoryEvidenceTests` |
| Strip draws five tiles, 30 last | Five tiles 5-30 at the fixed 20 pt numerals, none clipped, default and AX5 | Pass | `onboarding-strip-*.png` |
| First screen copy | "Five minutes or thirty." (it said "sixty" on `main`; changed here because it is on the screen this story covers) | Pass | `onboarding-strip-*.png`, `OnboardingStoryEvidenceTests` |
| Duration grid offers five chips | XCUITest read 5, 10, 15, 20, 30 minutes in all four looks; no 45 or 60 | Pass | `xcuitest-log.txt`, `onboarding-duration-*.png` |
| Grid lays out 3 + 2 | Rows 5/10/15 and 20/30, every chip 111 pt wide (92 pt tall at default, 144 pt at AX5), the second row aligned under the first two columns | Pass | `onboarding-duration-*.png`, `xcuitest-log.txt` |
| Today chips, sideways row | Five chips ending on 30 when scrolled to the end, each 44 pt tall | Pass | `today-chips-light-default.png`, `today-chips-dark-default.png` |
| Today chips, AX5 flow layout | 5 and 10 on one line, then 15, 20 and 30, nothing clipped, each 64 pt tall | Pass | `today-chips-*-ax5.png`, `TodayOnboardingVisualDirectionTests` |
| No 45 or 60 anywhere | None on any capture; the walk asserted no "45 minute session" or "60 minute session" chip | Pass | all captures |

## Judgment calls

- The grid's last row stays left-aligned under the first two columns rather than centered, so the five chips keep one column grid and one size; the empty third cell reads as the end of the list.
- At AX5 the grid is a lazy grid below a long subtitle, so its second row is built once scrolled to; the walk scrolls to it, as a person does.

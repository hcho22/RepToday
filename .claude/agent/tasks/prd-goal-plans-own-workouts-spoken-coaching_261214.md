# PRD: Goal plans, your own workouts and spoken coaching (2026-12-14)

- Status: **Approved (2026-12-14).** M1 is done and M2 to M6 are implemented; the real-iPhone checks (VT-6.3) and publishing the site remain; see each milestone for the rest.
- Story prefixes: `US-LC##` (locked-phone check), `US-VC##` (voice), `US-VL##` (voice on a locked phone), `US-OW##` (own workouts), `US-GP##` (goal plans), `US-PW##` (Premium wording).
- Decisions: [ADR-0029](../../../docs/adr/0029-goal-plans-read-progress-and-never-steer.md), [ADR-0030](../../../docs/adr/0030-spoken-coaching-built-in-voice-that-runs-locked.md), [ADR-0031](../../../docs/adr/0031-premium-holds-goal-plans-own-workouts-and-spoken-coaching.md), [ADR-0032](../../../docs/adr/0032-goal-plans-own-workouts-and-voice-ship-before-launch.md).
- Terms: `CONTEXT.md` -> "Goal Plan", "Spoken Coaching", "Custom Workout".

## Introduction

Premium holds the Coach and four Progress charts today.
This PRD adds three things to it before the first public App Store release: goal plans over weeks, building and replaying your own workouts without the Coach, and an audio-only voice that guides a session, including with the phone locked.

## Goals

1. A Premium user can pick a harder move, such as a first one-arm push-up, and see the way there and an estimated date.
2. A Premium user can build a workout without the Coach, save it and replay it in two taps from Today.
3. A Premium user can follow a whole session by ear with the phone locked in a pocket.
4. The daily session, every ladder, the progression map, tones and vibrations stay free and behave as they do now.
5. The public wording matches what the app does on release day.

## Success measures

The release is judged on the milestone gates below, not on usage.
No new usage event is added, so this PRD promises no adoption number.
Whether Premium sells better is read from the existing subscription events.

## Decisions carried (decided 2026-12-14)

| # | Decision | Milestone |
| --- | --- | --- |
| 1 | A goal plan sits beside the daily session and only reads progress. | M5 |
| 2 | Goal plans are Premium. | M5 |
| 3 | Own workouts count as showing up only and never advance a ladder. | M4 |
| 4 | Building own workouts is Premium. | M4 |
| 5 | Saved workouts replay from a "My workouts" row on Today. | M4 |
| 6 | The voice counts the clock, not the reps. | M2 |
| 7 | The voice is the iPhone's built-in speech. | M2 |
| 8 | The voice is off until turned on with a speaker button. | M2 |
| 9 | Spoken coaching is Premium. | M2 |
| 10 | The voice keeps going with the phone locked. | M1, M3 |
| 11 | All three ship before launch. | M1 to M6 |
| 12 | After Premium ends, saved workouts still play but cannot be built or changed. | M4 |
| 13 | Only Premium members see the Today row. | M4 |
| 14 | Only built workouts can be saved, not finished daily sessions. | M4 |
| 15 | A goal is reached the first session the move is the user's own rung. | M5 |
| 16 | One goal at a time. | M5 |
| 17 | The goal shows on Progress only. | M5 |

## Facts on current main (`75e8571`)

- No goal plan exists. The progression map and chain positions are built in `Services/Progress/ProgressAnalytics.swift` and drawn by `ProgressionMapCard` in `Views/Progress/ProgressTabView.swift`.
- The Progress tab shows an empty state until there is history.
- Which movements a user may get is owned by `Services/Engine/MovementAccess.swift`. In the Discipline Phase the push ladder stops at One-Leg Push-Up for a beginner, Burpee Push-Up for an intermediate and Archer Push-Up for an advanced user.
- Rep ranges and the clearing rule are owned by `Services/Engine/RepGrammar.swift`, and the climb by `Services/Engine/AdaptiveOverload.swift`.
- `Models/CustomWorkout.swift` holds saved workouts, with 1 to 6 sets, 1 to 100 reps, 5 to 300 seconds, 0 to 180 seconds of rest and at most 12 steps. A step with no catalog movement is text only.
- `Views/Coach/CustomWorkoutEditorView.swift` edits only a Coach draft, and saved workouts can be replayed only from the Coach chat.
- Custom Workouts already sync to the account. Goal plans have no stored record.
- The player plays tones and vibrations (`Utilities/SessionCuePlayer.swift`), keeps the screen awake and pauses when the app leaves the screen (`ActiveSessionViewModel.pauseForBackground`).
- The app declares no background audio mode.
- Premium state is read from `PremiumSessionAuthority`. Premium is offered only to people 18 or over with an account (ADR-0026).
- The public site says building a workout from scratch is not offered.

## Milestones

| Milestone | Goal | Size | Needs |
| --- | --- | --- | --- |
| M1 - Locked-phone check | Know whether a session can keep talking on a locked iPhone. | Small | Nothing |
| M2 - Voice with the app open | A Premium user follows a session by ear with the app on screen. | Medium | Nothing |
| M3 - Voice on a locked phone | The same session runs on with the phone locked. | Medium, most risk | M1's finding and M2's code |
| M4 - Own workouts | A Premium user builds, saves and replays workouts without the Coach. | Medium | Nothing |
| M5 - Goal plans | A Premium user sees the way to one harder move and an estimated date. | Large | Nothing |
| M6 - Say what Premium includes | The Premium screen and public site match the app. | Small | M2 to M5 merged |

Sizes are relative estimates, not measured.
M1, M2, M4 and M5 can start at once.
The release waits for all six.
Each milestone is its own pull request and is done only when its validation tests pass.

---

## M1 - Locked-phone check

**Goal:** a written answer, from a real iPhone, to whether spoken cues and session timing carry on through a locked screen within App Store rules.

### US-LC01: Prove or disprove background speech

**As** the builder of the voice, **I need** to know the locked case works before building on it.

Acceptance criteria:

- [x] A throwaway build speaks a scripted 30-minute cue timeline with the phone locked, with gaps of up to 60 seconds between cues.
- [x] The finding names the technique used to stay running and quotes the current App Store review guideline and Apple documentation it relies on.
- [x] Playing silence only to stay alive is not accepted as a technique unless Apple's documentation allows it.
- [x] The finding is kept in `artifacts/reports/US-LC01/` with the phone model and iOS version.
- [x] The throwaway code is not merged.

### Validation tests after M1

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-1.1 Locked run | Real iPhone, music playing, start the timeline, lock, pocket it. | Every cue is heard, each within 1 second of its time. | A cue is missing or late, or the app is suspended. |
| VT-1.2 Interruption | Take a phone call mid-run, then hang up. | The finding records exactly what stops and what resumes. | The behavior is unknown. |
| VT-1.3 Low Power Mode | Repeat VT-1.1 in Low Power Mode. | Same as VT-1.1. | Cues drift or stop. |

**Gate:** if VT-1.1 or VT-1.3 fails, stop and reopen the release decision before M3 starts.

---

## M2 - Voice with the app open

**Goal:** a Premium user can turn on a voice and follow a whole session without looking at the screen, with the app open.

### US-VC01: Turn the voice on and off

- [x] A Premium user sees a speaker button on the workout screen, at least 60 pt, with a spoken label and state.
- [x] The voice is off until turned on, and the choice is remembered on that phone.
- [x] Settings has a "Spoken coaching" switch. For a free user it is marked Premium and opens the Premium screen.
- [x] A free user sees no speaker button during a workout, and no Premium screen ever appears inside a running session.
- [x] When Premium ends, the voice stops and tones return.

### US-VC02: What the voice says

The words come from one pure function of the session step, so they are testable without audio.

| Moment | Spoken |
| --- | --- |
| A move is about to start | "Next: Wide Push-Up, 15 reps." A per-side move adds "per side", a hold says seconds. |
| Effort starts | "Go." |
| Midpoint of a work window or hold | "Halfway." |
| Last three seconds of an effort or a rest | "Three, two, one." |
| A rest starts | "Rest." followed by the next move. |
| The second side of a per-side hold | "Switch sides." |
| The session ends | "Session complete." |

- [x] The voice never counts reps and gives no form advice.
- [x] A typed move is spoken by the name the user gave it.
- [x] A new cue cuts off a stale one, so the voice never runs behind the clock.
- [x] The voice covers daily, Recovery and Custom Workout sessions.
- [x] Skip, Swap, Pause and "+ More time" never leave an old sentence speaking or an old countdown firing.

### US-VC03: Living with other sound

- [x] The voice lowers music and podcasts and restores them, never stopping them.
- [x] It replaces the tones for the moments it speaks, and vibrations stay as now.
- [x] With VoiceOver running the voice is silent and vibrations stay.
- [x] Speech is on-device, English, and works in airplane mode.

### Validation tests after M2

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-2.1 Script | Unit: build the spoken lines for a daily session with a rep move, a hold, a per-side hold and a typed move. | Lines and order match the table. | A missing, extra or wrong line. |
| VT-2.2 Gate | UI: free user, then Premium user, start a session. | No button for free; button for Premium, off. | A free user hears speech or sees a paywall mid-session. |
| VT-2.3 By ear | Real iPhone, music on, voice on, do a 10-minute session without looking. | Every move and rest is followed correctly; music returns to volume. | Any moment is unclear, clipped or late. |
| VT-2.4 Controls | Skip, Swap, Pause and "+ More time" during speech. | Speech matches the new state within 1 second. | A stale line or countdown plays. |
| VT-2.5 VoiceOver and offline | VoiceOver on; then airplane mode with VoiceOver off. | Silent under VoiceOver; speaks offline. | Two voices talk over each other, or silence offline. |
| VT-2.6 Voice off | Run the existing cue and player tests. | Tones and vibrations unchanged. | Any existing test needs a new expectation. |

---

## M3 - Voice on a locked phone

**Goal:** with the voice on, a whole session can be done with the phone locked and pocketed.

**Status:** implemented and unit-tested; the real-iPhone validation tests are recorded in `artifacts/reports/US-VL01/validation.md`.

### US-VL01: The session keeps running

- [x] With the voice on and audible, locking the phone or switching apps does not pause the session.
- [x] With the voice off, or silent because VoiceOver is running, the session pauses as it does now.
- [x] Coming back shows the step the voice is on.
- [x] A user's own Pause stays paused through locking and unlocking.
- [x] The finished session is saved once, with the same log it would have had on screen.
- [x] The background audio mode is used only while a session with the voice on is running.

### US-VL02: Pause without unlocking

- [x] With nothing else playing, headphone and lock-screen play/pause pauses and resumes the session.
- [x] While the user's music or podcast plays, the voice never stops it and the button stays with it; the user unlocks to pause the workout (decided 2026-12-14, see below).
- [x] No other lock-screen control is added.
- [x] A phone call or other audio interruption pauses the session, and it stays paused until the user resumes.

The first draft asked the button to pause the session in every case.
The locked-phone check found that iOS gives that button only to an app that does not mix its sound with other apps, and mixing is what keeps music playing (`artifacts/reports/US-LC01/validation.md`).
Asked which should win while music plays, the captain chose the music.

### Validation tests after M3

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-3.1 Pocket session | Real iPhone, 30 minutes, voice on, lock at the first move. | Completed by ear, every cue heard; one log with every station. | Silence, drift, a duplicate or missing log. |
| VT-3.2 Voice off | Lock mid-set with the voice off, wait 60 seconds, unlock. | Resumes from the same remainder. | The session advanced while locked. |
| VT-3.3 Headphones | Pause and resume from headphones while locked, once with nothing else playing and once with music playing. | Nothing playing: the countdown freezes and continues exactly. Music playing: the button pauses the music and the workout runs on. | No response, time is lost, or the button stops the workout while music plays. |
| VT-3.4 Call | Receive a call mid-set; the Debug build logs the call's own start and end. | Paused; no speech during the call. | It advances or speaks over the call. |
| VT-3.5 Kill | Force-quit while locked, reopen. | The session is offered to resume as today. | It is lost or logged as complete. |
| VT-3.6 Review | Submit a TestFlight build for external review with the background mode. | Accepted. | Rejected for the background mode: reopen the release decision. |

---

## M4 - Own workouts

**Goal:** a Premium user builds a workout without the Coach, saves it and replays it in two taps.

### US-OW01: Build a workout

- [x] The user names the workout and adds steps from the app's movement list, or types a move with reps or seconds.
- [x] A typed name is at most 60 characters and shows as text only.
- [x] The existing Custom Workout limits apply.
- [x] The list leaves out movements the user's injury areas exclude, and never holds two movements that never share a session (`Exercise.excludes`).
- [x] The list includes harder rungs the daily session would not yet give, because a replay never advances a ladder.
- [x] Steps can be reordered, changed and removed, using the existing editor.
- [x] Building and saving work with no connection and involve no AI.

### US-OW02: Keep and replay

- [x] A "My workouts" row under Start on Today opens the list, which holds built and accepted Coach-written workouts.
- [x] The row shows for Premium members and for anyone with a saved workout, including on a Rest Day.
- [x] A free user with no saved workout sees Today unchanged.
- [x] A saved workout plays in the hands-free player, two taps from Today.
- [x] A finished replay is recorded as an Outside Activity and gives its main group a day off, as now.
- [x] Saved workouts sync with the account and are erased by sign-out and account deletion, as now.

### US-OW03: When Premium ends

- [x] Saved workouts still play and can be deleted.
- [x] Building and editing open the Premium screen.
- [x] Renewing restores building and editing with nothing lost.

### Validation tests after M4

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-4.1 Build and replay | UI: Premium user builds three steps, one typed, saves, relaunches, plays to the end. | Listed after relaunch; plays; one Outside Activity. | A step is lost or a session log appears. |
| VT-4.2 No climb | Unit: replay a workout holding a ladder move at the top of its range. | Earned Reps, rungs, Foundations and Rotation unchanged. | Any of them moves. |
| VT-4.3 Injury and pairs | Flag an injury area, open the movement list; try to add an excluded pair. | Excluded movements absent; the pair refused. | Either is offered. |
| VT-4.4 Who sees what | Free user; Premium user; lapsed user with one saved workout. | No row; row with build; row with play and delete only. | A lapsed user loses a workout or can edit it. |
| VT-4.5 Sync and erase | Two devices on one account; then sign out. | Workout appears on both; gone after sign-out. | Missing, duplicated or left behind. |
| VT-4.6 Coach unchanged | Existing Coach tests and `npm test`. | Pass. | The Coach claims it wrote a user-built workout, or a test fails. |
| VT-4.7 Views | Screenshots of Today, the list and the builder at default and largest text size. | Nothing clipped or overlapping. | Any visual fault. |

---

## M5 - Goal plans

**Goal:** a Premium user picks one harder move and sees the rungs left, the next checkpoint and an estimated date, without the daily session changing.

### US-GP01: Pick a goal

- [x] On Progress, a Premium user picks one goal, including before any session is logged.
- [x] The top moves of the four Foundations are offered first, and any harder rung on a ladder can be chosen.
- [x] A move the user already has cannot be chosen.
- [x] The goal can be changed or removed at any time.
- [x] The goal is stored with the user's profile and syncs with the account.

### US-GP02: See the way there

- [x] The plan lists the rungs from the user's own rung to the goal, with the next checkpoint marked.
- [x] A goal that needs the Strength Phase shows earning it as a step, with what is still missing.
- [x] The plan is read from the same logic as the progression map and the phase progress, so they cannot disagree.
- [x] Nothing on the plan starts, locks or changes a session.

### US-GP03: The estimated date

The date is a pure function of the logs, the profile and an injected clock.

- [x] Sessions still needed come from the rep range and the climb rules for each rung left, starting at the user's Earned Reps.
- [x] The pace is how often that ladder was trained in the last 28 days.
- [x] With fewer than two such sessions, the pace comes from the weekly goal.
- [x] A goal behind the Strength Phase is never dated earlier than the phase can be earned.
- [x] The date is labeled as an estimate, and a missed week only moves it.
- [x] No screen says a plan failed or fell behind.

### US-GP04: Reached, paused and lapsed

- [x] The goal is reached the first session the user completes the move as their own rung.
- [x] A Practice Movement, a skipped move and a Custom Workout never reach it.
- [x] A reached goal says so once and offers the next one.
- [x] A goal on a ladder an injury area excludes is shown as paused, with the reason.
- [x] When Premium ends the plan is hidden, and it returns on renewal.

### Validation tests after M5

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-5.1 Engine untouched | Unit: assemble sessions for the same history with and without a goal, at every length. | Identical. | Any difference. |
| VT-5.2 Reached | Unit: logs with the move as Practice, skipped, in a replay, then as own rung. | Reached only at the last. | Reached earlier or never. |
| VT-5.3 Date | Unit: fixed history with known pace; then add a missed week; then a Discipline user with a locked goal. | Typed expected dates; later after the miss; not before the phase can be earned. | A wrong date or a failed state. |
| VT-5.4 Levels | Unit: beginner, intermediate and advanced with a one-arm push-up goal. | Each shows the right rungs and the Strength Phase step. | A rung the user can never get is shown as open. |
| VT-5.5 Surface | UI: free, Premium and lapsed user on Progress, with and without history. | Upsell; plan; hidden. Today unchanged in all three. | The plan shows without Premium or appears on Today. |
| VT-5.6 Sync | Set a goal on one device, open the other. | Same goal. | Missing or different. |
| VT-5.7 Views | Screenshots of the picker and plan at default and largest text size, and VoiceOver order. | Readable, nothing clipped, spoken in order. | Any visual or spoken fault. |

---

## M6 - Say what Premium includes

**Goal:** what the app and site claim on release day is what the app does.

### US-PW01: Premium screen, site and docs

- [x] The Premium screen lists goal plans, own workouts and spoken coaching.
- [x] Both landing pages and support text describe the three, and no longer say building from scratch is not offered.
- [x] The free promise is restated unchanged: every daily session is free.
- [x] `FEATURE_MAP.md`, `AGENTS.md`, `docs/test-coverage.md` and, if what the app sends changed, `docs/privacy-manifest.md` with `PrivacyInfo.xcprivacy` are updated.
- [x] "Decided, not built" is removed from the glossary entries.
- [ ] Publishing the site is approved separately.

**Status:** implemented. M6 sent nothing new, so `docs/privacy-manifest.md` and `PrivacyInfo.xcprivacy` stand; the Privacy Policy page now names the goal and built Custom Workouts, which M4 and M5 began storing. Where "free" meant every workout, the app and the site now say every daily session, since building your own workouts is Premium. The site is not published, and VT-6.3 needs a real iPhone.

### Validation tests after M6

| Test | Setup and steps | Expected | Fails if |
| --- | --- | --- | --- |
| VT-6.1 Claims | Check each claim on the Premium screen and site against a release build. | Every claim is true. | A claim with no feature behind it. |
| VT-6.2 Free path | Fresh free user on a release build: onboard, do a session, open Progress. | As today, apart from the Premium list and the Settings row. | A free feature is gated or changed. |
| VT-6.3 Release run | Sandbox purchase on a real iPhone; build and replay a workout; set a goal; locked session by ear; let Premium lapse. | All work, then lapse behaves as written. | Any step fails. |
| VT-6.4 Gate | Unit suite, XCUITest suite and `npm test` on the release commit. | All pass. | Any failure. |
| VT-6.5 Page | Local preview of both landing pages at phone and desktop widths, and link check. | No layout fault or broken link. | Any fault. |

---

## Non-goals

Moving demos, an Apple Watch app, Live Activities, recorded voice clips, other languages, spoken form coaching, rep counting by voice, several goals at once, goals that change a session, saving a finished daily session as a workout, sharing workouts, new usage events and any price change.

## Stays as it is

The engine's session building, the Rotation, the climb, the Foundations and how the Strength Phase is earned.
Free daily sessions, ladders, the progression map, tones and vibrations.
The Coach, the injury and age rules.

## Technical notes

- Keep the goal's math, the spoken script and the gating as pure functions with injected clock and state.
- Speech goes behind a protocol like `SessionCuePlayer`, so tests use a recording stand-in.
- A user-built workout must be accepted on save (`CustomWorkoutService.save` refuses one that is not) and carries no Coach message.
- A new stored field or record needs a default that older builds and older data decode.
- New tests follow the project's test rules, and each story records its coverage in a file of its own in `docs/test-coverage/`.

## Risks

| Risk | Effect | Answer |
| --- | --- | --- |
| Speech cannot stay alive on a locked phone, or review rejects it. | The release waits. | M1 runs first; VT-3.6 checks review. A failure reopens the release decision. |
| A session left running in a pocket is logged as done. | A generous record, as already happens with the screen on. | Accepted; it can be paused from headphones. |
| The built-in voice sounds synthetic. | Premium feels cheap. | Judge it in VT-2.3 before release. |
| The date estimate is wrong. | Lost trust. | Always labeled an estimate, and it moves with real pace. |
| A large goal plan milestone delays launch. | The release waits. | It needs nothing else, so it can start first. |

## Choices this PRD adds beyond the interview

These fill gaps the interview did not cover, and were approved with this PRD.

1. The voice choice is remembered per phone and not synced.
2. With VoiceOver running, locking pauses the session, because the voice would be silent.
3. The builder offers every movement the app serves, apart from injury-excluded ones, whatever the user's level.
4. The estimated date uses the last 28 days of that ladder, or the weekly goal when there are fewer than two sessions.
5. The goal is stored with the profile.
6. A cue may be at most 1 second late in the locked-phone tests.

## Open questions

None.

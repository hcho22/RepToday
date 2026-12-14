# ADR-0032: Goal plans, own workouts and spoken coaching ship before launch, in six pieces

- Status: Proposed (2026-12-14); not built.

The three Premium additions could have followed the first public App Store release as updates.
We decided the release waits for all of them, including the voice on a locked phone, so that Premium is complete on the first day.
The cost is a later release that also depends on background audio working.

The build is separate pieces, not one change, because the three features do not need each other's code and each can be checked alone.

## Pieces

Sizes are relative estimates, not measured.
"Needs" says whether a piece needs only another's code or result, or needs it merged first.

### 1. Check that a session can keep talking on a locked iPhone (small)

- Outcome: a written finding, from a real iPhone, on whether spoken cues and session timing carry on through a locked screen within App Store background-audio rules.
- Checks: a session-length run with the phone locked and music playing, with every cue heard on time; the rules relied on are cited.
- Needs: nothing.
- If it fails, the release decision is reopened before anything else changes.

### 2. Spoken coaching while the app is open (medium)

- Outcome: a Premium user turns the voice on with a speaker button on the workout screen, and it stays on for later sessions.
- The voice says each move with its reps or seconds, go, halfway, the last three seconds, rest and switch sides, in English, with the iPhone's built-in speech.
- It plays in daily, Recovery and Custom Workout sessions, replaces the tones it covers, lowers other audio, stays quiet under VoiceOver and keeps the vibrations.
- Checks: off until turned on; no button for a free user; it stops when Premium ends; the words match each step, including a typed move; heard over music on a real iPhone.
- Needs: nothing.

### 3. The voice keeps going with the phone locked (medium, the most risk)

- Outcome: with the voice on, a session runs on with the phone locked or another app in front, and headphone or lock-screen buttons pause and resume it.
- Checks: a whole session locked on a real iPhone; a phone call pauses it; with the voice off it pauses on lock as before; a finished session is logged once.
- Needs: piece 1's finding, and piece 2's code.

### 4. Build, save and replay your own workouts (medium)

- Outcome: a Premium user builds a workout from the app's moves or typed ones, saves it, and replays it from a "My workouts" row on Today, beside accepted Coach-written ones.
- It keeps the Custom Workout limits, leaves out moves the user's injury areas exclude, syncs with the account and needs no connection to build or play.
- Checks: a replay counts as showing up and moves no ladder; a lapsed user can play and delete but not build or change; a free user with no saved workout sees Today unchanged.
- Needs: nothing.

### 5. Goal plans on Progress (large)

- Outcome: a Premium user picks one harder move as a goal and sees the rungs left, the next checkpoint, an estimated date and, where it applies, earning the Strength Phase as a step.
- The top moves of the four Foundations are offered first; any harder rung can be chosen.
- A missed week moves the date and nothing fails; a goal on a ladder an injury area excludes is shown as paused with the reason; a reached goal offers the next one.
- Checks: the engine builds the same session with and without a goal; reached only the first session the move is completed as the user's own rung, never as a Practice Movement or in a Custom Workout; hidden when Premium ends and back on renewal; synced with the account, with the privacy page updated if what is sent changes.
- Needs: nothing.

### 6. Say what Premium now includes (small)

- Outcome: the Premium screen, the public site and the feature map list the three additions, and the site no longer says building a workout from scratch is not offered.
- Checks: every claim matches the built app; publishing the site is approved separately.
- Needs: pieces 2, 3, 4 and 5 merged.

## Done

Every piece meets its checks, and the existing tests pass.

## Stays as it is

The engine's session building, the Rotation, the climb, the Foundations and how the Strength Phase is earned.
Free daily sessions, ladders, the progression map, tones and vibrations.
The Coach, the injury and age rules, and the set of usage events the app sends.

## Out of scope

Moving demos, an Apple Watch app, Live Activities, recorded voice clips, other languages, spoken form coaching, several goals at once, goals that steer a session, saving a finished daily session as a workout, sharing workouts, and the price.

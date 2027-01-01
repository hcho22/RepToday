# ADR-0039: One silent looping clip in place of the two Trainer poses

- Status: Accepted (2026-12-31); the player came first and the 140 clips after it.
- Date: 2026-12-31
- Deciders: captain
- Amends: [ADR-0008](0008-static-trainer-pose-art-replaces-lottie-demo.md) - its decision 4 left motion to a design of its own, and this is that design. Its two poses stay as what the card shows when no clip plays.
- Relates to: `CONTEXT.md` -> "Trainer"; [ADR-0002](0002-per-interval-pacer-clock.md) (the session's own timers, unchanged).

## Context

The exercise card shows a start and an end pose, and the user works out the way between them.
A finished clip exists for each of the 70 movements that have art of their own, for both Trainers: 1280 x 720, four to five seconds, 30 frames a second, no sound, drawn on a flat near-black background.
The card is not near-black: it is lit in the day's color, with a glow on the floor.

## Decision

**Where a clip exists, the exercise card and the rest screen's next-up card play it, silent and looping, in place of the two poses.**

1. **The clip is shown whole, at the speed it was made**, over today's stage and floor glow.
   The importer makes its background see-through (HEVC with alpha), so the stage shows through and is not redrawn in the video.
   The ink is as dark as the background, so a dark patch inside the Trainer is cut out only when the drawing's warm white outline runs all around it and its color is the background's.
   Where the two cannot be told apart it stays: a dark spot is not seen on the dark stage, and a hole in an eye or a shoe is.
   The first frame stands in until the clip has a picture, and is hidden then, because it would show behind a see-through clip.
2. **In a hold the Trainer stays in the pose.**
   The clip plays into the pose, then loops between two frames the importer found inside the still part.
   Where that part is shorter than a second it stops on one frame: both Standing Forward Fold clips.
   The rest screen shows the whole clip, so the way into the pose is seen again before the next set.
3. **The clip stops while the user has the session paused**, on the frame it shows, and goes on from there.
4. **The two poses show instead** when there is no clip for the movement and Trainer, when a clip cannot be read or shown, when Reduce Motion is on, when Auto-Play Video Previews is off, and before iOS 17.4.
   The two settings are followed while the card is on screen.
5. **The clip never touches the phone's audio.**
   `AVAssetReader` reads the file once and an `AVSampleBufferDisplayLayer` with a clock of its own shows the frames; each loop sends the same frames again with later times, so there is no seek and no gap.
   One clip is open at a time.
   In the background it stops, and on return it starts from the first frame.
6. **The files decide, not the code.**
   `Resources/ExerciseClips` holds `<exercise id>-<male|female>.mp4` with its first frame as a `.heic`, and `clips.json`, which names the two movements that show another one's clip and the frames each hold keeps to.
   `tools/import-exercise-clips.swift` is the way in: it refuses a clip outside the accepted format.
   `tools/check-exercise-clips.py` lists what is missing on every build and fails it on a clip over 800 KB.

Timers, tones, the voice, card sizes, the engine and saved workouts do not change.

## Considered options

- **`AVPlayer` with a looper** - rejected: a player takes part in the app's audio session even for a silent file, and the session's audio belongs to the user's music, the cues and the voice.
- **Keep the flat background and blend it away on the card** - rejected: a lighten blend also changes the Trainer's dark hair and outlines.
- **Loop a hold's whole clip** - rejected: the Trainer would leave the pose in the middle of the hold.
- **The clip before iOS 17.4 too** - rejected: until then the layer cannot say when it has a picture, so the first frame could not be hidden in time and would show behind the moving Trainer.

## Consequences

- Every movement the app offers has a clip for both Trainers, and a movement added later shows the two poses until it has one.
- 140 clips and their first frames add 42 MB to the app: the Release build is 86.6 MB with them and 44.6 MB without.
- A clip replaced later goes through the importer again, because its hold frames move with it.
- VoiceOver reads one element, "<name>, trainer showing the movement".

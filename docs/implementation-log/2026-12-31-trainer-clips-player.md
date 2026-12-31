# The exercise card can play a clip (2026-12-31)

The exercise card and the rest screen's next-up card can now play one silent looping clip of the Trainer in place of the two poses ([ADR-0039](../adr/0039-one-silent-clip-in-place-of-the-two-poses.md)).
No clip is in the app yet, so every card still shows the poses and nobody sees a change.

- **The player.** `ExerciseClipView` reads a file once and sends its frames to a display layer with a clock of its own (`ExerciseClip`, `ClipFeed`), so it uses no `AVPlayer` and no audio session.
  The session's Pause stops that clock, leaving the app stops the clip, and a clip that fails gives the card back to the poses.
- **The lookup.** `ExerciseClipLibrary` answers from the files in `Resources/ExerciseClips` and its `clips.json`, so adding a clip needs no Swift change.
- **The tools.** `tools/import-exercise-clips.swift` refuses a clip outside the accepted format, makes the background see-through and finds the frames a hold keeps to.
  All 140 finished clips pass it: 52 of the 54 hold clips loop inside the pose, and both Standing Forward Fold clips stop on one frame.
  `tools/check-exercise-clips.py` runs on every build.
- **iOS 17.0 to 17.3 keep the poses.** Their display layer cannot say when it has a picture, so the first frame could not be hidden in time under a see-through clip.
- **Evidence.** `ExerciseClipTests`, `tools/test-import-exercise-clips.py`, `tools/test-check-exercise-clips.py`.

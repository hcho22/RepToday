# Every exercise shows a clip (2026-12-31)

Each of the 72 exercises the app offers now plays a silent looping clip on the exercise card and the rest screen, for both Trainers ([ADR-0039](../adr/0039-one-silent-clip-in-place-of-the-two-poses.md)).
The two poses still show with Reduce Motion on, with Auto-Play Video Previews off and before iOS 17.4.

- **The clips.** 140 files for 70 movements; Pull Day Bird Dog and the Cossack stretch show their twins' clips.
  52 of the 54 hold clips loop inside the pose, and both Standing Forward Fold clips stop on one frame.
- **The importer no longer cuts into the drawing.**
  It took any dark patch with a mostly bright edge for a gap, so it also cut out a pupil, the lines of shoes and tips of hair, and these holes flickered from frame to frame.
  A gap now needs the warm white outline all around it and the background's own color.
  The three test fixtures were imported again for the same reason.
- **Evidence.** `testEveryExerciseTheAppOffersHasAClipForBothTrainers`, `test_a_gap_between_the_legs_is_cut_out_and_the_ink_of_the_shoe_stays`.

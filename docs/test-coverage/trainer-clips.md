# Trainer clips (`ExerciseClipTests`, `tools/test-import-exercise-clips.py`, `tools/test-check-exercise-clips.py`)

`ExerciseClipTests` runs over three finished clips that the importer made, kept in `RepTodayTests/Fixtures/ExerciseClips` and never in the app.
It covers which clip a card plays (its own Trainer's, a twin movement's, none without its first picture), each reason the two poses show instead, and the VoiceOver label of the card in both cases.
Over the clips' own frames it covers times that only rise from loop to loop, a hold that stays in the pose, a hold that stops on one frame, and a hold refused because its loop does not open on a keyframe.
On the real player it covers one clip open at a time, a pause that stops on the frame and goes on from it, a clip that arrives during a pause, and leaving and coming back.

The importer's test needs a Mac: it imports one finished clip and refuses it with a wrong tag, too many bytes, half its bytes, another first picture, or the name of a movement that shows no clip of its own.
The build check's test runs over the app's real catalog.

No test covers how the clips look, the two iOS settings changed while a card is on screen, or memory over a session; those were checked by hand in the Simulator.

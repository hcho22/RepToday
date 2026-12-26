# A hosted screen is read once it is still (`ScreenStillnessTests`)

`HostedSurface.host` and `pumpUntilStill` hand a screen back as soon as nothing on it changes, and these cases are the ways a screen can look finished before it is, or unfinished when it is done.
A screen at rest is still; content that loads after the first draw without a spinner is waited for; and a spinner, which turns without its screen being redrawn, is never still.
The workout timer, which never rests, does not hold its screen up, while a spinner beside it does; nor does a glass button, which iOS 26 draws with animations that never end.
A screen caught in a transition is captured only once it has arrived, the same picture a second later gives, and an element is read at its final size, as when the completion screen's numbers count up.
A load that finishes in many short steps gets the time to do so while a test polls for its result.
Each case fails when the part it depends on is broken: never still, still at once, animations ignored, countdowns not left out, endless animations counted, a spinner taken for a countdown, positions read as set rather than as shown, elements read while they change, or no time left for a load.

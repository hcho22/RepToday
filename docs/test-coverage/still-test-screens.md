# A hosted screen is read once it is still (`ScreenStillnessTests`)

`HostedSurface.host` and `pumpUntilStill` hand a screen back as soon as nothing on it changes, and these cases are the ways a screen can look finished before it is, or unfinished when it is done.
A screen at rest is still; content that loads after the first draw without a spinner is waited for; a spinner, which turns without its screen being redrawn, is never still; the workout timer, which never rests, does not hold its screen up, while a spinner beside it does; and a screen caught in a transition is captured only once it has arrived, the same picture a second later gives.
Each case fails when the part of the look it depends on is broken: never still, still at once, animations ignored, or live elements not left out.

# Test screens are read as soon as they are still (2026-12-24)

Every hosted test screen used to wait a fixed 2.0 to 2.5 seconds before it was read, and many tests waited again after a step of their own.
Those waits were about half of the unit suite's half hour: a probe over 14 suites found the last change on a screen came after 0.01 s in the median and 1.0 s at worst.

`HostedSurface.host` now hands a screen back once nothing on it has changed for 0.3 s (`ScreenStillness`), and keeps the old 2.5 s as a ceiling.
A look compares every layer's place, contents and running animations, so a spinner is never still.
Two things that never rest do not hold their screen up: a running countdown, which the app marks `.updatesFrequently`, and the endless animations iOS 26 holds a glass button together with.
Everything is read as it is shown on screen, because from iOS 27 a moving view keeps its old position until it arrives.
Accessibility reads wait for the screen to be still instead of always waiting 0.5 s, and `DifferentWorkoutTests` stops at the first return to the default session instead of building all 81.

A test that polls for a slow load now leaves the load at least half of the time, where one accessibility read after another used to take nearly all of it.
An `async` test awaits `host`, because pumping the run loop inside one lets no `.task` run and its screen would show a spinner for the whole wait.

Time spent in the tests of the 56 suites that show a screen, and of the whole unit suite:

| Where | Before | After | Faster |
| --- | --- | --- | --- |
| Screen suites, iOS 18 on GitHub, two runs | 1,736 s | 801 s and 733 s | 2.3x |
| Screen suites, iOS 26 on GitHub, three runs | 1,855 s | 876 to 894 s | 2.1x |
| Every unit test, iOS 18 on GitHub, two runs | 1,898 s | 907 s and 1,013 s | 2.0x |
| Every unit test, iOS 26 on GitHub | 2,009 s | 1,094 s | 1.8x |
| Screen suites, iOS 27 on a Mac | 1,768 s | 685 s | 2.6x |

The iOS 26 figures are from before the endless animations of a glass button were left out, which alone took five of these suites from 178 to 71 seconds.

On iOS 26 the pictures these suites take were compared with the ones the fixed wait gives: 369 pairs, 189 the same.
The others differ in a running timer that is read a few seconds sooner, in how the art's edges are smoothed, or because the fixed wait had photographed an unfinished screen: a spinner where the Premium plans belong, a completion summary at 0 minutes and 0 sets, a Rest Day without its consistency card.
With the screens broken on purpose (no backing under the status bar, a save bar over the content), the same six tests failed as before the change, and one more.
A run that logged every wait on iOS 27 found the countdown rule needed in 121 waits, and an element that would have been read too early in 61.
Each part of the wait was also broken in turn, and a case of `ScreenStillnessTests` failed each time.

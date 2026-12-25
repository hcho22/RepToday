# The XCUITests are compiled once per pull request (2026-12-24)

`RepTodayUITests` is compiled in CI but never run there, and both iOS jobs used to compile it.
Only the `ios` job (Xcode 26.3) does now; `ios-26` runs the unit suite and stops.

The second compile took 1.4 Mac minutes a run, 119 minutes over the 85 runs from December 3 to 22, 2026, and never failed.
What is given up: an XCUITest that compiles under Xcode 26.3 and not under Xcode 26.5 is found the next time the suite is run on a Mac, not in the pull request.
The unit suite still compiles and runs under both.

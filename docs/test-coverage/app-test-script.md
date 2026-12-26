# The script that runs the app's tests on a Mac (`tools/test-ios-test.sh`)

Runs the real `tools/ios-test.sh` over the project's real test sources with stand-ins for `xcrun` and `xcodebuild`, so it needs no Xcode; `.github/workflows/app-test-script.yml` runs it on Linux when the script or a test file changes.
It covers that the simulator made for a run is shut down and deleted after a pass, a failing test, a failing build and a stop request, that the next run removes one a killed run left, and that no other simulator is touched.
It also covers what each mode runs: `quick` leaves out every suite that puts a screen in a window, a new one included, except those it is given; `only` finds the bundle a suite is in; a name no suite has and a run of no tests both fail.

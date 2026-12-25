# CI builds the app before it starts a simulator (2026-12-25)

Each iOS job started its simulator first and then built the app beside it.
A simulator's first start on a fresh GitHub Mac keeps all three cores busy for minutes, so the build waited for its turn: in one iOS 26 job 11 min 52 s passed between the start of the job and the first test.
- **Where.** `.github/workflows/ci.yml`, both iOS jobs: fetch the Swift packages while the simulators are listed, build the app and its tests, start the simulator, then run the tests (`build-for-testing`, `simctl bootstatus`, `test-without-building`).
- **What was measured.** On GitHub's iOS 26 Mac with no simulator started, listing the simulators took 58 s, fetching the packages 33 s and the build 2 min 18 s; the simulator's first start then took 2 min 7 s.
  Packing the asset catalog took 47 s of that build, against 242 s beside a starting simulator.
- **What it saves.** In the first run in this order the first iOS 18 test started 7 min 27 s after the job did, against 8 min 43 s before.
  On iOS 26 it started after 11 min 10 s, between two runs in the old order (10 min 13 s and 11 min 52 s), so nothing is clearly saved there: that simulator's first start alone took 5 min 33 s.
- **What also went.** `clean`, since a fresh Mac has no earlier build.
- **What must stay in this order.** The XCUITest compile comes after the tests have run, because it builds the same app folder again.
- **What stays the same.** The same tests run on the same two iOS versions, on a simulator started for that job alone.

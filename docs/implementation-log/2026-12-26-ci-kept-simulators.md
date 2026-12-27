# CI starts its simulators from kept files (2026-12-26)

A simulator's first start on a fresh GitHub Mac moves its data into place and indexes it, which keeps all three cores busy for minutes.
Every iOS job paid for that first start, and paid twice: the build beside it crawled (the asset catalog took 242 seconds instead of 47), and so did the first tests.

- **What is kept.** `.github/workflows/kept-simulators.yml` starts a new simulator, leaves it alone for ten minutes, shuts it down and puts its data folder (about 1.1 GB packed) in GitHub's cache, one for iOS 18 and one for iOS 26.
  It runs on `main` every day, but works only when GitHub's image brings a new iOS runtime: the cache key is the runtime's build number and the device.
- **What the iOS jobs do.** They build first, then unpack those files into a new simulator and start it, in 14 seconds on iOS 18 and 36 on iOS 26.
  With no files, or files that do not start within three minutes, they start a new simulator as before.
- **The push service is stopped.** On GitHub's Macs a simulator's push notification service (`apsd`) cannot reach Apple, tries again without a pause and logs every try, and two logging services copy each line.
  Together they took about a third of the Mac's processor for as long as the iOS 18 tests ran, more than the tests themselves, and about a sixth on iOS 26.
  No test uses it, so `tools/ci-simulator.sh` stops it as soon as a simulator has started.
- **Two halves on iOS 18.** The suite mostly waits for screens to come to rest, so two simulators at once finish sooner.
  Seven suites make up half of its time and run on the second simulator; every other suite, a new one included, runs on the first.
- **One simulator on iOS 26.** Two need more than the Mac's 7 GB of memory: the suite took 1,730 seconds instead of 955, and three tests failed.

What the whole suite took on one GitHub Mac, with the build done and the simulators started from kept files:

| | Push service running | Push service stopped |
|---|---|---|
| iOS 18, one simulator | 1,023 s | not measured |
| iOS 18, two halves | 1,090 s | 642 s |
| iOS 26, one simulator | 1,015 s | 955 s |
| iOS 26, two halves | 1,495 s, one test failed | 1,730 s, three tests failed |

The eight StoreKit tests, which only iOS 18 runs, took 430 seconds of the 1,090 and 64 of the 642.

Tried and left out:

- Building before the start of a new simulator, and nothing else: the first test started sooner, but the simulator's first start then slowed the tests, and the job was not shorter.
- Xcode's own parallel testing: it makes and starts its copies of a simulator during the run, so their push service cannot be stopped first; the first StoreKit test took 294 seconds there and the next never ended.
- Two first starts at once, without kept files: slower than one simulator.
- `simctl boot --disabledJob=com.apple.apsd`: the push service ran anyway.

# iOS 26 tests run after the merge, not on every push (2026-12-27)

What a pull request waits for is no longer mostly the tests but a free Mac.
In 85 recorded runs from the four weeks before, an iOS job waited 5 to 6 minutes for a Mac in the middle, more than half an hour in a quarter of them, and GitHub dropped 27 of the 170 jobs without giving them one.
A pull request needed two Macs and was done only when the slower of them was.

- **On a pull request** the iOS 18 job runs, alone.
  It has every unit test, the StoreKit tests that only iOS 18 runs, the compile of the XCUITests and the checks of the built app.
- **Once an app change is on `main`**, `.github/workflows/ios-26.yml` runs the unit suite on iOS 26, as the pull request did before.
  A newer merge replaces a run still going, and `ask-again-for-macs.yml` asks again when GitHub drops it.
- **By hand**, the same workflow can be started on a branch, for a change that depends on iOS 26.

What is given up: a test that fails only on iOS 26 turns `main` red after the merge and no longer stops the pull request.
In the 98 runs where both iOS versions gave a result, they disagreed once, over the XCUITest compile that only the iOS 18 job does.
A test race that failed only on iOS 26 did reach `main` before that job existed (#191); now a run on `main` shows it.

The same recorded waits, with the job times measured on the pull request that started simulators from kept files, give this from push to result:

| Macs a pull request needs | Middle | Mean | Longest tenth |
|---|---|---|---|
| Two, before kept files | 61 min | 92 min | from 219 min |
| Two | 50 min | 85 min | from 213 min |
| One, iOS 18 | 31 min | 65 min | from 167 min |
| One, iOS 26 with the XCUITest compile | 35 min | 64 min | from 156 min |
| Five: one builds, four test half a suite each | 58 min | 130 min | from 378 min |

The last row was built and left out: with free Macs it needs about 16 minutes, but it waits for a Mac twice and for five of them.

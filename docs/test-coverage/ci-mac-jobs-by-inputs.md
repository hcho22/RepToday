# Which Mac jobs a change needs

`tools/test-ci-inputs.py` - not XCTest.

Python `unittest`, run by CI's `scope` job.
The file lists of merged changes, each committed to a scratch repository, decide the jobs: an app fix needs only the iOS jobs, a Worker dependency update or a release script only the Coach job, a Convex fix, a Waitlist change or a site change no Mac, and the word list the app and the Worker share, or the workflow itself, every Mac job; a file moved out of `ios/` still needs the iOS jobs.
`keep ios` deletes every tracked file the iOS jobs are not listed as reading, which is what makes a test that reads an unlisted file fail in CI.
The iOS 26 workflow, which runs once a change is on `main`, starts for a change to every file listed as read by the iOS jobs: a file added to the list and not to the workflow fails the test.

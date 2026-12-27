# Asking again for the Mac jobs GitHub drops

`.github/scripts/test-ask-again-for-macs.py` - not XCTest.

Python `unittest`, run by the `Ask again for Macs` workflow on a pull request that edits the script, its tests or the workflow.
It feeds the script GitHub's own answers for three runs: one with only a dropped job is asked for again; one with a failed test beside the dropped job, and one stopped at its time limit, are not.
A pull request's older version, a closed pull request and an older run on `main` take no Mac, and the script gives up after the sixth try.
The same workflow then reads the repository's real runs with `--dry-run`, which asks for nothing.

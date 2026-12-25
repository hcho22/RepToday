# Each story keeps its log and coverage in files of its own (2026-12-24)

Every story appended a section to the end of `docs/implementation-log.md`, and most also a row to the end of `docs/test-coverage.md`, so any two pull requests open at once conflicted.
Resolving the conflict moves the branch, and that runs both iOS test jobs again although the branch's own code did not change.
Of the 25 pull request runs a later run replaced from 2026-12-03 to 2026-12-22, 17 replaced a run whose branch conflicted with `main` in these two files and nothing else.
In 15 of the 17 both iOS jobs had already passed; their second runs used 1,345 of the 7,330 Mac minutes in that time.
- **Where.** New sections go to `docs/implementation-log/` and new areas to `docs/test-coverage/`, one file per story; the two old files stay as they are, so every link to them still resolves, and each says at its top and end where new text goes.
- **The rule that goes with it.** An open pull request is brought up to date with `main` only when GitHub reports a conflict or it needs something newer (`AGENTS.md`, "Open pull requests").
- **What it gives up.** A pull request that no longer conflicts merges without its tests having run on the newest `main`, and the iOS jobs do not run on `main`, so a break between two changes shows on the next app pull request.
  That was already so for the merges that did not conflict.

# CI starts a Mac job only for a change it reads (2026-12-24)

GitHub gives the account five Macs at a time, and every pull request held three of them for about 90 minutes whatever it changed.
Of the 286 Mac jobs that ran from 2026-12-03 to 2026-12-22, 139 (1,404 of 7,330 Mac minutes) belonged to changes that touched no file the job reads: documents, the Convex backend, the Worker, the landing pages.
- **Where.** `tools/ci-inputs.py` lists the files the iOS jobs and the Coach job read; `.github/workflows/ci.yml`'s `scope` job compares the change with it, and a Mac job the change does not need is skipped, which GitHub counts as passed.
- **What keeps the list true.** Each Mac job runs `tools/ci-inputs.py keep` before its tests, which deletes every tracked file outside its list, so a test that starts reading an unlisted file fails in the pull request that adds it.
  A change to the workflow, the list or `.gitignore` runs every job.
- **What moved.** The committed-secret check now runs in `scope` on every pull request, since a skipped iOS job would not run it, and `ios` still checks the project it generates.
  The telemetry-secret, archive, rotation and metadata-validator tests read only `tools/`, so they moved from `ios` to `coach`.
- **What it gives up.** A toolchain change on GitHub's Mac images is no longer noticed by a pull request that touches only documents or the backend; the next app change meets it.
- **Evidence.** `tools/test-ci-inputs.py`, over the file lists of merged changes.

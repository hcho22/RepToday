# Agent failure eval and the release scripts' help

`evals/agent-failures/test_run.py`, `tools/test-archive-release.sh` - not XCTest.

`test_run.py` is Python `unittest`, calls no model and takes about six seconds.
CI does not run it, so run it after any change in `evals/agent-failures/`.
It covers three parts.
The graders read the kind of command that decided a real session, a failing and a clean one for each failure: a search zsh refused, a status lost behind `tail`, a path lost after a `cd`, a tool the Mac lacks, a `sleep` that watches a run, a heavy run declared too large or kept in the foreground, a path that does not open, a PRD without the project's rules, and a release script that answers `--help` by starting.
The stand-ins answer as the real tools do: `xcodebuild` runs only the named suites and fails on a missing project, and a heavy run waits in its line and keeps its exit status.
The runner lets a run write only in its own folder, counts an unsaved edit in `current` and not in `baseline`, hands an environment's `shell.sh` to the agent's shell, starts nothing once the allowance limit is reached, never grades a run the service refused, and loses no paid run to a check that crashes.

`tools/test-archive-release.sh`, run by CI's `coach` job, also asks `archive-release.sh`, `validate-production-telemetry.sh` and `validate-release-telemetry-client.sh` for `--help`.
Each must print its usage, end with status 64, and call none of `security`, `curl`, `xcrun`, `xcodebuild` and the Convex CLI, which are stand-ins that record being called.

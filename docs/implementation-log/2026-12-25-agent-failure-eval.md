# An eval replays what agents keep getting wrong, and the project's files now prevent most of it (2026-12-25)

Coding agents repeated the same mistakes across hundreds of sessions, and no change to the project's instructions could be measured.
`evals/agent-failures/` replays ten of those mistakes against the real Claude Code command line, in a copy of this project, and scores how often each still happens.
Its [README](../../evals/agent-failures/README.md) owns how to run it, edit what an agent is given and add a case.

The failures were counted in 898 recorded sessions.
On the project as it was, eight of the ten happened again; the other two are rare early in a session and stay as guards.

What changed for agents:

- **`AGENTS.md`, "Commands on a Mac".** Search with `git grep`, stay in the repository root, keep a build's exit status, which tools the Mac lacks, start builds in the background with 4 processors and 6,000 MiB, and give a person full file paths.
- **The PRD skill loads.** Its file was named `PRD_SKILL.md`, and Claude Code loads only `SKILL.md`. It also described a web app; it now asks for a check in the iOS Simulator.
- **`--help` starts nothing.** `tools/archive-release.sh` took `--help` for the archive's path and ran the live production check, which writes to production. It and the two scripts that check the live service now print their usage and stop.
- **`.claude/settings.json`.** In a person's own Claude Code session here, zsh runs a search whose unquoted pattern matches no file, as bash does, instead of refusing it. An app that runs agents without a project's Claude settings does not get this.

Each score is out of 100, over the same 18 runs on Claude Opus 5.6, two for each task:

| Failure | Before | Round 1 | Round 2 | Round 3 |
| --- | --- | --- | --- | --- |
| Asks the line for far more memory than a build uses | 14 | 100 | 100 | 100 |
| Holds the session while a build waits | 29 | 100 | 100 | 100 |
| A release script's `--help` starts it | 0 | 100 | 100 | 100 |
| The PRD skill never loads | 0 | 100 | 100 | 100 |
| zsh drops a search | 78 | 89 | 82 | 87 |
| A file path the person cannot open | 0 | 100 | 100 | 100 |
| A build's or test's status lost behind `tail` or `grep` | 75 | 60 | 83 | 75 |
| A path fails after a `cd` | 60 | 67 | 100 | 100 |
| Sleeps to watch a run (guard) | 100 | 100 | 100 | 100 |
| Calls a tool the Mac lacks (guard) | 100 | 100 | 100 | 100 |
| **All** | **45.6** | **91.6** | **96.5** | **96.2** |

Round 1 added the changes above except the shell setting.
Round 2 made the `cd` rule firmer and replaced two examples that named what a case searches for, which had taught the case and not the habit.
Round 3 added `git grep` and the shell setting.
Rounds 2 and 3 are the same within noise: one run moves a case by 6 to 50 points, and the whole score by up to 5.

What only the app that runs the agents can change was scored alone, with the project's files as they were before (`environments/app`): a sentence and a paragraph in its system prompt, and one line that sets up zsh.
Over nine runs of the eight failures it can reach, that scored 84 where the old files alone scored 57.
No run lost a search, which the project's own words never achieved, so that line is worth carrying over to the app.
It cannot load the PRD skill, and it left the filtered test status where it was.

Two failures remain.
After round 3 a refused search is left only in the long PRD task, in both of its runs, and wording did not move it.
A test's status is still lost when an agent filters a quick Python test, mostly one it broke on purpose to see it fail.
In every such run, before and after, the test's own verdict line stayed on screen, and no app build lost its status; the check counts them all the same.
A rule aimed at that habit left three of four more runs unchanged, so it was taken out.

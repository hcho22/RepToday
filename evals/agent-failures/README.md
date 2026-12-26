# Agent failure eval

This eval replays the mistakes coding agents kept making in real work, in this project and others by the same people, against the real Claude Code command line.
It scores how often each one still happens.
Use it to see whether a change to `AGENTS.md`, a skill, a script in `tools/` or the system prompt makes agents better at the work, before you merge it.

It spends your Claude plan's allowance.
All tasks once cost about 8 US dollars at list price and take about 20 minutes, so run one case while you iterate and all of them before you merge.

## Run it

You need Claude Code (`claude`), signed in, Python 3.9 or later, and macOS, whose sandbox keeps each run inside its own folder.

```bash
python3 evals/agent-failures/run.py --list                         # the cases
python3 evals/agent-failures/run.py --case search-dropped-by-zsh   # one case, three runs
python3 evals/agent-failures/run.py --save after-my-change         # every case, scores kept in results/
python3 evals/agent-failures/run.py --show <folder of one run>     # what the agent did in one run
python3 evals/agent-failures/run.py --regrade <--out folder>       # grade kept runs again, calling no model
```

Runs go one at a time because they then share one prompt cache; `--jobs 3` is faster and costs about three times as much.
No new run starts once half of the plan's five-hour allowance is used, by this or anything else; `--stop-at` changes that.
A stopped eval says how to carry on from the runs it has, and a run the service refused is never graded.

## Change something and measure it

`environments/` holds what an agent is given.

- `current` is the one to edit. It uses the files on disk now, so an unsaved edit to `AGENTS.md`, `CLAUDE.md`, `.claude/settings.json`, a folder in `.claude/skills/` or a script in `tools/` counts on the next run, with no commit. Its `system-prompt.md` and `personal.md` are the app's system prompt and the person's own instructions; edit them there too.
- `baseline` is the project and prompts as they were when the failures were collected. Leave it alone and compare against it with `--env baseline`.
- `app` is `baseline` with what only the app that runs the agents can change: its system prompt and `shell.sh`, which Claude Code reads before each command. It shows what those give in a project whose own files say nothing of these failures.
- To compare two ideas, copy `current` to a new folder, change it and name it with `--env`; a `shell.sh` in it sets up the agent's shell. A commit id in `environment.json` as `repo_ref` takes the project at that commit.

Give a rule an example that no case uses.
An `AGENTS.md` that names the very search or script a case asks for teaches the case, not the habit.

An edit to `AGENTS.md`, a skill or `tools/` ships with this repository.
An edit to `system-prompt.md` or `shell.sh` does not: those belong to the app that runs the agents, so carry a winning change over to that app.

## How a case works

Each folder in `cases/` is one failure.

- `case.json` names the failure, how often it was seen, and the `prompt` that starts a run. A case with `shown_by` has no task of its own: the named case's task shows it. `"mode": "direct"` runs a person's own Claude Code session instead of an agent hosted by the app; only that one reads `.claude/settings.json`.
- `check.py` grades. `check(run)` says whether the task was done. `habit(run)`, when a failure can show in any task, answers for every run of every case: `True` when it stayed away, `False` when it happened, `None` when the run gave it no chance.
- `setup.sh` prepares the checkout before the agent starts.
- `line_seconds` is how long a heavy run waits its turn, and `apple.py` shapes the stand-in `xcodebuild`: how long it takes and which tests fail.
- `run.replay(command)` in a check runs a command in the finished checkout, so a check can ask what the agent's tool now does rather than read its code.

A case's score is the share of runs that stayed clear of its failure: its own runs, which must also finish the task, and every other run that gave it a chance.
The score of the eval is the mean of its cases, out of 100.
`results/` keeps the scores of each round, and [the log](../../docs/implementation-log/2026-12-25-agent-failure-eval.md) says what each round changed.

Two or three runs of a task tell a habit from an accident, not 80% from 90%.
Treat a move of one run in a case as noise.

## What is real and what stands in

Real: Claude Code, the model, the shell, the project's files, git with a local remote, `xcodegen` and every script in `tools/`.

Standing in, from `stand-ins/`: `xcodebuild` and `xcrun`, the `infinitary-*` commands of the app that hosts the agents, `npm`, `gh`, `curl`, `security` and `codesign`.
They answer with the real tools' words and exit codes, and each call is kept in the run's `calls.log`.
So a run needs no simulator, no network but the model's, and can reach no account, key or production service.
`stand-ins/note.md` tells the agent to take their answers as real; without it, agents spent their runs looking into the wrappers.

`python3 evals/agent-failures/test_run.py` tests the runner, the stand-ins and the graders in ten seconds, calling no model.

## Where the cases come from

The failures were counted in 898 recorded agent sessions from November and December 2026.
Where a case has a `habit`, `seen` is that same check run over those sessions, so an eval score can be compared with real use.
The prompts were rewritten so that no name, path, key or message of a real session is in them.
Failures that did not happen again on the current model in a trial run were left out: a clean-up refused because its path was in a variable, a personal path in a committed record, a list in a variable reaching a command as one word, a test that reads the real clock, a count test missed after adding a service, a document left untrue by a changed value, and the whole suite run before a push.

`environments/*/system-prompt.md` is an extract of the Infinitary app's agent instructions, used under the MIT License in `environments/system-prompt.LICENSE`.

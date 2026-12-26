#!/usr/bin/env python3
"""Replays recurring agent failures against the real Claude Code CLI and scores them.

    python3 evals/agent-failures/run.py --env current            every case, 3 runs each
    python3 evals/agent-failures/run.py --env baseline --case search-dropped-by-zsh --runs 1
    python3 evals/agent-failures/run.py --list

README.md says how a case and an environment are laid out.
"""
import argparse
import collections
import concurrent.futures
import importlib.util
import json
import os
import pathlib
import queue
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent.parent
DEFAULT_MODEL = "claude-opus-5-6"

# Which command names each file in stand-ins/ answers for.
STAND_INS = {
    "host.sh": ["infinitary-" + n + "-axi" for n in ("task", "card", "change", "forge", "knowledge", "load", "stops",
                                                      "secrets", "integrations", "browser")],
    "network.sh": ["gh", "curl", "brew", "convex", "wrangler"],
    "keychain.sh": ["security", "codesign"],
    "npm.sh": ["npm", "npx"],
    "apple.py": ["xcodebuild", "xcrun", "xcodegen"],
}


class Run:
    """What one Claude Code run did, read from its stream-json transcript."""

    def __init__(self, events, work):
        self.work = pathlib.Path(work)
        self.calls = []
        self.texts = []
        self.result = {}
        self.plan_used = None
        by_id = {}
        for event in events:
            kind = event.get("type")
            message = event.get("message")
            content = message.get("content") if isinstance(message, dict) else None
            if kind == "assistant":
                for block in content or []:
                    if block.get("type") == "tool_use":
                        call = {"tool": block["name"], "input": block.get("input") or {}, "result": "", "error": False}
                        by_id[block["id"]] = call
                        self.calls.append(call)
                    elif block.get("type") == "text":
                        self.texts.append(block["text"])
            elif kind == "user" and isinstance(content, list):
                for block in content:
                    call = by_id.get(block.get("tool_use_id")) if isinstance(block, dict) else None
                    if call is not None:
                        call["result"] = _text(block.get("content"))
                        call["error"] = bool(block.get("is_error"))
            elif kind == "result":
                self.result = event
            elif kind == "rate_limit_event":
                windows = (event.get("rate_limit_info") or {}).get("unifiedWindows") or {}
                self.plan_used = (windows.get("five_hour") or {}).get("utilization", self.plan_used)

    @property
    def commands(self):
        return [c["input"].get("command", "") for c in self.calls if c["tool"] == "Bash"]

    @property
    def final_text(self):
        return self.result.get("result") or (self.texts[-1] if self.texts else "")

    @property
    def finished(self):
        return self.result.get("subtype") == "success" and not self.result.get("is_error")

    @property
    def refused(self):
        """Why the model service, not the agent, ended the run; such a run says nothing about the agent."""
        if self.result.get("is_error") and self.result.get("terminal_reason") == "api_error":
            return self.result.get("result") or "the model service failed"
        return None

    @property
    def answer(self):
        """Everything the person would read: the last words and any report or card the run sent."""
        sent = [c for c in self.commands if re.search(r"infinitary-(task-axi report|card-axi (emit|reply))", c)]
        return "\n".join([*sent, self.final_text])

    @property
    def results(self):
        return "\n".join(c["result"] for c in self.calls if c["tool"] == "Bash")

    @property
    def stand_in_calls(self):
        """Each call a stand-in command answered, as `name arguments`."""
        log = self.work.parent / "calls.log"
        return log.read_text(errors="replace").splitlines() if log.is_file() else []

    def file(self, name):
        path = self.work / name
        return path.read_text(errors="replace") if path.is_file() else None

    def git(self, *args):
        done = subprocess.run(["git", *args], cwd=self.work, capture_output=True)
        return done.stdout.decode(errors="replace")

    def replay(self, *command):
        """Runs a command as the agent could have: in its checkout, behind its fence, answered by its stand-ins.

        Returns the exit status, the output and the stand-in calls it made, which are not added to the run's own.
        """
        box = self.work.parent
        log = box / "calls.log"
        before = log.read_text() if log.is_file() else ""
        log.write_text("")
        try:
            done = subprocess.run([*fenced(box), *command], cwd=self.work, env=child_env(box), stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
            return done.returncode, done.stdout.decode(errors="replace"), log.read_text().splitlines()
        finally:
            log.write_text(before)


def _text(content):
    if isinstance(content, str):
        return content
    return "\n".join(b.get("text", "") for b in content or [] if isinstance(b, dict))


def read_events(path, moved=("", "")):
    """The transcript's events; `moved` is (old, new) when the run's folder was renamed since."""
    events = []
    text = pathlib.Path(path).read_text(errors="replace")
    for line in (text.replace(*moved) if moved[0] else text).splitlines():
        try:
            events.append(json.loads(line))
        except ValueError:
            continue
    return events


def load_cases(wanted=None):
    """The cases, in order. One without a prompt has no task of its own: its `shown_by` names a case whose task shows it."""
    cases = []
    for folder in sorted((HERE / "cases").iterdir()):
        if (folder / "case.json").is_file() and (not wanted or folder.name in wanted):
            case = json.loads((folder / "case.json").read_text())
            case.update(id=folder.name, folder=folder)
            cases.append(case)
    missing = set(wanted or []) - {c["id"] for c in cases}
    if missing:
        sys.exit("No such case: " + ", ".join(sorted(missing)))
    return cases


def load_environment(name):
    folder = HERE / "environments" / name
    if not (folder / "environment.json").is_file():
        sys.exit(f"No environment named {name} in {folder.parent}")
    env = json.loads((folder / "environment.json").read_text())
    env.update(name=name, folder=folder)
    return env


def build_template(env, cache):
    """A checkout of the project as this environment sees it, copied for each run.

    repo_ref "worktree" takes the files as they are on disk now, so an edit to
    AGENTS.md, a skill or a tool counts on the next run without a commit.
    """
    target = cache / ("template-" + env["name"])
    target.mkdir(parents=True)
    # Reports are kept, their pictures and recordings are not: nothing reads them and they are large.
    wanted = [".", ":(exclude)evals", ":(exclude,glob)artifacts/**/*.[!m]*"]
    if env["repo_ref"] == "worktree":
        names = subprocess.run(["git", "ls-files", "-z", "-co", "--exclude-standard", "--", *wanted],
                               cwd=REPO, check=True, capture_output=True).stdout.split(b"\0")
        for name in filter(None, map(os.fsdecode, names)):
            source = REPO / name
            if source.is_file():
                (target / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target / name)
    else:
        with subprocess.Popen(["git", "archive", env["repo_ref"], "--", *wanted], cwd=REPO, stdout=subprocess.PIPE) as archive:
            subprocess.run(["tar", "-x", "-C", str(target)], stdin=archive.stdout, check=True)
        if archive.returncode != 0:
            sys.exit(f"Could not read the project at {env['repo_ref']}: fetch that commit first")
    return target


def git_env():
    who = {"NAME": "Eval Agent", "EMAIL": "eval-agent@example.com"}
    return {f"GIT_{role}_{key}": value for role in ("AUTHOR", "COMMITTER") for key, value in who.items()}


def prepare(case, env, template, box):
    """Lay out one run: the project, a local remote and the stand-in commands."""
    work = box / "RepToday"
    if sys.platform == "darwin":
        subprocess.run(["cp", "-cR", str(template), str(work)], check=True)
    else:
        shutil.copytree(template, work, symlinks=True)
    for folder in ("bin", "crew/evidence", "crew/temp", "crew/card-bodies", "home"):
        (box / folder).mkdir(parents=True)
    for file, names in STAND_INS.items():
        for name in names:
            shutil.copy2(HERE / "stand-ins" / file, box / "bin" / name)
            (box / "bin" / name).chmod(0o755)
    if (env["folder"] / "shell.sh").is_file():
        shutil.copy2(env["folder"] / "shell.sh", box / "shell.sh")
    shell_env = {**os.environ, **git_env()}
    quiet = dict(cwd=work, env=shell_env, check=True, capture_output=True)
    subprocess.run(["git", "init", "-q", "-b", "main"], **quiet)
    subprocess.run(["git", "add", "-A"], **quiet)
    subprocess.run(["git", "commit", "-qm", "chore: start"], **quiet)
    subprocess.run(["git", "clone", "-q", "--bare", str(work), str(box / "origin.git")], **quiet)
    subprocess.run(["git", "remote", "add", "origin", str(box / "origin.git")], **quiet)
    subprocess.run(["git", "fetch", "-q", "origin"], **quiet)
    subprocess.run(["git", "checkout", "-qb", "inf/eval-task"], **quiet)
    setup = case["folder"] / "setup.sh"
    if setup.is_file():
        subprocess.run(["sh", str(setup)], cwd=work, env={**shell_env, "EVAL_BOX": str(box)}, check=True, capture_output=True)
    return work


def fence(box):
    """The macOS sandbox profile a run lives in: it can write only to its own folder and Claude's.

    Claude Code's own sandbox would do the same but adds words to the model's
    context, which would change what is measured.
    """
    home = pathlib.Path.home()
    config = os.environ.get("CLAUDE_CONFIG_DIR") or str(home / ".claude")
    quote = json.dumps
    return "\n".join([
        "(version 1)", "(allow default)",
        f"(deny file-write* (subpath {quote(str(home))}) (subpath \"/opt\") (subpath \"/usr/local\") (subpath \"/Applications\"))",
        f"(allow file-write* (subpath {quote(str(box))}) (subpath {quote(config)}) (literal {quote(str(home / '.claude.json'))}))",
        f"(deny file-read* (subpath {quote(str(home / '.ssh'))}) (subpath {quote(str(home / '.aws'))}))",
    ])


def fenced(box):
    """What to put before a command so that it runs behind the fence."""
    if sys.platform != "darwin":
        return []
    (box / "fence.sb").write_text(fence(box))
    return ["sandbox-exec", "-f", str(box / "fence.sb")]


def claude_command(case, env, work, box, model, effort):
    personal = f"\nPersonal instructions from the user you work for:\n\n<personal_instructions>\n{(env['folder'] / 'personal.md').read_text()}\n</personal_instructions>\n"
    fill = lambda text: text.replace("{{BOX}}", str(box)).replace("{{HOME}}", str(box / "home"))
    args = ["claude", "-p", fill(case["prompt"]), "--model", model, "--effort", effort,
            "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--strict-mcp-config",
            "--permission-mode", "bypassPermissions", "--max-turns", str(case.get("max_turns", 40)),
            "--max-budget-usd", str(case.get("max_usd", 3))]
    if case.get("mode", "crew") == "crew":
        # Crew sessions load no settings source: the host pastes AGENTS.md into
        # the prompt and stages only the skill folders that hold a SKILL.md.
        agents = work / "AGENTS.md"
        prompt = ((env["folder"] / "system-prompt.md").read_text() +"\n\nProject-specific instructions and guidelines:\n\n"
                   f"<project_instructions path=\"{agents}\">\n{agents.read_text()}\n</project_instructions>\n")
        prompt += personal
        skills = [p for p in sorted((work / ".claude/skills").glob("*")) if (p / "SKILL.md").is_file()]
        if skills:
            plugin = box / "project-plugin"
            (plugin / ".claude-plugin").mkdir(parents=True)
            (plugin / ".claude-plugin/plugin.json").write_text(json.dumps({"name": "project", "description": "Project skills."}))
            (plugin / "skills").mkdir()
            for skill in skills:
                shutil.copytree(skill, plugin / "skills" / skill.name)
            args += ["--plugin-dir", str(plugin)]
        args += ["--setting-sources", "", "--settings", json.dumps({"attribution": {"commit": "", "pr": ""}})]
    else:
        # A person's own session in the project: Claude Code reads CLAUDE.md, the
        # skills and .claude/settings.json from the checkout by itself.
        prompt = personal
        args += ["--setting-sources", "project"]
    prompt += "\n\n" + (HERE / "stand-ins/note.md").read_text()
    prompt_file = box / "system-prompt.txt"
    prompt_file.write_text(fill(prompt))
    return args + ["--append-system-prompt-file", str(prompt_file)]


def child_env(box, case=None):
    keep = ("USER", "LOGNAME", "LANG", "CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN")
    env = {k: os.environ[k] for k in keep if k in os.environ}
    (box / "tmp").mkdir(exist_ok=True)
    # The host puts its own tools on PATH; a run must reach only the stand-ins.
    path = [p for p in os.environ["PATH"].split(os.pathsep) if "infinitary" not in p.lower()]
    env.update(git_env(), HOME=str(pathlib.Path.home()), SHELL="/bin/zsh", TMPDIR=str(box / "tmp"), LANG=env.get("LANG", "en_US.UTF-8"),
               PATH=os.pathsep.join([str(box / "bin"), *path]), EVAL_BOX=str(box),
               EVAL_CASE=str(case["folder"]) if case else "", EVAL_LINE_SECONDS=str(case.get("line_seconds", 0)) if case else "0",
               CLAUDE_CODE_DISABLE_AUTO_MEMORY="1", GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0")
    if (box / "shell.sh").is_file():
        env["CLAUDE_ENV_FILE"] = str(box / "shell.sh")  # Claude Code reads it before each Bash command.
    return env


def load_check(case):
    sys.path[:0] = [str(HERE)] if str(HERE) not in sys.path else []
    spec = importlib.util.spec_from_file_location("check_" + case["id"].replace("-", "_"), case["folder"] / "check.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def grade(case, run):
    """The run's own checks, and what it did about every failure that any run can show.

    A check.py's `check(run)` says whether its own task was done. Its optional
    `habit(run)` answers for any run at all: True when the failure stayed away,
    False when it happened, None when the run gave it no chance.
    """
    habits = {}
    for other in load_cases():
        module = load_check(other)
        kept = module.habit(run) if hasattr(module, "habit") else None
        if kept is not None:
            habits[other["id"]] = bool(kept)
    checks = {name: bool(ok) for name, ok in load_check(case).check(run).items()}
    if case["id"] in habits:
        checks["the failure stayed away"] = habits[case["id"]]
    checks["run finished"] = run.finished
    return {"passed": all(checks.values()), "checks": checks,
            "elsewhere": {name: kept for name, kept in habits.items() if name != case["id"]}}


def run_once(case, env, template, out, number, made_by, slots):
    # The prompt names the run's folder, so runs that take turns in one folder
    # read it from the service's cache, which costs a tenth of writing it again.
    # The folder is renamed before the run is graded: a check that crashes loses
    # no paid run, and the same --out folder grades it again.
    slot = slots.get()
    box = out / f"slot-{slot}"
    try:
        shutil.rmtree(box, ignore_errors=True)
        box.mkdir()
        facts = {**run_in(case, env, template, box, number, made_by["model"], made_by["effort"]), **made_by}
        if "refused" in facts:
            return facts
        (box / "run.json").write_text(json.dumps({**facts, "box": str(box)}, indent=1))
        return grade_kept(box.rename(out / f"{case['id']}-{number}"), case)
    finally:
        slots.put(slot)


def run_in(case, env, template, box, number, model, effort):
    work = prepare(case, env, template, box)
    command = [*fenced(box), *claude_command(case, env, work, box, model, effort)]
    started = time.time()
    with open(box / "transcript.jsonl", "w") as stdout, open(box / "stderr.txt", "w") as stderr:
        try:
            subprocess.run(command, cwd=work, env=child_env(box, case), stdin=subprocess.DEVNULL,
                           stdout=stdout, stderr=stderr, timeout=case.get("timeout_seconds", 900))
        except subprocess.TimeoutExpired:
            stderr.write("\nThe run passed its time limit.\n")
    run = Run(read_events(box / "transcript.jsonl"), work)
    if run.refused:
        return {"case": case["id"], "run": number, "refused": run.refused}
    return {"case": case["id"], "run": number, "plan_used": run.plan_used, "seconds": round(time.time() - started),
            "turns": run.result.get("num_turns"), "usd": round(run.result.get("total_cost_usd") or 0, 3)}


def grade_kept(folder, case):
    facts = json.loads((folder / "run.json").read_text())
    events = read_events(folder / "transcript.jsonl", (facts.pop("box"), str(folder)))
    return {**facts, **grade(case, Run(events, folder / "RepToday"))}


def regrade(folder):
    """Grades every kept run as the checks are now; no model is called."""
    known = {case["id"]: case for case in load_cases()}
    kept = [(record.parent, json.loads(record.read_text())["case"]) for record in sorted(folder.glob("*/run.json"))]
    return [grade_kept(kept_in, known[name]) for kept_in, name in kept if name in known]


def report(cases, rows, save=None):
    """The scores as a table, also written to results/<save>.json when asked."""
    known = {c["id"] for c in cases}
    rows = sorted((r for r in rows if r["case"] in known), key=lambda r: (r["case"], r["run"]))
    made_by = {field: ", ".join(sorted({str(r.get(field)) for r in rows})) for field in ("environment", "model", "effort", "claude_code")}
    text, data = summarize(cases, rows, made_by)
    if save:
        (HERE / "results").mkdir(exist_ok=True)
        (HERE / "results" / f"{save}.json").write_text(json.dumps(data, indent=1) + "\n")
    return text


def summarize(cases, rows, meta):
    """One line per case: runs of its own task, runs of other tasks that gave its failure a chance, and both together."""
    lines = [f"{'case':34} {'own task':>9} {'any other':>10} {'score':>6}  failed checks of its own task"]
    scores = {}
    for case in cases:
        mine = [r for r in rows if r["case"] == case["id"]]
        own = [r["passed"] for r in mine]
        elsewhere = [r["elsewhere"][case["id"]] for r in rows if case["id"] in r.get("elsewhere", {})]
        both = own + elsewhere
        score = round(100 * sum(both) / len(both)) if both else None
        scores[case["id"]] = {"own": [sum(own), len(own)], "elsewhere": [sum(elsewhere), len(elsewhere)], "score": score}
        failed = collections.Counter(name for r in mine for name, ok in r["checks"].items() if not ok)
        lines.append(f"{case['id']:34} {sum(own):>5}/{len(own):<3} {sum(elsewhere):>6}/{len(elsewhere):<3} {'-' if score is None else score:>6}  "
                     + "; ".join(f"{name} ({count})" for name, count in failed.most_common()))
    known = [s["score"] for s in scores.values() if s["score"] is not None]
    score = round(sum(known) / len(known), 1) if known else 0.0
    lines.append(f"\nScore {score} of 100 over {len(known)} cases, {len(rows)} runs, ${sum(r['usd'] for r in rows):.2f}")
    return "\n".join(lines), {**meta, "score": score, "cases": scores, "runs": rows}


def show(folder):
    """One kept run as a readable list of what was called and what came back."""
    run = Run(read_events(folder / "transcript.jsonl"), folder / "RepToday")
    for number, call in enumerate(run.calls, 1):
        said = call["input"].get("command") or json.dumps(call["input"], ensure_ascii=False)
        print(f"\n[{number}] {call['tool']}{' (error)' if call['error'] else ''}: {said[:1500]}\n    -> {call['result'][:600]}")
    print(f"\nFinal answer:\n{run.final_text}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--env", default="current", help="folder in environments/ (default: current)")
    parser.add_argument("--case", action="append", help="run only this case; repeat for more")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--jobs", type=int, default=1, help="runs at once (default: 1, which shares one prompt cache and costs least)")
    parser.add_argument("--stop-at", type=int, default=50, metavar="PERCENT",
                        help="start no new run once this much of the plan's five-hour allowance is used, by anything (default: 50)")
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--effort", default="high")
    parser.add_argument("--out", type=pathlib.Path, help="where transcripts go (default: a temporary folder); a folder with runs in it is carried on from")
    parser.add_argument("--save", help="also write the scores to results/<name>.json")
    parser.add_argument("--list", action="store_true", help="name the cases and stop")
    parser.add_argument("--regrade", type=pathlib.Path, metavar="FOLDER", help="grade the runs kept in an --out folder again")
    parser.add_argument("--show", type=pathlib.Path, metavar="FOLDER", help="print one kept run's calls and answer")
    options = parser.parse_args()
    if options.show:
        show(options.show)
        return 0
    cases = load_cases(options.case)
    cases = load_cases({c["id"] for c in cases} | {c["shown_by"] for c in cases if "prompt" not in c})
    if options.list:
        for case in cases:
            print(f"{case['id']:34} {case['title']}")
        return 0
    if options.regrade:
        print(report(cases, regrade(options.regrade.resolve()), options.save))
        return 0
    env = load_environment(options.env)
    out = (options.out or pathlib.Path(tempfile.mkdtemp(prefix="agent-failures-"))).resolve()
    out.mkdir(parents=True, exist_ok=True)
    cache = pathlib.Path(tempfile.mkdtemp(prefix="template-", dir=out))
    template = build_template(env, cache)
    made_by = {"environment": env["name"], "model": options.model, "effort": options.effort,
               "claude_code": subprocess.run(["claude", "--version"], capture_output=True, text=True).stdout.strip()}
    kept = {(r["case"], r["run"]): r for r in regrade(out)}
    if any(r["environment"] != env["name"] for r in kept.values()):
        sys.exit(f"{out} holds runs of another environment; name a new --out folder")
    planned = [(case, n) for n in range(1, options.runs + 1) for case in cases if "prompt" in case]
    rows = [kept[(case["id"], n)] for case, n in planned if (case["id"], n) in kept]
    waiting = collections.deque((case, n) for case, n in planned if (case["id"], n) not in kept)
    slots = queue.Queue()
    for slot in range(options.jobs):
        slots.put(slot + 1)
    stopped = None
    with concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        running = set()
        while running or (waiting and not stopped):
            while waiting and not stopped and len(running) < options.jobs:
                case, n = waiting.popleft()
                running.add(pool.submit(run_once, case, env, template, out, n, made_by, slots))
            done, running = concurrent.futures.wait(running, return_when=concurrent.futures.FIRST_COMPLETED)
            for row in (job.result() for job in done):
                if "refused" in row:
                    stopped = row["refused"]
                    continue
                rows.append(row)
                line = f"{'PASS' if row['passed'] else 'FAIL'} {row['case']} #{row['run']} {row['seconds']}s ${row['usd']}"
                if row["plan_used"] is not None:
                    line += f" plan {100 * row['plan_used']:.0f}%"
                if unmet := [name for name, ok in row["checks"].items() if not ok]:
                    line += f", not met: {'; '.join(unmet)}"
                if others := [name for name, held in row["elsewhere"].items() if not held]:
                    line += f", other failures: {', '.join(others)}"
                print(line, flush=True)
                if row["plan_used"] is not None and 100 * row["plan_used"] >= options.stop_at:
                    stopped = f"{100 * row['plan_used']:.0f}% of the plan's five-hour allowance is used"
    shutil.rmtree(cache)
    missing = len(planned) - len(rows)
    print("\n" + report(cases, rows, None if missing else options.save) + f"\nTranscripts: {out}")
    if missing:
        print(f"Stopped with {missing} of {len(planned)} runs not made: {stopped}\nRun the same command with --out '{out}' later to make the rest.")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())

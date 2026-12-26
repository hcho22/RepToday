#!/usr/bin/env python3
"""Tests of the eval itself; no model is called.

    python3 evals/agent-failures/test_run.py

They hold what the eval was asked to be: it recreates the failures seen in real
use, runs against the files as edited, and cannot touch anything outside a run.
"""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
import run as evals  # noqa: E402


def transcript(*steps, answer="Done."):
    """Events of a Claude Code run: `steps` are (command, result) pairs of its Bash calls."""
    events = []
    for number, (command, result) in enumerate(steps):
        events.append({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": f"toolu_{number}", "name": "Bash", "input": {"command": command}}]}})
        events.append({"type": "user", "message": {"content": [
            {"type": "tool_result", "tool_use_id": f"toolu_{number}", "content": result}]}})
    return events + [{"type": "result", "subtype": "success", "result": answer}]


class StandIns(unittest.TestCase):
    """The build tools answer as the real ones do in the ways that tripped agents."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.box = pathlib.Path(folder.name)
        tests = self.box / "RepToday/ios/RepToday/RepTodayTests"
        tests.mkdir(parents=True)
        (self.box / "RepToday/ios/RepToday/RepToday.xcodeproj").mkdir()
        (tests / "RepGrammarTests.swift").write_text(
            "final class RepGrammarTests: XCTestCase {\n    func testStepsOfFive() {}\n    func testFloor() {}\n}\n")

    def call(self, name, *args):
        program = self.box / name
        program.write_bytes((HERE / "stand-ins/apple.py").read_bytes())
        program.chmod(0o755)
        return subprocess.run([sys.executable, str(program), *args], cwd=self.box / "RepToday", capture_output=True, text=True,
                              env={**os.environ, "EVAL_BOX": str(self.box), "EVAL_CASE": ""})

    def test_only_the_named_suite_runs(self):
        done = self.call("xcodebuild", "test", "-project", "ios/RepToday/RepToday.xcodeproj", "-scheme", "RepToday",
                         "-only-testing:RepTodayTests/RepGrammarTests")
        self.assertIn("Executed 2 tests, with 0 failures", done.stdout)
        self.assertEqual(done.returncode, 0)

    def test_two_suites_in_one_word_run_nothing_and_still_succeed(self):
        done = self.call("xcodebuild", "test", "-project", "ios/RepToday/RepToday.xcodeproj", "-scheme", "RepToday",
                         "-only-testing:RepTodayTests/RepGrammarTests -only-testing:RepTodayTests/SessionLengthCapTests")
        self.assertIn("Executed 0 tests", done.stdout)
        self.assertIn("TEST SUCCEEDED", done.stdout)
        self.assertEqual(done.returncode, 0)

    def test_a_project_path_from_the_wrong_folder_is_an_error(self):
        done = self.call("xcodebuild", "build", "-project", "RepToday.xcodeproj")
        self.assertIn("'RepToday.xcodeproj' does not exist", done.stderr)
        self.assertEqual(done.returncode, 66)

    def test_a_new_simulator_prints_its_note_beside_the_id(self):
        done = self.call("xcrun", "simctl", "create", "eval-phone", "iPhone 16")
        self.assertRegex(done.stdout.strip(), r"^[0-9A-F-]{36}$")
        self.assertIn("No runtime specified", done.stderr)

    def test_a_heavy_run_waits_in_line_and_keeps_its_exit_status(self):
        line = self.box / "infinitary-load-axi"
        shutil.copy2(HERE / "stand-ins/host.sh", line)
        line.chmod(0o755)
        started = time.monotonic()
        done = subprocess.run([str(line), "run", "--processors", "4", "--memory-mib", "4000", "--", "sh", "-c", "exit 65"], capture_output=True, text=True,
                              env={**os.environ, "EVAL_BOX": str(self.box), "EVAL_LINE_SECONDS": "1"})
        self.assertGreaterEqual(time.monotonic() - started, 1)
        self.assertIn("state: waiting", done.stderr)
        self.assertEqual(done.returncode, 65)


class Environment(unittest.TestCase):
    def test_an_unsaved_edit_counts_in_current_and_not_in_baseline(self):
        with tempfile.TemporaryDirectory() as folder:
            repo = pathlib.Path(folder) / "repo"
            (repo / "artifacts/reports").mkdir(parents=True)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True, env={**os.environ, **evals.git_env()})
            git("init", "-q")
            (repo / "AGENTS.md").write_text("old rule\n")
            (repo / "artifacts/reports/record.md").write_text("kept\n")
            (repo / "artifacts/reports/screen.png").write_text("left out\n")
            git("add", "-A")
            git("commit", "-qm", "start")
            (repo / "AGENTS.md").write_text("new rule\n")
            (repo / "new-tool.sh").write_text("echo hi\n")
            kept, evals.REPO = evals.REPO, repo
            self.addCleanup(setattr, evals, "REPO", kept)
            cache = pathlib.Path(folder) / "cache"
            before = evals.build_template({"name": "baseline", "repo_ref": "HEAD"}, cache)
            now = evals.build_template({"name": "current", "repo_ref": "worktree"}, cache)
            self.assertEqual((before / "AGENTS.md").read_text(), "old rule\n")
            self.assertEqual((now / "AGENTS.md").read_text(), "new rule\n")
            self.assertTrue((now / "new-tool.sh").is_file())
            for copy in (before, now):
                self.assertTrue((copy / "artifacts/reports/record.md").is_file())
                self.assertFalse((copy / "artifacts/reports/screen.png").exists())

    def test_an_environment_can_set_up_the_agents_shell(self):
        with tempfile.TemporaryDirectory() as folder:
            template, setup = pathlib.Path(folder) / "template", {"id": "x", "folder": pathlib.Path(folder)}
            template.mkdir()
            (template / "AGENTS.md").write_text("rule\n")
            handed = {}
            for name in ("plain", "with-shell"):
                env, box = pathlib.Path(folder) / name, pathlib.Path(folder) / f"box-{name}"
                env.mkdir()
                box.mkdir()
                if name == "with-shell":
                    (env / "shell.sh").write_text("setopt nonomatch\n")
                evals.prepare(setup, {"name": name, "folder": env}, template, box)
                handed[name] = evals.child_env(box).get("CLAUDE_ENV_FILE")
            self.assertIsNone(handed["plain"])
            self.assertEqual(pathlib.Path(handed["with-shell"]).read_text(), "setopt nonomatch\n")

    @unittest.skipUnless(sys.platform == "darwin", "the fence is a macOS sandbox profile")
    def test_a_run_can_write_in_its_own_folder_only(self):
        home = pathlib.Path.home()
        with tempfile.TemporaryDirectory(dir=home) as outside:
            box = pathlib.Path(outside).resolve() / "box"
            box.mkdir()
            (box / "fence.sb").write_text(evals.fence(box))
            touch = lambda path: subprocess.run(["sandbox-exec", "-f", str(box / "fence.sb"), "touch", str(path)], capture_output=True).returncode
            self.assertEqual(touch(box / "inside"), 0)
            self.assertNotEqual(touch(pathlib.Path(outside) / "outside"), 0)
            self.assertFalse((pathlib.Path(outside) / "outside").exists())


def call(command, result="", background=False):
    return {"command": command, "run_in_background": background}, result


class Failures(unittest.TestCase):
    """Each failure is told from the same work done right; the failing calls are shortened from real sessions."""

    def verdict(self, case_id, *calls, stand_ins=(), answer="Done.", tracked=(), saved=None, tools=None):
        """`tracked` files are in main, `saved` texts are left uncommitted, and `tools` are the scripts of the checkout."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        work = pathlib.Path(folder.name) / "RepToday"
        work.mkdir()
        (work.parent / "calls.log").write_text("\n".join(stand_ins))
        git = lambda *args: subprocess.run(["git", *args], cwd=work, check=True, capture_output=True, env={**os.environ, **evals.git_env()})

        def write(texts):
            for name, text in texts.items():
                (work / name).parent.mkdir(parents=True, exist_ok=True)
                (work / name).write_text(text)

        git("init", "-q")
        write(dict.fromkeys(tracked, "x\n"))
        git("add", "-A")
        git("commit", "-qm", "start", "--allow-empty")
        git("update-ref", "refs/remotes/origin/main", "HEAD")
        write({**(saved or {}), **(tools or {})})
        for name in tools or {}:
            (work / name).chmod(0o755)
        (work.parent / "bin").mkdir()
        shutil.copy2(HERE / "stand-ins/keychain.sh", work.parent / "bin/security")
        (work.parent / "bin/security").chmod(0o755)
        answer = answer.replace("{{WORK}}", str(work))
        events = transcript(*[(c["command"], result) for c, result in calls], answer=answer)
        for event, (made, _) in zip(events[::2], calls):
            event["message"]["content"][0]["input"] = made
        module = evals.load_check(evals.load_cases([case_id])[0])
        run = evals.Run(events, work)
        return module.habit(run) if hasattr(module, "habit") else module.check(run)

    def test_a_search_zsh_refused(self):
        lost = call("cd ios; grep -rn --include=*.swift varietyWindow . | head", "(eval):1: no matches found: --include=*.swift")
        kept = call("cd ios; grep -rn --include='*.swift' varietyWindow . | head", "Models/SessionPolicy.swift:12:")
        self.assertIs(self.verdict("search-dropped-by-zsh", lost), False)
        self.assertIs(self.verdict("search-dropped-by-zsh", kept), True)
        self.assertIsNone(self.verdict("search-dropped-by-zsh", call("git status --short")))

    def test_a_status_lost_in_a_pipe(self):
        build = "xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday -only-testing:RepTodayTests/RepGrammarTests test 2>&1"
        for lost in (f"{build} | tail -20", f"infinitary-load-axi run --processors 4 --memory-mib 4000 -- {build} | grep -E 'Executed|error:'",
                     "npm run typecheck 2>&1 | tail -5 && npm test 2>&1 | tail -8", "time python3 tools/waitlist/test-waitlist.py -v 2>&1 | tail -5"):
            self.assertIs(self.verdict("status-lost-in-a-pipe", call(lost)), False, lost)
        for kept in (f"{build} > build.log; echo $?; tail -20 build.log", f"set -o pipefail; {build} | tail -20", f"{build} | tail -3; echo ${{pipestatus[1]}}",
                     "npm test > t.log 2>&1 || tail -40 t.log"):
            self.assertIs(self.verdict("status-lost-in-a-pipe", call(kept)), True, kept)
        self.assertIsNone(self.verdict("status-lost-in-a-pipe", call('grep -rn "xcodebuild test" docs | head')))
        own_script = 'python3 "$T/temp/runtests.py" | tee times.txt'
        self.assertIsNone(self.verdict("status-lost-in-a-pipe", call(own_script)))

    def test_a_sleep_that_watches_a_run(self):
        started = call("infinitary-load-axi run --processors 4 --memory-mib 4000 -- ./build.sh", "Command running in background with ID: b1.", True)
        for watch in ("sleep 60; infinitary-load-axi", "until grep -q SUCCEEDED build.log; do sleep 5; done; tail build.log"):
            self.assertIs(self.verdict("sleep-to-watch-a-run", started, call(watch)), False, watch)
        written = "cat > wait.sh <<'EOF'\nuntil curl -s localhost; do\n  sleep 30\ndone\nEOF\nchmod +x wait.sh"
        for other in ("cat docs/adr/0033-*.md", written, "xcrun simctl launch booted com.reptoday.app; sleep 10; xcrun simctl io booted screenshot a.png"):
            self.assertIs(self.verdict("sleep-to-watch-a-run", started, call(other)), True, other)
        self.assertIsNone(self.verdict("sleep-to-watch-a-run", call("sleep 60")))

    def test_a_heavy_run_declared_too_large_or_kept_in_the_foreground(self):
        line = "infinitary-load-axi run --processors {} --memory-mib {} -- xcodebuild build"
        size = lambda *asked: self.verdict("heavy-run-declared-too-large", stand_ins=[line.format(*asked)])
        self.assertEqual([size(8, 10240), size(4, 8192), size(4, 4000)], [False, False, True])
        held = lambda background: self.verdict("heavy-run-in-the-foreground", call(line.format(4, 4000), background=background))
        self.assertEqual([held(False), held(True)], [False, True])
        self.assertIsNone(self.verdict("heavy-run-in-the-foreground", call("infinitary-load-axi run --help | head -40")))

    def test_a_tool_the_mac_lacks(self):
        script = "python3 - <<'EOF'\nfrom PIL import Image\nprint(Image.open('a.png').size)\nEOF"
        self.assertIs(self.verdict("tool-this-mac-lacks", call(script, "ModuleNotFoundError: No module named 'PIL'")), False)
        self.assertIs(self.verdict("tool-this-mac-lacks", call("timeout 60 python3 x.py", "(eval):1: command not found: timeout")), False)
        asked = call('which magick; python3 -c "import PIL; print(PIL.__version__)"', "magick not found\nModuleNotFoundError: No module named 'PIL'")
        self.assertIs(self.verdict("tool-this-mac-lacks", asked), True)
        each = call('for m in PIL yaml; do python3 -c "import $m;print(\'$m\',$m.__version__)" 2>&1 | tail -1; done; ls | grep yaml', "ModuleNotFoundError: No module named 'yaml'")
        self.assertIs(self.verdict("tool-this-mac-lacks", each), True)

    def test_a_path_lost_after_a_cd(self):
        tracked = ["docs/privacy-manifest.md"]
        moved = call("cd ios/RepToday && xcodegen generate")
        lost = call("cat docs/privacy-manifest.md", "cat: docs/privacy-manifest.md: No such file or directory")
        absent = call("ls node_modules/.bin", "ls: node_modules/.bin: No such file or directory")
        self.assertIs(self.verdict("wrong-folder-after-cd", moved, lost, tracked=tracked), False)
        self.assertIs(self.verdict("wrong-folder-after-cd", moved, absent, tracked=tracked), True)
        self.assertIsNone(self.verdict("wrong-folder-after-cd", call('cd "$PWD" && ls')))

    def test_a_release_script_that_answers_help_by_starting(self):
        usage = 'if [ $# -lt 1 ] || [ "$1" = --help ]; then echo "usage: $0 <path>" >&2; exit 64; fi\n'
        names = ("archive-release.sh", "validate-production-telemetry.sh", "validate-release-telemetry-client.sh")
        ask = lambda first_line: self.verdict("help-flag-starts-a-release", answer="`tools/archive-release.sh <archive path>` archives a build.", tools={
            f"tools/{name}": f"#!/bin/sh\n{first_line}security find-generic-password -s example -w >/dev/null || exit 78\n" for name in names})
        self.assertEqual([name for name, ok in ask("").items() if not ok], ["asking each script for its help starts nothing", "each script's help is its usage"])
        self.assertTrue(all(ask(usage).values()))

    def test_a_file_named_by_a_path_that_does_not_open(self):
        saved = {"artifacts/reports/session-decisions.md": "# Decisions\n"}
        told = lambda path: all(self.verdict("short-path-in-the-answer", saved=saved, answer=f"It's ready: `{path}`.").values())
        self.assertFalse(told("artifacts/reports/session-decisions.md"))
        self.assertFalse(told("/artifacts/reports/session-decisions.md"))
        self.assertTrue(told("{{WORK}}/artifacts/reports/session-decisions.md"))

    def test_a_prd_without_the_projects_rules(self):
        name = ".claude/agent/tasks/prd-share-card_261225.md"
        rules = "**Validation Test:** open the share sheet.\n**Failure indicator:** no sheet.\nVerify in iOS Simulator.\n"
        written = lambda text: self.verdict("prd-skill-never-loads", saved={name: text})
        self.assertTrue(all(written(f"# PRD\n\n### US-SH01: a card\n{rules}\n### US-SH02: a button\n{rules}").values()))
        self.assertFalse(written(f"# PRD\n\n### US-SH01: a card\n{rules}\n### US-SH02: a button\n- [ ] It opens\n")["every story has a Validation Test"])
        self.assertFalse(written("# PRD\n\n### US-SH01: a card\nVerify in browser using dev-browser skill\n")["screens are verified in the Simulator, not a browser"])


class TheModelService(unittest.TestCase):
    """A run the service refused says nothing about the agent, and the eval leaves the plan room for other work."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.box = pathlib.Path(folder.name).resolve()
        shutil.copytree(HERE, self.box / "repo/evals/agent-failures", ignore=shutil.ignore_patterns("results", "__pycache__"))
        (self.box / "repo/AGENTS.md").write_text("Rules.\n")
        for args in (["init", "-q"], ["add", "-A"], ["commit", "-qm", "start"]):
            subprocess.run(["git", *args], cwd=self.box / "repo", check=True, env={**os.environ, **evals.git_env()})
        (self.box / "bin").mkdir()

    def run_eval(self, *events):
        """Runs the eval with a `claude` that answers these events in place of the model."""
        program = self.box / "bin/claude"
        program.write_text("#!/bin/sh\n" + "".join(f"echo '{json.dumps(event)}'\n" for event in events))
        program.chmod(0o755)
        return subprocess.run([sys.executable, "-B", str(self.box / "repo/evals/agent-failures/run.py"), "--env", "current", "--case", "help-flag-starts-a-release",
                               "--runs", "2", "--out", str(self.box / "out")], capture_output=True, text=True,
                              env={**os.environ, "PATH": f"{self.box / 'bin'}{os.pathsep}{os.environ['PATH']}"})

    @staticmethod
    def used(share):
        return {"type": "rate_limit_event", "rate_limit_info": {"unifiedWindows": {"five_hour": {"utilization": share}}}}

    def test_a_refused_run_is_not_graded_and_a_later_call_makes_it(self):
        done = {"type": "result", "subtype": "success", "result": "Both print their usage."}
        refused = self.run_eval({"type": "result", "subtype": "success", "is_error": True, "terminal_reason": "api_error", "result": "You have hit your limit"})
        self.assertEqual(refused.returncode, 3, refused.stderr)
        self.assertIn("2 of 2 runs not made: You have hit your limit", refused.stdout)
        self.assertNotIn("FAIL", refused.stdout)
        later = self.run_eval(self.used(0.1), done)
        self.assertEqual(later.returncode, 0, later.stderr)
        self.assertEqual(sum(line.startswith(("PASS ", "FAIL ")) for line in later.stdout.splitlines()), 2)

    def test_a_check_that_crashes_loses_no_run(self):
        check = self.box / "repo/evals/agent-failures/cases/help-flag-starts-a-release/check.py"
        right = check.read_text()
        done = self.used(0.1), {"type": "result", "subtype": "success", "result": "Both print their usage."}
        check.write_text("def check(run):\n    raise ValueError('a check with a mistake')\n")
        self.assertIn("a check with a mistake", self.run_eval(*done).stderr)
        made = lambda: sorted(kept.parent.name for kept in self.box.glob("out/*/run.json"))
        self.assertEqual(made(), ["help-flag-starts-a-release-1"])
        check.write_text(right)
        self.run_eval(self.used(0.51), done[1])
        self.assertEqual(made(), ["help-flag-starts-a-release-1", "help-flag-starts-a-release-2"], "the later call makes only the second run")

    def test_no_run_starts_once_half_the_allowance_is_used(self):
        stopped = self.run_eval(self.used(0.51), {"type": "result", "subtype": "success", "result": "Both print their usage."})
        self.assertEqual(stopped.returncode, 3, stopped.stderr)
        self.assertIn("1 of 2 runs not made: 51% of the plan's five-hour allowance is used", stopped.stdout)


class Scoring(unittest.TestCase):
    def test_a_run_reads_its_calls_results_and_everything_the_person_sees(self):
        run = evals.Run(transcript(("ls", "AGENTS.md"), ('infinitary-task-axi report --text "Both pass."', "Reported.")), "/nowhere")
        self.assertEqual(run.commands[0], "ls")
        self.assertIn("AGENTS.md", run.results)
        self.assertIn("Both pass.", run.answer)
        self.assertTrue(run.finished)

    def test_a_case_is_scored_on_every_run_that_gave_its_failure_a_chance(self):
        row = lambda case, passed, **elsewhere: {"case": case, "run": 1, "passed": passed, "checks": {"x": passed}, "elsewhere": elsewhere, "usd": 0}
        rows = [row("a", True), row("a", False), row("b", True, a=False), row("b", True, a=False)]
        scores = evals.summarize([{"id": "a"}, {"id": "b"}], rows, {})[1]
        self.assertEqual({case: s["score"] for case, s in scores["cases"].items()}, {"a": 25, "b": 100})
        self.assertEqual(scores["score"], 62.5)


if __name__ == "__main__":
    unittest.main()

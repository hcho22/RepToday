#!/usr/bin/env python3
"""Tests for ci-inputs.py: a Mac job runs when a file it reads changed, and only then.

Intent: the iOS jobs and the Coach job stop holding Macs for changes they do not read, without
letting through a change they do read. The app, Worker, Convex, Waitlist and release-script cases use file
names from merged changes. The iOS 26 job left pull requests to make CI faster, and must still test every app
change that reaches main.
"""

import importlib.util
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / 'ci-inputs.py'
IOS_26_WORKFLOW = SCRIPT.parent.parent / '.github' / 'workflows' / 'ios-26.yml'


class Repository:
    """A scratch git repository holding `files`, with one commit."""

    def __init__(self, files):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        self.git('init', '-q')
        self.write(files)
        self.commit()

    def git(self, *arguments):
        subprocess.run(['git', '-C', str(self.root), '-c', 'user.name=t', '-c', 'user.email=t@example.com',
                        '-c', 'commit.gpgsign=false', *arguments], check=True, stdout=subprocess.PIPE)

    def write(self, files):
        for name in files:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(f'{name} {path.exists()}\n')

    def commit(self):
        self.git('add', '-A')
        self.git('commit', '-qm', 'c')

    def run(self, *arguments):
        return subprocess.run(['python3', str(SCRIPT), *arguments], cwd=self.root, check=True,
                              stdout=subprocess.PIPE, text=True).stdout


class NeededJobsTests(unittest.TestCase):
    def assert_needed(self, changed, ios, coach):
        repository = Repository(['README.md'])
        self.addCleanup(repository.directory.cleanup)
        repository.write(changed)
        repository.commit()
        self.assertEqual(repository.run('needed', 'HEAD^1', 'HEAD'), f'ios={ios}\ncoach={coach}\n')

    def test_an_app_fix_needs_only_the_ios_jobs(self):
        self.assert_needed([
            'docs/implementation-log.md', 'docs/test-coverage.md',
            'ios/RepToday/RepToday/Services/Consistency/PhaseEvaluator.swift',
            'ios/RepToday/RepTodayTests/CountWordingTests.swift',
        ], ios='true', coach='false')

    def test_a_worker_dependency_update_needs_only_the_coach_job(self):
        self.assert_needed([
            'docs/coach-runtime-authentication.md', 'proxy/package-lock.json', 'proxy/package.json',
            'proxy/test/workerd-auth.mjs', 'tools/coach-tail-ready.cjs',
        ], ios='false', coach='true')

    def test_a_convex_fix_needs_no_mac(self):
        self.assert_needed([
            'artifacts/reports/coach-agent-m4/validation.md', 'convex/README.md', 'convex/entitlements.test.ts',
            'convex/entitlements.ts', 'docs/adr/0017-coach-agent-on-convex.md', 'docs/implementation-log.md',
        ], ios='false', coach='false')

    def test_a_waitlist_or_site_change_needs_no_mac(self):
        self.assert_needed(['gtm/03-site/variant-a.html', 'tools/waitlist/waitlist.py'], ios='false', coach='false')

    def test_a_release_script_change_needs_only_the_coach_job(self):
        self.assert_needed([
            'artifacts/reports/production-telemetry/validation.md', 'docs/test-coverage.md',
            'tools/rotate-production-telemetry-secret.sh', 'tools/test-rotate-production-telemetry-secret.sh',
        ], ios='false', coach='true')

    def test_the_word_list_the_app_and_the_worker_share_needs_every_mac_job(self):
        self.assert_needed(['proxy/coach-internal-words.json'], ios='true', coach='true')

    def test_a_change_to_the_workflow_needs_every_mac_job(self):
        self.assert_needed(['.github/workflows/ci.yml'], ios='true', coach='true')

    def test_a_file_moved_out_of_the_app_still_needs_the_ios_jobs(self):
        repository = Repository(['ios/RepToday/notes.md'])
        self.addCleanup(repository.directory.cleanup)
        repository.git('mv', 'ios/RepToday/notes.md', 'notes.md')
        repository.commit()
        self.assertEqual(repository.run('needed', 'HEAD^1', 'HEAD'), 'ios=true\ncoach=false\n')


class IOS26WorkflowTests(unittest.TestCase):
    def test_a_merge_that_changes_any_file_the_ios_jobs_read_starts_it(self):
        spec = importlib.util.spec_from_file_location('ci_inputs', SCRIPT)
        ci_inputs = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(ci_inputs)
        on_push = IOS_26_WORKFLOW.read_text().split('\n  pull_request:')[0]
        started_by = set(re.findall(r"^      - '(.+)'$", on_push, re.MULTILINE))

        read = {name + '**' if name.endswith('/') else name for name in ci_inputs.INPUTS['ios']}

        # Each workflow is started by a change to itself, not to the other.
        self.assertEqual(started_by, read - {'.github/workflows/ci.yml'} | {'.github/workflows/ios-26.yml'})


class KeptFilesTests(unittest.TestCase):
    def test_a_job_keeps_only_the_files_it_is_listed_as_reading(self):
        repository = Repository([
            'convex/coach.ts', 'docs/implementation-log.md', 'ios/RepToday/project.yml',
            'proxy/coach-internal-words.json', 'proxy/src/worker.js', 'tools/check-trainer-art.py',
            'tools/waitlist/waitlist.py',
        ])
        self.addCleanup(repository.directory.cleanup)

        repository.run('keep', 'ios')

        left = sorted(str(path.relative_to(repository.root)) for path in repository.root.rglob('*')
                      if path.is_file() and '.git' not in path.parts)
        self.assertEqual(left, [
            'ios/RepToday/project.yml', 'proxy/coach-internal-words.json', 'tools/check-trainer-art.py',
        ])


if __name__ == '__main__':
    unittest.main()

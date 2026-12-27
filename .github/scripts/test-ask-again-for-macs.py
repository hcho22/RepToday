#!/usr/bin/env python3
"""Tests for ask-again-for-macs.py.

Intent: CI gets faster. In 27 days, 31 of 133 pull request runs failed only because GitHub dropped a Mac job,
and each waited for somebody to ask again. The jobs below are GitHub's own answers for such runs, shortened to
the fields the script reads.
"""

import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('ask_again', Path(__file__).with_name('ask-again-for-macs.py'))
ask_again = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ask_again)

RAN = [{'name': 'Set up job', 'conclusion': 'success'}]


def job(name, conclusion, runner='GitHub Actions 1000010810', steps=RAN):
    return {'name': name, 'conclusion': conclusion, 'runner_name': runner, 'steps': steps}


DROPPED_IOS_26 = job('Keep a started simulator (iOS 26)', 'cancelled', '', [])
DROPPED_IOS_18 = job('iOS app (build + unit tests)', 'cancelled', '', [])
# Run 52135871174, second try.
ONLY_DROPPED = [DROPPED_IOS_26, job('Keep a started simulator (iOS 18)', 'success')]
# Run 51730169973, second try: a test failed on one Mac while the other was never found.
FAILED_AND_DROPPED = [job('iOS app (iOS 26)', 'failure'), DROPPED_IOS_18]
# Run 47117512176, second try: the job reached its time limit.
STOPPED_WHILE_RUNNING = [job('iOS app (build + unit tests)', 'cancelled'), job('Convex sink (typecheck + vitest)', 'success')]


def run(jobs, event='pull_request', branch='inf/faster', version='530c36a', conclusion='failure', attempt=1):
    return {'event': event, 'head_branch': branch, 'head_sha': version, 'conclusion': conclusion,
            'run_attempt': attempt, 'jobs': jobs}


class AskAgainTests(unittest.TestCase):
    def assert_asked(self, expected, *runs, open_versions=('530c36a',)):
        asked = ask_again.runs_to_ask_for(runs, set(open_versions), lambda one: one['jobs'])
        self.assertEqual([runs.index(one) for one in asked], expected)

    def test_a_run_with_only_a_dropped_job_is_asked_for_again(self):
        self.assert_asked([0], run(ONLY_DROPPED))

    def test_a_run_with_a_failed_test_waits_for_its_fix(self):
        self.assert_asked([], run(FAILED_AND_DROPPED))

    def test_a_job_stopped_at_its_time_limit_is_not_a_dropped_one(self):
        self.assert_asked([], run(STOPPED_WHILE_RUNNING))

    def test_an_older_version_or_a_merged_pull_request_takes_no_mac(self):
        self.assert_asked([1], run(ONLY_DROPPED, version='e3cc7b9'), run(ONLY_DROPPED))

    def test_only_the_newest_run_on_main_is_asked_for_again(self):
        self.assert_asked([0], run(ONLY_DROPPED, 'push', 'main', '8bab40d'), run(ONLY_DROPPED, 'push', 'main', '53ce9d9'))
        self.assert_asked([], run([], 'push', 'main', '5418dbd', 'success'), run(ONLY_DROPPED, 'push', 'main', '53ce9d9'))

    def test_it_gives_up_after_the_sixth_try(self):
        self.assert_asked([0], run(ONLY_DROPPED, attempt=5), run(ONLY_DROPPED, attempt=6))


if __name__ == '__main__':
    unittest.main()

#!/usr/bin/env python3
"""Asks GitHub again for the jobs it dropped because it had no free Mac.

GitHub drops a job it finds no Mac for after 15 minutes to three and a half hours. The run then fails
although nothing in the change did, and stays failed until somebody asks again.

A run is asked for again only while a dropped job is all that is wrong with it and its result still matters:
an open pull request's current version, or a branch's newest run of that workflow.

usage: ask-again-for-macs.py [--dry-run] WORKFLOW_FILE...
"""

import json
import os
import subprocess
import sys

# The first try and five more. The longest shortage seen dropped one job four times in a row.
MOST_ATTEMPTS = 6


def was_dropped(job):
    """A job that reached its time limit ends as cancelled too, but that one had a Mac and ran steps."""
    return job['conclusion'] == 'cancelled' and not job['runner_name'] and not job['steps']


def only_dropped(jobs):
    troubled = [job for job in jobs if job['conclusion'] not in ('success', 'skipped')]
    return bool(troubled) and all(was_dropped(job) for job in troubled)


def runs_to_ask_for(runs, open_versions, jobs_of):
    """`runs` are one workflow's, newest first; `open_versions` the head commits of the open pull requests."""
    seen_branches = set()
    asked = []
    for run in runs:
        if run['event'] == 'pull_request':
            matters = run['head_sha'] in open_versions
        else:
            matters = run['head_branch'] not in seen_branches
            seen_branches.add(run['head_branch'])
        if (matters and run['conclusion'] == 'failure' and run['run_attempt'] < MOST_ATTEMPTS
                and only_dropped(jobs_of(run))):
            asked.append(run)
    return asked


def github(path, *options):
    answer = subprocess.run(['gh', 'api', f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}", *options],
                            check=True, stdout=subprocess.PIPE).stdout
    return json.loads(answer or 'null')


def main(arguments):
    dry_run = '--dry-run' in arguments
    workflows = [name for name in arguments if name != '--dry-run']
    if not workflows:
        sys.exit(__doc__)
    open_versions = {pull['head']['sha'] for pull in github('pulls?state=open&per_page=100')}
    for workflow in workflows:
        runs = github(f'actions/workflows/{workflow}/runs?per_page=50')['workflow_runs']
        asked = runs_to_ask_for(runs, open_versions,
                                lambda run: github(f"actions/runs/{run['id']}/jobs?per_page=100")['jobs'])
        for run in asked:
            if not dry_run:
                github(f"actions/runs/{run['id']}/rerun-failed-jobs", '--method', 'POST')
        names = ', '.join(f"{run['html_url']} (try {run['run_attempt'] + 1})" for run in asked)
        print(f"{workflow}: {'would ask' if dry_run else 'asked'} again for {names or 'nothing'}")


if __name__ == '__main__':
    main(sys.argv[1:])

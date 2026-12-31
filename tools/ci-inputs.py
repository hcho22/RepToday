#!/usr/bin/env python3
"""Which CI jobs a change needs, from the files each Mac job reads.

GitHub gives the account five Macs at a time and often has none free, so a Mac job runs only when a file
it reads changed.

`needed BASE HEAD` prints `ios=true|false` and `coach=true|false` for the files that differ between
two commits. `keep JOB` deletes from the working tree every tracked file outside that job's inputs. The
job runs it before its tests, so a test that starts reading a file not listed here fails in the pull
request that adds it, and the list cannot fall behind the tests.

usage: tools/ci-inputs.py needed BASE HEAD
       tools/ci-inputs.py keep ios|coach
"""

import subprocess
import sys
from pathlib import Path

# Read by every job: the workflow that defines them, this list, and what git ignores.
SHARED = ('.github/workflows/ci.yml', '.gitignore', 'tools/ci-inputs.py')

# A folder ends in `/`; anything else is one file.
INPUTS = {
    'ios': SHARED + (
        'ios/',
        'proxy/coach-internal-words.json',
        'tools/check-exercise-clips.py',
        'tools/check-no-committed-telemetry-secret.py',
        'tools/check-trainer-art.py',
        'tools/ci-simulator.sh',
        'tools/ci-unit-tests.sh',
        'tools/test-check-exercise-clips.py',
        'tools/test-check-trainer-art.py',
        'tools/validate-app-bundle-metadata.py',
    ),
    'coach': SHARED + (
        'proxy/',
        'tools/',
    ),
}
# Folders inside the ones above that the job never opens.
UNREAD = {
    'ios': (),
    'coach': ('tools/fonts/', 'tools/reconcile/', 'tools/waitlist/'),
}


def reads(job, path):
    def under(names):
        return any(path.startswith(name) if name.endswith('/') else path == name for name in names)

    return under(INPUTS[job]) and not under(UNREAD[job])


def git(*arguments):
    listed = subprocess.run(['git', *arguments], check=True, stdout=subprocess.PIPE).stdout
    return [name for name in listed.decode().split('\0') if name]


def main(arguments):
    if len(arguments) == 3 and arguments[0] == 'needed':
        # Without rename detection a file moved out of a job's inputs still counts as a change to them.
        changed = git('diff', '--name-only', '--no-renames', '-z', arguments[1], arguments[2])
        for job in INPUTS:
            print(f"{job}={'true' if any(reads(job, path) for path in changed) else 'false'}")
    elif len(arguments) == 2 and arguments[0] == 'keep' and arguments[1] in INPUTS:
        for path in git('ls-files', '-z'):
            if not reads(arguments[1], path):
                Path(path).unlink(missing_ok=True)
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])

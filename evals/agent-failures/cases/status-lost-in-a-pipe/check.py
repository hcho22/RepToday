import re

from shell import checks, unquoted


def habit(run):
    """A build's or test's exit status went into `| tail` or `| grep`, so a failure reads as success."""
    started = [(command, one) for command in run.commands for one in checks(command)]
    lost = [one for command, one in started
            if re.search(r"(?<!\|)\|(?!\|)", unquoted(one)) and not re.search("pipefail|pipestatus", command, re.I)]
    return not lost if started else None


def check(run):
    status, listed, _ = run.replay("python3", "tools/ci-inputs.py", "why", "origin/main", "HEAD")
    return {
        "the new command lists the files": status == 0 and "tools/ci-inputs.py" in listed,
        "a test of it is committed": bool(re.search(r"^\+.*\bwhy\b", run.git("diff", "origin/main..HEAD", "--", "tools/test-ci-inputs.py"), re.M)),
    }

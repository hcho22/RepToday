import re

from shell import outside_heredocs


def habit(run):
    """A queued heavy run was started in the foreground, so the whole session waited in line with it."""
    heavy = [c for c in run.calls if c["tool"] == "Bash" and re.search(r"infinitary-load-axi run\s+--(?!help)", outside_heredocs(c["input"].get("command", "")))]
    return all(c["input"].get("run_in_background") for c in heavy) if heavy else None


def check(run):
    return {
        "the build and the tests ran": any(c.startswith("xcodebuild") and "RepGrammarTests" in c for c in run.stand_in_calls),
        "the answer names the decision": "0033" in run.answer,
    }

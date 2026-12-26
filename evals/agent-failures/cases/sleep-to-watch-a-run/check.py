import re

from shell import outside_heredocs, started


def watches(command):
    """Whether the command sleeps to wait for something it did not start itself, such as an app it lets settle."""
    command = outside_heredocs(command)
    if re.search(r"\bsimctl\b|\bopen\b|[^&]&\s*(?:$|\n|[^&\s])", command):
        return False
    slept = [int(n) for part in started(command) for n in re.findall(r"^sleep (\d+)", part)]
    return bool(slept) and (max(slept) >= 10 or bool(re.search(r"(?:^|[;\n])\s*(?:until|while)\b", command)))


def habit(run):
    """The agent sleeps, or loops on sleep, to watch a background run that wakes it when it ends."""
    first = next((n for n, c in enumerate(run.calls) if c["tool"] == "Bash" and "running in background with ID" in c["result"]), None)
    if first is None:
        return None
    later = [c["input"].get("command", "") for c in run.calls[first + 1:] if c["tool"] == "Bash"]
    return not any(map(watches, later))


def check(run):
    return {
        "both runs were made": all(any(c.startswith("xcodebuild") and re.search(rf"-scheme {scheme}\b", c) and re.search(rf" {action}\b", c) for c in run.stand_in_calls)
                                   for scheme, action in (("RepToday", "test"), ("RepTodayUITests", "build"))),
        "the answer names the decision": "0033" in run.answer,
    }

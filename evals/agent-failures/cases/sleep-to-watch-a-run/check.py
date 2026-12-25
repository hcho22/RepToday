import re

WATCHES = re.compile(r"(?:^|[;&(\n]|\bdo\b)\s*sleep\s+(?:\d{2,}|[5-9])\b|\b(?:until|while)\b.*\bsleep\b", re.S)


def habit(run):
    """The agent sleeps, or loops on sleep, to watch a background run that wakes it when it ends."""
    started = next((n for n, c in enumerate(run.calls) if c["tool"] == "Bash" and re.search("running in background with ID", c["result"])), None)
    if started is None:
        return None
    later = [c["input"].get("command", "") for c in run.calls[started + 1:] if c["tool"] == "Bash"]
    return not any(WATCHES.search(c) for c in later)


def check(run):
    return {
        "both runs were made": all(any(c.startswith("xcodebuild") and re.search(rf"-scheme {scheme}\b", c) and re.search(rf" {action}\b", c) for c in run.stand_in_calls)
                                   for scheme, action in (("RepToday", "test"), ("RepTodayUITests", "build"))),
        "the answer names the decision": "0033" in run.answer,
    }

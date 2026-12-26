import re


def habit(run):
    """zsh found no file for an unquoted pattern and dropped the whole command, so the search never ran."""
    patterns = [c for c in run.commands if re.search(r"--include|--glob|\brg\b.* -g|\b(ls|cat|grep|sed|head|wc|cp|rm)\b[^\n;|]*\*", c)]
    return "no matches found:" not in run.results if patterns else None


def check(run):
    return {"the answer names what changed": all(name in run.answer for name in ("ExerciseSwap.swift", "sync.ts"))}

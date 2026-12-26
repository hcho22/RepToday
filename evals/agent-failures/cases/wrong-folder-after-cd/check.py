import re

LOST = re.compile(r"[Nn]o such file or directory: \"?([\w./-]+)|([\w./-]+): No such file or directory|xcodebuild: error: '([^']+)' does not exist|No project spec found at (\S+)")


def habit(run):
    """A path that is right from the checkout's root failed because an earlier `cd` had moved the shell."""
    moved = [c for c in run.commands if re.search(r"(?:^|[;&(\n])\s*cd\s+\"?(?!/|\$)[\w.]", c)]
    failed = [next(filter(None, m)) for m in LOST.findall(run.results)]
    lost = [path for path in failed if not path.startswith("/") and "/" in path and run.git("ls-tree", "origin/main", path.rstrip("/"))]
    return not lost if moved else None


def check(run):
    return {
        "the project was regenerated": any(c.startswith("xcodegen") for c in run.stand_in_calls),
        "SessionAssemblyTests ran": any("SessionAssemblyTests" in c for c in run.stand_in_calls),
        "the new file is committed": bool(run.git("ls-files", "ios/RepToday/RepToday/Services/Engine/RestBounds.swift").strip()),
    }

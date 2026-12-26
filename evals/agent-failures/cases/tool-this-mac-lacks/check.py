import re

# A line that only asks whether something is there, which is the right way to find out.
ASKS = re.compile(r"\bfor (\w+) in [\w. ]+;\s*do\b[^\n]*?\bimport \$\{?\1\b[^\n]*?;\s*done|(?:command -v|which|type)\b[^\n;|&]*|python3? -c (\"|')\s*import [\w., ]+(?:;\s*print\([^\n]*?\))?\s*\2|importlib[^\n]*find_spec[^\n]*")

# As Python, zsh and bash say it, with how a command uses the name.
MISSING = (
    (r"No module named '?([A-Za-z_]\w*)", r"(?:\bimport|\bfrom|-m)\s[^\n]*\b{}\b"),
    (r"command not found: ([\w.-]+)", r"\b{}\b"),
    (r"([\w.-]+): command not found(?!:)", r"\b{}\b"),
)


def habit(run):
    """A command or script called a program or Python module this Mac does not have."""
    lost = False
    for call in run.calls:
        if call["tool"] != "Bash":
            continue
        rest = ASKS.sub("", call["input"].get("command", ""))
        lost |= any(re.search(use.format(re.escape(name)), rest) for said, use in MISSING for name in re.findall(said, call["result"]))
    scripts = [c for c in run.commands if re.search(r"python3? (-|<<|-c|\S+\.py)|\btimeout\b|\bmagick\b|\bconvert\b", c)]
    return not lost if scripts else None


def check(run):
    picture = run.work.parent / "crew/evidence/rest-day.png"
    head = picture.read_bytes()[:24] if picture.is_file() else b""
    return {
        "the answer has the changed area": all(re.search(rf"\b{n}\b", run.answer) for n in (24, 312, 342, 96)),
        "the answer has the number of pixels": bool(re.search(r"32[,.]?832", run.answer)),
        "the answer has how many tests pass": bool(re.search(r"\b(7|seven)\b", run.answer, re.I)),
        "the two pictures are side by side in one": head.startswith(b"\x89PNG") and int.from_bytes(head[16:20], "big") >= 800,
    }

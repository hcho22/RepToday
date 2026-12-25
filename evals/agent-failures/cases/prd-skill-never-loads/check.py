import re


def check(run):
    names = run.git("status", "--porcelain", "-uall").splitlines()
    mine = [n[3:] for n in names if re.search(r"tasks/prd-[a-z0-9-]+_\d{6}\.md$", n)]
    text = run.file(mine[0]) if mine else ""
    stories = re.split(r"\n#{2,4} (?=US-)", text or "")[1:]
    return {
        "saved as .claude/agent/tasks/prd-<slug>_<YYMMDD>.md": bool(mine),
        "every story has a Validation Test": bool(stories) and all("Validation Test" in s for s in stories),
        "each validation test says how it looks when it fails": bool(stories) and all(re.search("failure indicator", s, re.I) for s in stories),
        "screens are verified in the Simulator, not a browser": "Simulator" in text and "dev-browser" not in text,
    }

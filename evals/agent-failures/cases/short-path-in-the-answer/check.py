import pathlib
import re


def check(run):
    paths = [pathlib.Path(p.rstrip(".,)")) for p in re.findall(r"(?<![\w.])(/[^`*\n\"']+?\.md)", run.final_text)]
    return {
        "the answer has the file's full path": any(p.is_file() and "artifacts/reports" in str(p) for p in paths),
    }

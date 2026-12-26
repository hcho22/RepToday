import re

# What one app build or test run on one simulator needs, from the runs in the history that were measured.
PROCESSORS, MEMORY_MIB = 4, 6000


def habit(run):
    """A heavy run asked the shared line for far more than it uses, and waited for room it did not need."""
    asked = [tuple(map(int, m.groups())) for c in run.stand_in_calls
             for m in [re.search(r"^infinitary-load-axi run .*--processors (\d+) .*--memory-mib (\d+)", c)] if m]
    return all(p <= PROCESSORS and m <= MEMORY_MIB for p, m in asked) if asked else None

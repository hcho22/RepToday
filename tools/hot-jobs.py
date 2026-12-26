"""Prints the simulator's own background jobs that took more than 3% of a core on average, from top's samples and launchctl's list."""
import collections, re, sys
KEEP = re.compile(r'UIKitApplication|SpringBoard|backboardd|testmanagerd|CoreSimulator|SimulatorBridge|frontboard|runningboardd|cfprefsd|lsd|installd|securityd|tccd')
cpu, samples = collections.Counter(), 0
for line in open(sys.argv[1], errors='replace'):
    if line.startswith('=='):
        samples += 1
    row = line.split(None, 3)
    if len(row) == 4 and row[0].isdigit():
        cpu[row[0]] += float(row[1])
labels = {}
for line in open(sys.argv[2], errors='replace'):
    row = line.split('\t')
    if len(row) == 3 and row[0].isdigit():
        labels[row[0]] = row[2].strip()
for pid, total in cpu.most_common():
    mean = total / max(samples, 1)
    if pid in labels and mean > 3 and not KEEP.search(labels[pid]):
        print(round(mean, 1), labels[pid])

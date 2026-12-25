"""Summarize only test-controlled AppKit receipts from evaluate-editor.sh."""
from collections import defaultdict
import math
import sys

labels = ("Sample", "Buffer", "ASR", "Cleanup", "Ready", "Insert", "Verified", "Memory")
samples = defaultdict(list)
for line in sys.stdin:
    if not line.startswith("RECEIPT "):
        continue
    _, name, *numbers = line.split()
    assert len(numbers) == len(labels)
    data = [float(n) for n in numbers]
    assert all(map(math.isfinite, data)) and all(n >= 0 for n in data[2:])
    assert abs(data[4] + data[5] - data[6]) < .001
    samples[name].append(data)
if not samples:
    raise SystemExit("No valid editor receipts")
for name, values in samples.items():
    print(f"{name} n={len(values)} (median / p95 / max, ms except RSS)")
    for key, col in zip(labels, zip(*values)):
        series = sorted(t for t in col if t >= 0)
        if series:
            median, tail = [series[math.ceil(len(series) * q) - 1] for q in (.5, .95)]
            print(f"{key} {median:.3f} / {tail:.3f} / {max(series):.3f}")


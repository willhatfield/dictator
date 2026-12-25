"""Report the median and observed range across four passes of each build."""
from pathlib import Path
import re
import statistics
import sys

runs = Path(sys.argv[1]).read_text().split("Run ")[1:]
for label, legacy in (("original", ".bench/next/base"), ("candidate", ".build/release")):
    data = {}
    for run in runs:
        heading, *lines = run.splitlines()
        if heading.split()[-1] not in (label, legacy):
            continue
        for line in lines:
            values = [float(item) for item in re.findall(r'\d+\.\d+', line)]
            if '.wav ' in line:
                key = line.split()[0] + ' batch/cleanup/tail'
                values = values[1:4]
            elif 'load+warm' in line:
                key = 'Startup ms/idle MiB'
            elif line.startswith('Sampled'):
                key = 'Peak MiB'
            elif line.startswith('Idle worker'):
                key = 'Idle MiB/CPU'
            elif 'words ·' in line:
                key = line.split()[0] + ' p50/p95/max'
            else:
                continue
            data.setdefault(key, []).append(values)
    if len(data) != 10 or any(len(row) != 4 for row in data.values()):
        raise SystemExit(f"Incomplete measurements for {label}")
    print(label)
    for name, trials in data.items():
        print(name, ' '.join(f'{statistics.median(col):.3f} [{min(col):.2f}-{max(col):.2f}]'
                            for col in zip(*trials)))

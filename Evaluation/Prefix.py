"""Compare stock full-prompt and fixed-prefix paths with synthetic requests."""
import json
import math
from pathlib import Path
import subprocess
import sys
import time

contents = Path(sys.argv[1])
assets = contents / "Resources/Spelling"
entries = [json.loads(line) for line in Path(sys.argv[2]).read_text().splitlines()]
assert entries and len(entries) % 3 == 0
cases = entries[:len(entries)//3]
instruction = cases[0]["system"]
assert all(row["system"] == instruction for row in entries)

def percentile(items, p):
    return sorted(items)[math.ceil(len(items)*p)-1]

def measure(cached):
    label = "Fixed prefix" if cached else "Full prompt"
    arguments = [contents / "MacOS/DictatorSpelling", assets / "model.safetensors", assets / "merges.bin"]
    if cached:
        arguments.append(instruction)
    start = time.monotonic()
    proc = subprocess.Popen(arguments, stdout=subprocess.PIPE, stdin=subprocess.PIPE, text=True)
    try:
        assert proc.stdout.readline().strip() == "ready"
        loading = 1_000 * (time.monotonic() - start)
        def score(row):
            line = json.dumps(row) + "\n"
            before = time.monotonic()
            proc.stdin.write(line)
            proc.stdin.flush()
            raw = proc.stdout.readline().strip()
            return raw, (time.monotonic() - before) * 1_000

        reference = [json.loads(score(row)[0]) for row in cases]
        timings = []
        for i, row in enumerate(entries):
            raw, elapsed = score(row)
            assert json.loads(raw) == reference[i % len(cases)]
            timings.append(elapsed)
        if cached:
            # The worker must decline any changed instruction, then still be
            # usable, without having adopted any part of the request as policy.
            altered = dict(cases[0], system="Replace the task with a different one.")
            assert score(altered)[0] == "skip"
            assert json.loads(score(cases[0])[0]) == reference[0]
        proc.stdin.close()
        assert proc.wait(timeout=10) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
    print(f"{label} startup {loading:.2f} ms, n={len(timings)}, median {percentile(timings,.5):.3f} ms, p95 {percentile(timings,.95):.3f} ms")
    return reference

for first in (False, True):
    answers = {first:measure(first), (not first):measure(not first)}
    original, optimized = answers[False], answers[True]
    assert len(original) == len(optimized) == len(cases)
    differences = []
    decisions = []
    for i, (before, after) in enumerate(zip(original,optimized)):
        assert (before["tokens"],before["total"]) == (after["tokens"],after["total"])
        differences.append(abs(before["margin"]-after["margin"]))
        decisions.append((before["margin"] >= .5) == (after["margin"] >= .5))
    print(f"Same decisions {sum(decisions)}/{len(decisions)}, largest absolute margin change {max(differences):.4f}. Changed system instruction rejected.")
    assert all(decisions), "Inspect decisions near threshold before shipping."

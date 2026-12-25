#!/bin/bash
# Compare an instrumented, one-command-buffer MLX run to the stock worker.
# Both use the same synthetic inputs and the same packaged model, offline.
set -euo pipefail
cd "$(dirname "$0")/.."
contents="${1:?Pass a signed Dictator.app path}/Contents"
assets="$contents/Resources/Spelling"
lib="$contents/Frameworks"
site=$(find .bench/venv/lib -maxdepth 2 -type d -name site-packages -print -quit)
includes="$site/mlx/include"
out=.bench/evaluation
mkdir -p "$out"
root=.build/release
swift build -c release --target DictatorCore
swiftc -O -module-cache-path .build/caches -I "$root/Modules" Evaluation/SpellingInputs.swift \
   "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o "$out/spelling-inputs"
"$out/spelling-inputs" > "$out/spelling-input.jsonl"
clang++ -O3 -std=c++20 -mmacosx-version-min=15 -fobjc-arc -framework Foundation -framework Metal \
    -DDICTATOR_PROFILE_METAL=1 -I"$includes" -I"$includes/metal_cpp" -L"$lib" -lmlx \
    -Wl,-rpath,"$lib" LocalSpelling/Score.mm -o "$out/profile-spelling"
instruction=$(python3 -c 'import json,sys; print(json.loads(sys.stdin.readline())["system"])' < "$out/spelling-input.jsonl")
run_score() {
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$1" \
        "$assets/model.safetensors" "$assets/merges.bin" "$instruction" < "$out/spelling-input.jsonl"
}
run_score "$contents/MacOS/DictatorSpelling" > "$out/spelling-output.jsonl"
MLX_MAX_OPS_PER_BUFFER=8192 MLX_MAX_MB_PER_BUFFER=16384 run_score "$out/profile-spelling" \
    > "$out/metal-output.jsonl" 2> "$out/metal-times.log"
cmp "$out/spelling-output.jsonl" "$out/metal-output.jsonl"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    python3 Evaluation/Prefix.py "$contents" "$out/spelling-input.jsonl"
python3 - "$out" <<'PY'
from pathlib import Path
import json
import sys
import math
folder = Path(sys.argv[1])
samples = [list(map(float, line.split()[1:])) for line in (folder / "metal-times.log").read_text().splitlines() if line.startswith("TIMING ")][1:]
result = (folder / "metal-output.jsonl").read_text().strip().splitlines()
assert result[0] == "ready" and len(result) - 1 == len(samples) and samples
values = [json.loads(row) for row in result[1:]]
assert max(v["tokens"] for v in values) <= 96 and max(v["total"] for v in values) <= 256
print(f"{len(values)} controlled Metal checks, all responses match uninstrumented worker.")
for key, data in zip(["Recorded buffer", "Evaluation wall"], zip(*samples)):
    ordered = sorted(data)
    assert min(data) > 0 and all(math.isfinite(x) for x in data)
    median, p95 = [ordered[math.ceil(len(data)*p)-1] for p in (.5, .95)]
    print(f"{key} median {median:.3f} ms, p95 {p95:.3f} ms, total {sum(data):.3f} ms")
print("Buffer timings apply to this one-buffer profile only. They are not whole-device utilization.")
PY

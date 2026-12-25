#!/bin/bash
# Prepare the models, release binaries and public fixtures first. All inference
# (including the independently spawned worker) runs under a network denial.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench
[[ -x /usr/bin/sandbox-exec && -x .build/release/DictatorBench && -x .build/release/DictatorASR ]] ||
    { echo "Requires macOS sandbox-exec and the release binaries. Run ./benchmark.sh first." >&2; exit 1; }
[[ -s .bench/fixtures/long.wav && -s .bench/noise/1-61212-A-32.wav && -s .bench/public-words/comma.wav ]] ||
    { echo "Run ./benchmark.sh, Scripts/noise-fixtures.sh and Scripts/command-fixtures.sh first." >&2; exit 1; }

run_benchmark() {
    local name=$1
    local file=".bench/verified-${name}.log"
    shift
    printf '\n== %s ==\n' "$name"
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        .build/release/DictatorBench "$@" > "$file" 2>&1 || { cat "$file"; exit 1; }
    grep -E 's \||Word errors|errors raw|median|Voice detector|Parakeet v3|Extended|recovery passed|Simulated|noises|Idle worker|Sampled peak|Cut |Gain |Commands|Aliases' "$file"
}

run_benchmark writing --writing
run_benchmark recognition .bench/fixtures --recovery-test
run_benchmark quiet .bench/fixtures --quiet
run_benchmark levels .bench/fixtures --levels
run_benchmark preview .bench/fixtures --preview
run_benchmark extended .bench/fixtures --extended
run_benchmark long-preview .bench/fixtures --extended --preview
run_benchmark onset .bench/fixtures --onset
run_benchmark commands .bench/public-words --commands --levels
run_benchmark noise .bench/noise --noise --levels
run_benchmark mixed .bench/noise --speech-in-noise
run_benchmark compact .bench/fixtures --int4
echo "Full output is in .bench/verified-*.log."

#!/bin/bash
# Alternate the two releases on the same public material and CPU.
set -euo pipefail
if [[ $# != 1 || ! -x "$1/DictatorBench" || ! -x "$1/DictatorASR" ]]; then
    echo "Usage: Scripts/evaluate-paired.sh /path/to/2.0.1/release-binaries" >&2
    exit 2
fi
baseline=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
mkdir -p .bench/evaluation
[[ -s .bench/fixtures/long.wav ]] || { echo "Missing public speech fixtures." >&2; exit 1; }
for name in DictatorASR DictatorBench; do
    swift build -c release --product "$name" --jobs 4
done
run_arm() {
    echo "Run $pass $1"
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$2/DictatorBench" .bench/fixtures
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$2/DictatorBench" --writing
}
for pass in 1 2 3 4; do
    case "$pass" in
      1|3) run_arm original "$baseline"; run_arm candidate .build/release ;;
      2|4) run_arm candidate .build/release; run_arm original "$baseline" ;;
    esac
done | tee .bench/evaluation/paired.log
python3 Evaluation/SummarizePair.py .bench/evaluation/paired.log

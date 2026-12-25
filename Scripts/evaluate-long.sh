#!/bin/bash
# Compare the same 340 s fixture with both release pairs on the same host.
# Preserve each sample because available memory can vary between launches.
set -euo pipefail
if [[ $# != 1 || ! -x "$1/DictatorBench" || ! -x "$1/DictatorASR" ]]; then
    echo "Usage: Scripts/evaluate-long.sh /path/to/2.0.1/release-binaries" >&2
    exit 2
fi
baseline=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
candidate=.build/release
[[ -x "$candidate/DictatorBench" && -x "$candidate/DictatorASR" &&
   -s .bench/fixtures/long.wav && -s .bench/fixtures/long.txt && -x /usr/bin/sandbox-exec ]] ||
    { echo "Prepare both release products and public fixtures first." >&2; exit 1; }
mkdir -p .bench/evaluation
compare_clip() {
    local label=$1 directory=$2
    shift 2
    echo "Pass $pass $label $mode"
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        "$directory/DictatorBench" .bench/fixtures --extended "$@"
}
for pass in 1 2; do
    for mode in normal frequent; do
        set --
        if [[ "$mode" == frequent ]]; then set -- --preview; fi
        if [[ $pass == 1 ]]; then
            compare_clip original "$baseline" "$@"
            compare_clip candidate "$candidate" "$@"
        else
            compare_clip candidate "$candidate" "$@"
            compare_clip original "$baseline" "$@"
        fi
    done
done | tee .bench/evaluation/long-paired.log

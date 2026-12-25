#!/bin/bash
# Measure the optional score on public speech with the packaged workers.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || ! -d "$1/Contents" ]]; then
    echo "Usage: Scripts/evaluate-cost.sh /path/to/Dictator.app [trials]" >&2
    exit 2
fi
app=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
codesign --verify --deep --strict "$app"
source=Sources/Dictator
mkdir -p .bench/evaluation
root=.build/release
swift build -c release --target DictatorCore --jobs 4
swiftc -O -parse-as-library -module-cache-path .build/caches -I "$root/Modules" \
    Evaluation/ScoringCost.swift "$source"/{Recording,Pipeline,Preferences,ImprovementCenter}.swift \
    "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o .bench/evaluation/scoring-cost
exec /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    .bench/evaluation/scoring-cost "$app" "${2:-32}"

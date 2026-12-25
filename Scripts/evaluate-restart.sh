#!/bin/bash
# Rebuild with the real app's non-UI code. Share only a fresh on-disk ledger.
set -euo pipefail
if [[ $# != 1 || ! -d "$1/Contents" ]]; then
    echo "Usage: Scripts/evaluate-restart.sh /path/to/Dictator.app" >&2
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
    Evaluation/Restart.swift "$source"/{Recording,Pipeline,Preferences,ImprovementCenter}.swift \
    "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o .bench/evaluation/restart
scratch=$(mktemp -d "${TMPDIR:-/private/tmp}/Dictator-restart.XXXXXXXX")
for phase in teach challenge verify; do
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        .bench/evaluation/restart "$phase" "$scratch" "$app"
done
echo "Completed three independent processes with one isolated learning file."

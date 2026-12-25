#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench/evaluation
root=.build/release
swift build -c release --target DictatorCore
swiftc -O -g -module-cache-path .build/caches -I "$root/Modules" \
    Evaluation/Learning.swift "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o .bench/evaluation/learning
exec .bench/evaluation/learning "$@"

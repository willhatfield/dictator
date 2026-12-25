#!/bin/bash
# Construct and test previously unseen literal spellings. No app or audio.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench/evaluation
root=.build/release
swift build -c release --target DictatorCore --jobs 4
swiftc -O -module-cache-path .build/caches -I "$root/Modules" \
  Evaluation/Novel.swift "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o .bench/evaluation/novel
exec /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' .bench/evaluation/novel

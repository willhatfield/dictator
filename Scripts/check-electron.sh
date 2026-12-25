#!/bin/bash
# Optional, interactive development check only. No app dependencies or installation.
set -euo pipefail
cd "$(dirname "$0")/.."
testdir=.bench/electron-test
mkdir -p "$testdir"
archive=electron-v45.8.2-darwin-arm64.zip
sha=4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e
[[ -x .build/release/DictatorASR && -s .bench/fixtures/short.wav ]] ||
    { echo "Run ./benchmark.sh first." >&2; exit 1; }
if [[ ! -s "$testdir/$archive" ]]; then
    curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 --max-time 180 \
        "https://github.com/electron/electron/releases/download/v45.8.2/$archive" -o "$testdir/$archive"
fi
echo "$sha  $testdir/$archive" | shasum -a 256 --check
if [[ ! -x "$testdir/runtime/Electron.app/Contents/MacOS/Electron" ]]; then
    ditto -x -k "$testdir/$archive" "$testdir/runtime"
fi
swift build -c release --product DictatorBench
swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 -I .build/release/Modules \
    Sources/Dictator/{Preferences,Pipeline,Recording}.swift Scripts/EditorCheck/Probe.swift \
    .build/release/{DictatorCore,LocalProtocol}.build/*.swift.o -o "$testdir/probe"
echo "Use the local test window only. Quit Electron to end the check."
exec "$testdir/probe"

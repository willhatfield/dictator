#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Scripts/models.sh
swift build -c release --product DictatorASR
swift build -c release --product DictatorBench
python3 Scripts/fixtures.py
exec .build/release/DictatorBench "${FIXTURES:-.bench/fixtures}" "$@"

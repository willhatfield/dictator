#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for name in Qwen3-{0.6,1.7,4}B-4bit; do
  /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    .bench/venv/bin/python -u Comparison/evaluate_learning.py "$name" "$@"
done

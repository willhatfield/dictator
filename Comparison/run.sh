#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [[ ! -x .bench/venv/bin/python ]]; then
  "${PYTHON:-python3}" -m venv .bench/venv
fi
swift package resolve
.bench/venv/bin/python -m pip install mlx-whisper==0.4.3 mlx-lm==0.32.2 mlx==0.33.0
.bench/venv/bin/python Comparison/download.py
python3 Scripts/fixtures.py
for model in whisper Qwen3-{0.6,1.7,4}B-4bit Qwen2.5-0.5B-Instruct-4bit; do
  .bench/venv/bin/python -u Comparison/compare.py "$model"
done
swift run --package-path Comparison -c release KitBench .bench
swift run --package-path Comparison -c release KitBench .bench --gpu

#!/bin/bash
# Optional evaluation only. Clips are from ESC-50 by Karol J. Piczak.
# Dataset metadata and credits at https://github.com/karolpiczak/ESC-50
# Six nonmusical categories, first three examples of each in metadata order.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench/esc50 .bench/noise
base=https://raw.githubusercontent.com/karolpiczak/ESC-50/master/audio
while read -r expected name; do
    [[ "$name" =~ ^[1-5]-[0-9]+-[A-Z]-[0-9]+\.wav$ ]] || exit 1
    file=".bench/esc50/$name"
    if [[ ! -f "$file" ]]; then
        curl --proto '=https' --retry 3 --fail --silent --show-error --location "$base/$name" -o "$file.part"
        echo "$expected  $file.part" | shasum -a 256 --check
        mv "$file.part" "$file"
    fi
    echo "$expected  $file" | shasum -a 256 --check
    afconvert -f WAVE -d LEI16@16000 -c 1 "$file" ".bench/noise/$name"
done < Scripts/noise.lock

#!/bin/bash
# Optional, public test speech. Source and licensing for each recording at
# https://commons.wikimedia.org/wiki/File:En-us-<word>.ogg
# See Scripts/PRONUNCIATIONS.md. These command samples are never bundled in Dictator.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to convert the optional Ogg word fixtures." >&2; exit 1; }
mkdir -p .bench/public-words
base=https://upload.wikimedia.org/wikipedia/commons
while read -r expected source; do
    [[ "$expected" =~ ^[a-f0-9]{64}$ && "$source" =~ ^[a-f0-9]/[a-f0-9]{2}/En-us-([a-z]+)\.ogg$ ]] || exit 1
    word=${BASH_REMATCH[1]}
    file=".bench/public-words/${source##*/}"
    if [[ ! -s "$file" ]]; then
        curl --proto '=https' --retry 4 --retry-delay 15 --max-time 30 --fail --silent --show-error \
            "$base/$source" -o "$file.part"
        echo "$expected  $file.part" | shasum -a 256 --check
        mv "$file.part" "$file"
    fi
    echo "$expected  $file" | shasum -a 256 --check
    ffmpeg -nostdin -loglevel error -y -i "$file" -ac 1 -ar 16000 -c:a pcm_s16le ".bench/public-words/$word.wav"
done < Scripts/commands.lock

#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
support="${HOME}/Library/Application Support/Dictator"

check() {
  [[ -f "$1" ]] || return 1
  if [[ ${#expected} == 64 ]]; then
    [[ $(shasum -a 256 "$1" | cut -d' ' -f1) == "$expected" ]]
  else
    [[ $(git hash-object "$1") == "$expected" ]]
  fi
}

install_models() {
  local manifest="$1" project="$2" dir="$support/$3" version expected file
  read -r version < "$manifest" || return 1
  while read -r expected file; do
    [[ -n "$file" ]] || continue
    if ! check "$dir/$file"; then
      mkdir -p "$dir/$(dirname "$file")" || return 1
      echo "Installing $file"
      curl -fsSL --retry 4 --retry-all-errors --connect-timeout 15 --proto '=https' \
        "https://huggingface.co/FluidInference/$project/resolve/$version/$file" -o "$dir/$file.part" || return 1
      check "$dir/$file.part" || { echo "Checksum failure for $file" >&2; return 1; }
      mv "$dir/$file.part" "$dir/$file" || return 1
    fi
  done < "$manifest"
}

install_models parakeet.lock parakeet-tdt-0.6b-v3-coreml Parakeet
if ! install_models voice.lock silero-vad-coreml VoiceActivity; then
  echo "Voice detection model unavailable. Dictator can still use its audio level filter." >&2
fi

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
usage() { echo "Usage: ./uninstall.sh [--purge]"; }
[[ $# -le 1 ]] || { usage >&2; exit 2; }
case "${1:-}" in
    --help|-h) usage; exit 0 ;;
    ""|--purge) ;;
    *) usage >&2; exit 2 ;;
esac
app="/Applications/Dictator.app"
data="$HOME/Library/Application Support/Dictator"
if [[ -e "$app" ]]; then
  [[ ! -L "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == io.github.willhatfield.dictator ]] ||
    { echo "Unexpected application, leaving it untouched."; exit 1; }
  "$app/Contents/MacOS/Dictator" --uninstall
  rm -rf "$app"
fi
if [[ "${1:-}" == "--purge" ]]; then
  [[ -n "$HOME" && "$HOME" != / && ! -L "$data" ]] || exit 1
  rm -rf "$data"
  defaults delete io.github.willhatfield.dictator 2>/dev/null || true
  echo "Removed the application, speech models, history, statistics and settings."
else
  echo "Application removed. Settings, history and models retained at $data."
  echo "Run ./uninstall.sh --purge to erase them."
fi

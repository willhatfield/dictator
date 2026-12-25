#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
usage() { echo "Usage: ./install.sh [--build-only | --check]"; }
[[ $# -le 1 ]] || { usage >&2; exit 2; }
dest="/Applications/Dictator.app"
case "${1:-}" in
    --help|-h) usage; exit 0 ;;
    --check)
        [[ -d "$dest" && ! -L "$dest" &&
           "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == io.github.willhatfield.dictator ]] ||
            { echo "Dictator is missing from Applications or has an unexpected identifier." >&2; exit 1; }
        codesign --verify --deep --strict "$dest"
        codesign --verify --strict "$dest/Contents/MacOS/DictatorASR"
        if [[ -f "$dest/Contents/MacOS/DictatorSpelling" ]]; then
            codesign --verify --strict "$dest/Contents/MacOS/DictatorSpelling"
            echo "On-device Qwen spelling check installed"
        fi
        echo "Dictator $(plutil -extract CFBundleShortVersionString raw "$dest/Contents/Info.plist") · signatures verified"
        exec "$dest/Contents/MacOS/Dictator" --status ;;
    ""|--build-only) ;;
    *) usage >&2; exit 2 ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] ||
    { echo "Dictator needs an Apple silicon Mac. Run Terminal without Rosetta."; exit 1; }
mac_version=$(sw_vers -productVersion)
[[ ${mac_version%%.*} -ge 15 ]] || { echo "Dictator needs macOS 15 or newer."; exit 1; }
xcrun --find swift >/dev/null 2>&1 ||
    { echo "Install Apple's Command Line Tools with xcode-select --install, then run this installer again."; exit 1; }
swift_version=$(swift --version 2>&1 | sed -nE 's/^.*Swift version ([0-9]+\.[0-9]+).*/\1/p')
if [[ ! "$swift_version" =~ ^([0-9]+)\.([0-9]+)$ ]] ||
    (( BASH_REMATCH[1] < 6 || (BASH_REMATCH[1] == 6 && BASH_REMATCH[2] < 2) )); then
    echo "Update Apple's Command Line Tools or Xcode to get Swift 6.2 or newer."
    exit 1
fi
# A staged build must never update the installed app's model cache.
if [[ "${1:-}" != "--build-only" ]]; then bash Scripts/models.sh; fi
swift build -c release --product DictatorASR
swift build -c release --product Dictator
bin="$(swift build -c release --show-bin-path)"
work="$(mktemp -d "${TMPDIR:-/private/tmp}/Dictator-install.XXXXXXXX")"
staging="$work/Dictator.app"
assets="$staging/Contents/Resources"
fixture=".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary"
mkdir -p "$staging/Contents/MacOS" "$assets"
cp Resources/Info.plist "$staging/Contents/"
cp .build/checkouts/FluidAudio/LICENSE "$assets/FluidAudio-LICENSE"
cp "$fixture/quilter-possessive.wav" "$assets/reference.wav"
cp "$fixture/LICENSE_CC_BY_4_0.txt" "$assets/"
cp Resources/Attribution.txt "$assets/"
cp "$bin/Dictator" "$staging/Contents/MacOS/"
cp "$bin/DictatorASR" "$staging/Contents/MacOS/DictatorASR"
bash LocalSpelling/build.sh "$staging/Contents"
codesign --force --sign - --identifier io.github.willhatfield.dictator.asr "$staging/Contents/MacOS/DictatorASR"
codesign --force --sign - "$staging"
codesign --verify --deep --strict "$staging"
if [[ "${1:-}" == "--build-only" ]]; then echo "$staging"; exit 0; fi
old=""
if [[ -e "$dest" || -L "$dest" ]]; then
    [[ -d "$dest" && ! -L "$dest" &&
       "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == io.github.willhatfield.dictator ]] ||
        { echo "Unrelated app at $dest. Leaving it untouched."; exit 1; }
    old="$dest"
fi
# Reinstalling an identical ad hoc build can needlessly interrupt dictation.
if [[ "$old" == "$dest" ]] && diff -qr "$staging" "$dest" >/dev/null &&
    codesign --verify --deep --strict "$dest"; then
    echo "The installed copy already matches. Keeping your current build."
    if ! "$dest/Contents/MacOS/Dictator" --status | grep -q "^Menu bar app running true$"; then
        open "$dest"
    fi
    exit 0
fi
# Keep the previous signed build for rollback, outside the Applications folder.
if [[ -n "$old" ]]; then
    "$old/Contents/MacOS/Dictator" --stop-for-update
    mv "$old" "$work/previous.bundle"
fi
if ! ditto "$staging" "$dest" || ! codesign --verify --deep --strict "$dest" || ! open "$dest"; then
    if [[ -d "$dest" ]]; then mv "$dest" "$work/failed.bundle"; fi
    if [[ -n "$old" ]]; then mv "$work/previous.bundle" "$old"; open "$old"; fi
    exit 1
fi
echo "Installed $dest"

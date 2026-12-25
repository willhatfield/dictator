#!/bin/bash
# Run on this Mac with cached int8 assets. No global keys or external fields.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench/evaluation
kind=${1:-candidate}
trials=${2:-10}
root=${3:-.build/release}
source=${4:-Sources/Dictator}
worker=${5:-$root/DictatorASR}
shift $(( $# > 5 ? 5 : $# ))
out=.bench/evaluation/editor-$kind
flags=()
case "$kind" in
    original) flags+=(-DORIGINAL) ;;
    candidate|personalized) flags+=("$source/ImprovementCenter.swift") ;;
    *) echo "Choose original, candidate or personalized" >&2; exit 2 ;;
esac
if [[ "${DICTATOR_RECOMPILE:-1}" != 0 || ! -x "$out" ]]; then
    case "$root" in
        .build/release|.build/debug) swift build -c "${root##*/}" --target DictatorCore ;;
    esac
    swiftc -O -parse-as-library -module-cache-path .build/caches -I "$root/Modules" \
        Evaluation/Editor.swift "$source"/{Recording,Pipeline,Preferences}.swift "${flags[@]}" \
        "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o "$out"
fi
fixture=".build/checkouts/FluidAudio/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary/quilter-possessive.wav"
if [[ "$kind" == personalized ]]; then set -- --personalized "$@"; fi
exec /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' "$out" "$worker" "$fixture" "$trials" "$kind" "$@"

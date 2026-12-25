#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .bench/evaluation
root=${1:-.build/release}
version=${2:-candidate}
case "$root" in
    .build/release|.build/debug) swift build -c "${root##*/}" --target DictatorCore ;;
esac
flags=()
if [[ "$version" == "original" ]]; then flags+=(-DORIGINAL); fi
output=".bench/evaluation/writing-$version"
swiftc -O -module-cache-path .build/caches -I "$root/Modules" ${flags[@]+"${flags[@]}"} \
  Evaluation/Writing.swift "$root"/{DictatorCore,LocalProtocol}.build/*.swift.o -o "$output"
"$output" "${3:-5}" "${4:-Evaluation/writing.json}"


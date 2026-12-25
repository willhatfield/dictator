#!/bin/bash
# Optional spelling model for source builds. The app and regular installer
# do not invoke this download.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
usage() { echo "Usage: Scripts/prepare-spelling.sh --check | --fetch"; }
[[ $# -eq 1 && ( $1 == --check || $1 == --fetch ) ]] || { usage >&2; exit 2; }
rev=73e3e38d981303bc594367cd910ea6eb48349da8
folder=.bench/Qwen3-0.6B-4bit
environment=.bench/venv
verify_file() {
    [[ -f "$1" && ! -L "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$2" ]]
}
prepare_file() (
    local file=$1 expected=$2 mode=$3 staging
    if verify_file "$folder/$file" "$expected"; then return; fi
    if [[ "$mode" != --fetch ]]; then echo "Missing or incorrect local $file." >&2; exit 1; fi
    [[ ! -e "$folder/$file" && ! -L "$folder/$file" ]] ||
        { echo "Unexpected existing file $folder/$file. The file was left intact." >&2; exit 1; }
    staging=$(mktemp "$folder/.download.XXXXXXXX")
    trap 'test -z "${staging:-}" || rm -f "$staging"' EXIT
    curl --fail --location --proto '=https' --retry 3 --connect-timeout 15 \
        "https://huggingface.co/mlx-community/Qwen3-0.6B-4bit/resolve/$rev/$file" -o "$staging"
    verify_file "$staging" "$expected" || { echo "Invalid checksum for $file." >&2; exit 1; }
    mv "$staging" "$folder/$file"
    staging=""
)
if [[ $1 == --fetch ]]; then
    mkdir -p "$folder"
    [[ -x "$environment/bin/python" ]] || "${PYTHON:-python3}" -m venv "$environment"
    "$environment/bin/python" -m pip install mlx==0.33.0 mlx-metal==0.33.0
fi
site=$(find "$environment/lib" -maxdepth 2 -type d -name site-packages -print -quit 2>/dev/null || true)
[[ -d "$site/mlx_metal-0.33.0.dist-info" && -d "$site/mlx-0.33.0.dist-info" && -s "$site/mlx/lib/mlx.metallib" &&
   -s "$site/mlx/lib/libmlx.dylib" && -d "$site/mlx/include" ]] ||
    { echo "Local MLX 0.33.0 build inputs unavailable." >&2; exit 1; }
prepare_file tokenizer.json aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4 "$1"
prepare_file model.safetensors 392e8d466d56100ada00eb82031fb854297fc9e389b7d303eba3af114e87bce2 "$1"
echo "Local MLX library and pinned Qwen tokenizer and weights verified."

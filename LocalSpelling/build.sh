#!/bin/bash
# Stage a signed, native scorer using only the local, pinned build inputs.
set -euo pipefail
cd "$(dirname "$0")/.."
contents=$1
site=$(find .bench/venv/lib -maxdepth 2 -type d -name site-packages -print -quit 2>/dev/null || true)
model=.bench/Qwen3-0.6B-4bit
if [[ ! -d "$site/mlx_metal-0.33.0.dist-info" || ! -d "$site/mlx-0.33.0.dist-info" || ! -f "$model/model.safetensors" ]]; then
    echo "Optional MLX 0.33.0 or pinned Qwen3-0.6B weights unavailable. Using native rule validation."
    exit 0
fi
assets="$contents/Resources/Spelling"
mkdir -p "$assets" "$contents/MacOS" "$contents/Frameworks"
python3 LocalSpelling/prepare.py "$model" "$assets/merges.bin"
cp -X "$model/model.safetensors" "$assets/"
cp -X "$site/mlx/lib/libmlx.dylib" "$contents/Frameworks/"
cp -X "$site/mlx/lib/mlx.metallib" "$assets/"
cp -X "$site/mlx-0.33.0.dist-info/licenses/LICENSE" "$assets/MLX-LICENSE"
cp -X "$site/mlx_metal-0.33.0.dist-info/licenses/LICENSE" "$assets/MLX-Metal-LICENSE"
cp -X .build/checkouts/FluidAudio/LICENSE "$assets/Apache-2.0"
cp -X LocalSpelling/NOTICE.txt "$assets/"
clang++ -O3 -std=c++20 -mmacosx-version-min=15 -fobjc-arc -framework Foundation -I"$site/mlx/include" \
    -L"$site/mlx/lib" -lmlx -Wl,-rpath,@executable_path/../Frameworks LocalSpelling/Score.mm \
    -o "$contents/MacOS/DictatorSpelling"
codesign --force --sign - "$contents/Frameworks/libmlx.dylib"
codesign --force --sign - --identifier io.github.willhatfield.dictator.spelling "$contents/MacOS/DictatorSpelling"
codesign --verify --strict "$contents/MacOS/DictatorSpelling"

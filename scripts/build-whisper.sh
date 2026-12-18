#!/bin/bash
# 从官方源码编译 whisper-cli（静态链接，内嵌 Metal 着色器，单个可执行文件即可运行）
set -euo pipefail
WHISPER_VERSION="${WHISPER_VERSION:-v1.9.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build/whisper"
mkdir -p "$WORK"

if ! command -v cmake >/dev/null 2>&1; then
  echo "→ 未找到 cmake，临时安装到 .build/venv"
  python3 -m venv "$ROOT/.build/venv"
  "$ROOT/.build/venv/bin/pip" install --quiet cmake
  export PATH="$ROOT/.build/venv/bin:$PATH"
fi

if [ ! -d "$WORK/src" ]; then
  git clone --depth 1 --branch "$WHISPER_VERSION" https://github.com/ggml-org/whisper.cpp.git "$WORK/src"
fi

cmake -S "$WORK/src" -B "$WORK/out" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_SDL2=OFF
cmake --build "$WORK/out" --config Release -j "$(sysctl -n hw.ncpu)" --target whisper-cli

cp "$WORK/out/bin/whisper-cli" "$ROOT/.build/whisper-cli"
cp "$WORK/src/LICENSE" "$ROOT/.build/whisper.cpp-LICENSE"
echo "✓ whisper-cli 已生成：.build/whisper-cli"

#!/bin/bash
# 一键构建 MemoScribe.app（需要 Apple 芯片 Mac + Xcode 命令行工具：xcode-select --install）
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
APP="$ROOT/dist/MemoScribe.app"

[ -x .build/whisper-cli ] || ./scripts/build-whisper.sh

echo "→ 编译 App"
mkdir -p .build
swiftc -O -parse-as-library -swift-version 5 \
  -target arm64-apple-macos14.0 \
  Sources/*.swift -o .build/MemoScribe

echo "→ 打包 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp .build/MemoScribe "$APP/Contents/MacOS/"
cp .build/whisper-cli "$APP/Contents/Helpers/"
cp Resources/Info.plist "$APP/Contents/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cp .build/whisper.cpp-LICENSE "$APP/Contents/Resources/"
cp Resources/models/ggml-silero-v5.1.2.bin "$APP/Contents/Resources/"

xattr -cr "$APP" 2>/dev/null || true
codesign --force --deep --sign - "$APP"
echo "✓ 完成：dist/MemoScribe.app"

if [ "${1:-}" = "--zip" ]; then
  (cd dist && ditto -c -k --keepParent MemoScribe.app MemoScribe-macOS-arm64.zip)
  echo "✓ 发布包：dist/MemoScribe-macOS-arm64.zip"
fi

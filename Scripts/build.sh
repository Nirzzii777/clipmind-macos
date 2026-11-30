#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/.build/ModuleCache"
swift build -c release --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security
BIN_DIR="$(swift build -c release --show-bin-path --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security)"
APP="$PROJECT_DIR/dist/ClipMind.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ClipMind" "$APP/Contents/MacOS/ClipMind"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP/Contents/Info.plist"
swift "$PROJECT_DIR/Scripts/GenerateIcon.swift" "$APP/Contents/Resources"
codesign --force --deep --sign - "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$PROJECT_DIR/dist/ClipMind-macOS.zip"
echo "Готово: $APP"

#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/.build/ModuleCache"
APP="$PROJECT_DIR/dist/ClipMind.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SWIFT_FLAGS=(-c release --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security)
if [ "${CLIPMIND_UNIVERSAL:-0}" = "1" ]; then
    BINARIES=()
    for CLIPMIND_ARCH in arm64 x86_64; do
        swift build --arch "$CLIPMIND_ARCH" "${SWIFT_FLAGS[@]}"
        BIN_DIR="$(swift build --arch "$CLIPMIND_ARCH" --show-bin-path "${SWIFT_FLAGS[@]}")"
        BINARIES+=("$BIN_DIR/ClipMind")
    done
    lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/ClipMind"
    lipo "$APP/Contents/MacOS/ClipMind" -verify_arch arm64 x86_64
else
    swift build "${SWIFT_FLAGS[@]}"
    BIN_DIR="$(swift build --show-bin-path "${SWIFT_FLAGS[@]}")"
    cp "$BIN_DIR/ClipMind" "$APP/Contents/MacOS/ClipMind"
fi
cp "$PROJECT_DIR/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$PROJECT_DIR/LICENSE" "$APP/Contents/Resources/LICENSE"
swift "$PROJECT_DIR/Scripts/GenerateIcon.swift" "$APP/Contents/Resources"
codesign --force --sign - "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$PROJECT_DIR/dist/ClipMind-macOS.zip"
echo "Готово: $APP"

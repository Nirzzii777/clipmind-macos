#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/.build/ModuleCache"
SWIFT_FLAGS=(--disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security)
if xcrun --find xctest >/dev/null 2>&1; then
    swift test "${SWIFT_FLAGS[@]}"
else
    echo "XCTest не установлен: проверяю те же тесты через переносимый runner."
    swift build --target ClipCore "${SWIFT_FLAGS[@]}"
    BIN_DIR="$(swift build --show-bin-path "${SWIFT_FLAGS[@]}")"
    OBJECTS=("$BIN_DIR"/ClipCore.build/*.o)
    swiftc -swift-version 5 -D PORTABLE_TESTS -parse-as-library \
        -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        -I "$BIN_DIR/Modules" -I Sources/CSQLite \
        Tests/ClipCoreTests/ClipCoreTests.swift Tests/PortableAssertions.swift Tests/PortableRunner.swift \
        "${OBJECTS[@]}" -lsqlite3 -o "$BIN_DIR/ClipMindCoreChecks"
    "$BIN_DIR/ClipMindCoreChecks"
fi

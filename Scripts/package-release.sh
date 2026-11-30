#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
CLIPMIND_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
CLIPMIND_TAG="${1:-v$CLIPMIND_VERSION}"
if [[ ! "$CLIPMIND_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]]; then
    echo "Некорректный тег: нужен v0.1.0 или v0.1.0-beta.1." >&2
    exit 1
fi
if [ "${CLIPMIND_TAG%%-*}" != "v$CLIPMIND_VERSION" ]; then
    echo "Версия тега не совпадает с Resources/Info.plist ($CLIPMIND_VERSION)." >&2
    exit 1
fi
if [ ! -f "Docs/RELEASE-$CLIPMIND_TAG.md" ]; then
    echo "Не найден текст релиза: Docs/RELEASE-$CLIPMIND_TAG.md" >&2
    exit 1
fi
CLIPMIND_UNIVERSAL=1 bash Scripts/build.sh
codesign --verify --deep --strict dist/ClipMind.app
CLIPMIND_ASSET="ClipMind-$CLIPMIND_TAG-macOS-universal.zip"
cp dist/ClipMind-macOS.zip "dist/$CLIPMIND_ASSET"
cd dist
shasum -a 256 "$CLIPMIND_ASSET" > "$CLIPMIND_ASSET.sha256"
echo "Готово: dist/$CLIPMIND_ASSET и контрольная сумма SHA-256."

#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
mkdir -p dist
COPY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/clipmind-source.XXXXXX")"
trap 'rm -rf "$COPY_DIR"' EXIT
mkdir -p "$COPY_DIR/ClipMind"
rsync -a --exclude .git --exclude .build --exclude .swiftpm --exclude .vscode --exclude dist --exclude .DS_Store --exclude '.env*' --exclude '*.sqlite*' --exclude '*.db*' ./ "$COPY_DIR/ClipMind/"
ditto -c -k --keepParent "$COPY_DIR/ClipMind" "$PROJECT_DIR/dist/ClipMind-source.zip"
echo "Готово: $PROJECT_DIR/dist/ClipMind-source.zip"

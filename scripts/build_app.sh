#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"

cd "$ROOT"
swift build -c "$CONFIG"

APP_DIR="$ROOT/.build/Better Mac Dictation.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS"
cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/.build/$CONFIG/BetterMacDictation" "$MACOS/BetterMacDictation"

echo "$APP_DIR"

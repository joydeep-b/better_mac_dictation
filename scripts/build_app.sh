#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"

cd "$ROOT"
swift build -c "$CONFIG"

APP_DIR="$ROOT/.build/Better Mac Dictation.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/.build/$CONFIG/BetterMacDictation" "$MACOS/BetterMacDictation"
cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_DIR"
else
  echo "warning: CODESIGN_IDENTITY is not set; macOS may treat rebuilt apps as new for permissions" >&2
fi

echo "$APP_DIR"

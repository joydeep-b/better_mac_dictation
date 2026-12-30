#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
CODESIGN_IDENTITY_FILE="$ROOT/.codesign_identity"

cd "$ROOT"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
test -x "$BIN_DIR/BetterMacDictation"

APP_DIR="$ROOT/.build/Better Mac Dictation.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$BIN_DIR/BetterMacDictation" "$MACOS/BetterMacDictation"
cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"

SIGNING_IDENTITY="${CODESIGN_IDENTITY:-}"
SIGNING_IDENTITY_SOURCE="CODESIGN_IDENTITY"

if [[ -z "$SIGNING_IDENTITY" && -f "$CODESIGN_IDENTITY_FILE" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue
    SIGNING_IDENTITY="$line"
    SIGNING_IDENTITY_SOURCE=".codesign_identity"
    break
  done < "$CODESIGN_IDENTITY_FILE"
fi

if [[ -n "$SIGNING_IDENTITY" ]]; then
  echo "Signing app with identity from $SIGNING_IDENTITY_SOURCE"
  codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_DIR"
else
  echo "warning: CODESIGN_IDENTITY is not set; macOS may treat rebuilt apps as new for permissions" >&2
fi

echo "$APP_DIR"

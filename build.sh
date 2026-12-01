#!/usr/bin/env bash
# Builds dist/Icefall.app — a menu-bar overlay app with no external dependencies.
set -euo pipefail

cd "$(dirname "$0")"

APP="dist/Icefall.app"
BIN="$APP/Contents/MacOS/Icefall"
TARGET="$(uname -m)-apple-macos13.0"

rm -rf "$APP" build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

swiftc \
  -O \
  -whole-module-optimization \
  -target "$TARGET" \
  -o "$BIN" \
  src/main.swift src/AppDelegate.swift src/IceWindow.swift src/IceView.swift

# The icon is drawn by tools/icon.swift, so the repository carries source
# rather than a binary blob.
swiftc -O -target "$TARGET" -o build/icongen tools/icon.swift
./build/icongen "$APP/Contents/Resources/AppIcon.icns"

cp Info.plist "$APP/Contents/Info.plist"

# ad-hoc signature so macOS treats the bundle as a stable, local app
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "Built $APP"

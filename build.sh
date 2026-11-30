#!/usr/bin/env bash
# Builds dist/Icefall.app — a menu-bar overlay app with no external dependencies.
set -euo pipefail

cd "$(dirname "$0")"

APP="dist/Icefall.app"
BIN="$APP/Contents/MacOS/Icefall"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc \
  -O \
  -whole-module-optimization \
  -target "$(uname -m)-apple-macos13.0" \
  -o "$BIN" \
  src/main.swift src/AppDelegate.swift src/IceWindow.swift src/IceView.swift

cp Info.plist "$APP/Contents/Info.plist"

# ad-hoc signature so macOS treats the bundle as a stable, local app
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "Built $APP"

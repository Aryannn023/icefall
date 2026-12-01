#!/usr/bin/env bash
# Builds dist/Icefall.app — a menu-bar overlay app with no external dependencies.
#
#   bash build.sh
#
# Override the deployment target with MACOS_TARGET=arm64-apple-macos14.0.
set -euo pipefail

cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "build.sh: Icefall builds on macOS only." >&2
  exit 1
fi

# Fail early with the fix instead of a wall of "command not found" from swiftc.
if ! command -v swiftc >/dev/null 2>&1; then
  echo "build.sh: swiftc not found." >&2
  echo "  Install the Swift toolchain with: xcode-select --install" >&2
  exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "build.sh: no active developer directory. Run: xcode-select --install" >&2
  exit 1
fi
for tool in iconutil codesign; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "build.sh: $tool not found (part of macOS; is this a normal install?)" >&2
    exit 1
  }
done

APP="dist/Icefall.app"
BIN="$APP/Contents/MacOS/Icefall"
TARGET="${MACOS_TARGET:-$(uname -m)-apple-macos13.0}"
mkdir -p dist build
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

if [[ ! -x "$BIN" ]]; then
  echo "build.sh: $BIN was not produced" >&2
  exit 1
fi
if [[ ! -s "$APP/Contents/Resources/AppIcon.icns" ]]; then
  echo "build.sh: the icon was not generated" >&2
  exit 1
fi

# Ad-hoc signature so macOS treats the bundle as a stable, local app. Not fatal
# (the app still runs), but say so rather than hiding the failure.
if ! codesign --force --sign - "$APP" 2>/dev/null; then
  echo "build.sh: warning — ad-hoc codesign failed; macOS may treat the app as unsigned." >&2
fi

echo "Built $APP"
echo "Install it with: bash install.sh"

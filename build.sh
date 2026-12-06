#!/usr/bin/env bash
# Builds dist/Icefall.app — a menu-bar overlay app with no external dependencies.
#
#   bash build.sh
#
# Produces a universal binary (arm64 + x86_64) by default. Override with:
#   ICEFALL_ARCHS="arm64"      # faster local iteration
#   ICEFALL_MIN_MACOS=14.0     # newer deployment target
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
for tool in iconutil codesign lipo; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "build.sh: $tool not found (part of macOS; is this a normal install?)" >&2
    exit 1
  }
done

APP="dist/Icefall.app"
BIN="$APP/Contents/MacOS/Icefall"
ARCHS="${ICEFALL_ARCHS:-arm64 x86_64}"
MIN_MACOS="${ICEFALL_MIN_MACOS:-13.0}"
HOST_ARCH="$(uname -m)"

SOURCES=(
  src/main.swift
  src/AppDelegate.swift
  src/IceWindow.swift
  src/IceView.swift
  src/SnowParticle.swift
  src/Weather.swift
  src/SnowGlyph.swift
  src/WindowTracker.swift
  src/SnowPile.swift
  src/PileView.swift
  src/CPUIceRenderer.swift
  src/MetalIceRenderer.swift
  src/SettingsStore.swift
  src/SettingsWindow.swift
  src/Lightning.swift
  src/LoginItem.swift
)

for source in "${SOURCES[@]}"; do
  [[ -f "$source" ]] || { echo "build.sh: missing $source" >&2; exit 1; }
done

mkdir -p dist build
rm -rf "$APP" build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

# One compile per architecture, then merge with lipo. This is the command-line
# equivalent of ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO in an Xcode project.
BINARIES=()
for arch in $ARCHS; do
  case "$arch" in
    arm64|x86_64) ;;
    *) echo "build.sh: unsupported architecture '$arch' (use arm64 and/or x86_64)" >&2; exit 1 ;;
  esac
  out="build/Icefall-$arch"
  echo "Compiling for $arch (macOS $MIN_MACOS)…"
  swiftc \
    -O \
    -whole-module-optimization \
    -target "$arch-apple-macos$MIN_MACOS" \
    -o "$out" \
    "${SOURCES[@]}"
  BINARIES+=("$out")
done

if [[ ${#BINARIES[@]} -eq 1 ]]; then
  cp "${BINARIES[0]}" "$BIN"
else
  lipo -create "${BINARIES[@]}" -output "$BIN"
fi

# The icon is drawn by tools/icon.swift, so the repository carries source
# rather than a binary blob. It only has to run on this machine.
swiftc -O -target "$HOST_ARCH-apple-macos$MIN_MACOS" -o build/icongen tools/icon.swift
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

# Verify the thing the whole first task is about.
FAT_ARCHS="$(lipo -archs "$BIN")"
for arch in $ARCHS; do
  if [[ " $FAT_ARCHS " != *" $arch "* ]]; then
    echo "build.sh: $arch is missing from the binary (found: $FAT_ARCHS)" >&2
    exit 1
  fi
done

# Ad-hoc signature so macOS treats the bundle as a stable, local app. Not fatal
# (the app still runs), but say so rather than hiding the failure.
if ! codesign --force --options runtime --sign - "$APP" 2>/dev/null; then
  echo "build.sh: warning — ad-hoc codesign failed; macOS may treat the app as unsigned." >&2
fi

echo "Built $APP"
echo "Architectures: $FAT_ARCHS"
echo "Install it with: bash install.sh"
echo "Distribute it with: bash build-release.sh"

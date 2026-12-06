#!/usr/bin/env bash
# Release pipeline: universal build → Developer ID signature (hardened runtime)
# → notarization → stapling → DMG with an Applications shortcut.
#
#   ICEFALL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   ICEFALL_NOTARY_PROFILE="icefall-notary" \
#   bash build-release.sh
#
# One-time setup:
#   xcrun notarytool store-credentials "icefall-notary" \
#     --apple-id you@example.com --team-id TEAMID --password app-specific-password
#
# Without ICEFALL_SIGN_IDENTITY the script stops after the universal build and
# prints what is missing, so it is safe to run to check the build itself.
set -euo pipefail

cd "$(dirname "$0")"

IDENTITY="${ICEFALL_SIGN_IDENTITY:-}"
PROFILE="${ICEFALL_NOTARY_PROFILE:-}"
SKIP_NOTARIZE="${ICEFALL_SKIP_NOTARIZE:-0}"
APP="dist/Icefall.app"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)"
DMG="dist/Icefall-${VERSION}.dmg"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

echo "==> Universal build"
bash build.sh

echo "==> Verifying architectures"
lipo -archs "$APP/Contents/MacOS/Icefall"
for arch in arm64 x86_64; do
  lipo -archs "$APP/Contents/MacOS/Icefall" | grep -qw "$arch" || {
    echo "build-release.sh: $arch missing from the binary" >&2
    exit 1
  }
done

if [[ -z "$IDENTITY" ]]; then
  cat >&2 <<'EOF'

No signing identity set, so the release stops here.
The app in dist/ is ad-hoc signed and runnable on this machine.

To sign and notarize, set both of these and run again:
  ICEFALL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
  ICEFALL_NOTARY_PROFILE="icefall-notary"

List identities with: security find-identity -v -p codesigning
EOF
  exit 1
fi

if [[ -z "$PROFILE" && "$SKIP_NOTARIZE" != "1" ]]; then
  echo "build-release.sh: set ICEFALL_NOTARY_PROFILE, or ICEFALL_SKIP_NOTARIZE=1 to only sign." >&2
  exit 1
fi

echo "==> Signing with hardened runtime"
# Sign inside out: Mach-O first, then the bundle. No --deep: it hides signing bugs.
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/MacOS/Icefall"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [[ "$SKIP_NOTARIZE" == "1" ]]; then
  echo "==> Skipping notarization (ICEFALL_SKIP_NOTARIZE=1)"
else
  echo "==> Notarizing"
  ZIP="dist/Icefall-${VERSION}.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  rm -f "$ZIP"

  echo "==> Stapling"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

echo "==> Building $DMG"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP" "$STAGING/Icefall.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create \
  -volname "Icefall $VERSION" \
  -srcfolder "$STAGING" \
  -ov -format UDZO \
  "$DMG"

if [[ "$SKIP_NOTARIZE" != "1" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
fi

echo "==> Gatekeeper assessment"
if spctl -a -vv --type install "$DMG"; then
  echo "Gatekeeper accepts the release."
else
  echo "build-release.sh: warning — Gatekeeper rejected the DMG (unsigned or not notarized)." >&2
fi

echo
echo "Release artifacts:"
ls -lh "$APP" "$DMG" 2>/dev/null || true
echo
echo "Ship $DMG. Anyone can drag Icefall into Applications from it."

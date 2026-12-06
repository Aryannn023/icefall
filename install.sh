#!/usr/bin/env bash
# Builds Icefall and installs it into /Applications (or --dest DIR).
#
#   bash install.sh                 build, install to /Applications, launch
#   bash install.sh --dest DIR      install somewhere else
#   bash install.sh --no-launch     install without starting it
set -euo pipefail

cd "$(dirname "$0")"

DEST="${ICEFALL_DEST:-/Applications}"
LAUNCH=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dest)
      [[ $# -ge 2 ]] || { echo "install.sh: --dest needs a folder" >&2; exit 2; }
      DEST="$2"
      shift 2
      ;;
    --dest=*)
      DEST="${1#--dest=}"
      shift
      ;;
    --no-launch)
      LAUNCH=0
      shift
      ;;
    -h|--help)
      sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "install.sh: unknown option '$1' (try --help)" >&2
      exit 2
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Icefall runs on macOS only." >&2
  exit 1
fi

bash build.sh
SRC="dist/Icefall.app"
[[ -d "$SRC" ]] || { echo "install.sh: build produced no $SRC" >&2; exit 1; }

# /Applications is not writable for non-admin accounts; fall back to the
# per-user folder rather than asking for a password.
if ! mkdir -p "$DEST" 2>/dev/null || [[ ! -w "$DEST" ]]; then
  FALLBACK="$HOME/Applications"
  echo "Cannot write to $DEST — installing to $FALLBACK instead."
  DEST="$FALLBACK"
  mkdir -p "$DEST"
fi

APP="$DEST/Icefall.app"

# Quit a running copy so the bundle can be replaced. Match the exact process
# name only; never a command-line pattern.
if pgrep -x Icefall >/dev/null 2>&1; then
  echo "Quitting the running copy…"
  while read -r pid; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done < <(pgrep -x Icefall || true)
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Icefall >/dev/null 2>&1 || break
    sleep 0.3
  done
fi

rm -rf "$APP"
cp -R "$SRC" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "Installed $APP"

if [[ "$LAUNCH" == "1" ]]; then
  open "$APP"
  echo "Look for the snowflake in the menu bar."
fi

# Icefall

Falling ice over your Mac desktop. A small menu-bar app — no dock icon, no window,
nothing to open — that draws slow, drifting ice crystals on top of your wallpaper,
behind your windows, and (if you want) piled up on their top edges.

## Requirements

- macOS 13 or later, **Apple silicon or Intel** — the app is a universal binary
- The Swift toolchain from the Xcode Command Line Tools: `xcode-select --install`

No Xcode project, no package manager, no dependencies, no network access.

## Install

```sh
git clone https://github.com/Aryannn023/icefall.git
cd icefall
bash install.sh
```

That builds the app, quits any running copy, installs it to
`/Applications/Icefall.app` and launches it. A snowflake appears in the menu bar;
everything else is controlled from there.

Build without installing:

```sh
bash build.sh          # universal: arm64 + x86_64
open dist/Icefall.app
```

`bash build.sh` verifies both slices with `lipo -archs` and fails if either is
missing. For a faster local loop, build one architecture:
`ICEFALL_ARCHS=arm64 bash build.sh`.

Install to another folder: `bash install.sh --dest "$HOME/Applications"`.

**Every step in detail — requirements, first run, all menu items, updating,
uninstalling, Gatekeeper, troubleshooting, releasing — is in
[INSTALL.md](INSTALL.md).**

## Menu bar

| Item | What it does |
| --- | --- |
| **Amount of ice** | Light (120 crystals), Medium (260), Blizzard (420) |
| **Draw** | *Behind windows* sits just above the desktop icons; *Above everything* floats over your apps |
| **Snow on windows** | Crystals settle on the top edge of the windows on screen |
| **Screens** | All displays, or the main one only |
| **Settings…** | The full settings window (⌘,) — see below |
| **Start at login** | Adds Icefall to Login Items so it comes back after you log in |
| **Pause on battery** | Stops the animation while unplugged (off by default) |
| **Night only (6pm–6am)** | Only draws in the evening and early morning (off by default) |
| **Hide for an hour** | Temporary off switch; the item becomes *Show ice again* |
| **Pause in Low Power Mode** | Stops drawing while macOS is saving energy (on by default) |
| **Pause** | Stops the animation until you resume |
| **Uninstall Icefall…** | Removes the login item and preferences, then moves the app to the Trash |

## Settings window

**Settings…** (or ⌘,) opens a real window instead of hiding everything in a menu.
Everything applies live, while the snow keeps falling:

- **Snow** — amount, wind strength, crystal size.
- **Windows** — snow on window edges, and *slow melt* for the piles.
- **Draw** — behind windows or above everything; *keep clear of the menu bar and
  Dock*.
- **Displays** — one switch per screen, identified by its CoreGraphics UUID, so the
  choice survives replugging and rearranging.
- **Behaviour** — start at login, pause when idle (five minutes without input),
  pause in Low Power Mode, and the renderer: *Automatic*, *GPU (Metal)*, *CPU
  (Core Graphics)*.

## Snow on windows

With **Snow on windows** on, falling crystals land on the top edge of whatever
windows you have open and build small drifts: they fill a 3 pt column up to about
9 pt high, then spread into the columns beside them. Piles are released when the
window moves quickly, closes, is minimised or goes full screen, and can melt away
slowly instead.

To know where the edges are, Icefall asks the window server for window geometry
(`CGWindowListCopyWindowInfo`) — positions and sizes only. It never reads window
titles or contents, so it needs **no Screen Recording permission**, and the piles
land correctly on windows it cannot see into.

Settled snow is always drawn above windows, even when the falling crystals are set
to fall behind them: snow hidden behind the window it is sitting on would be
invisible.

## How it works

One borderless, transparent, click-through window per screen at the chosen window
level, plus a second overlay for settled snow when window snow is on. The
simulation runs at 30 Hz (24 Hz on 30 Hz displays): full-screen compositing, not the
particle maths, is what costs time, and snow at 30 Hz is indistinguishable from 60.

Crystals are drawn as instanced sprites through Metal: a sprite atlas is rasterised
at launch, and three crystal kinds at two depths collapse into six draw calls for
the whole screen. The original Core Graphics path remains as the fallback on
machines without a usable Metal device, and as a setting. A quality governor lowers
the particle budget if frames get expensive and restores it when there is headroom.

Window geometry is refreshed at 6.7 Hz, not every frame: each
`CGWindowListCopyWindowInfo` call costs about 2 ms. The settled-snow overlay redraws
at 15 Hz.

Measured on an Apple M4 with one built-in display, 20-second samples at 30 Hz:

| Configuration | CPU (one core) |
| --- | --- |
| Light | ~1.9% |
| Medium | ~2.0% |
| Medium + snow on windows | ~3.0% |
| Blizzard + snow on windows | ~3.2% |

`tools/main.swift` runs the simulation, the pile physics and both renderers
offscreen and fails if nothing is painted (17 checks). CI runs it on arm64 and on
native Intel, and asserts that the shipped binary contains both slices.

The overlay stops on its own while the screen is asleep or the session is in the
background, and respects **Reduce Motion** in System Settings by dropping to the
lightest density with slower drift.

## Privacy

No network access, no analytics, no accounts, no permissions. The only system
information used is window geometry (no titles, no contents), the idle timer, the
power source and the display list. Nothing leaves the machine.

## Building a release

`build.sh` signs ad-hoc, which is fine on the machine that built it. To ship a copy
to someone else, use the release script:

```sh
xcrun notarytool store-credentials "icefall-notary" \
  --apple-id you@example.com --team-id TEAMID --password app-specific-password

ICEFALL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
ICEFALL_NOTARY_PROFILE="icefall-notary" \
bash build-release.sh
```

It builds both architectures, signs with the hardened runtime, notarizes, staples
the ticket, and writes `dist/Icefall-<version>.dmg` with an Applications shortcut
for drag-and-drop installing. Without credentials it stops after the universal
build and prints what is missing, so it is safe to run as a build check.

See [INSTALL.md §9](INSTALL.md#9-sharing-it-with-someone-else).

## Uninstalling by hand

If you deleted the app without using the menu item:

```sh
pkill -x Icefall
defaults delete com.aryannn.icefall
rm -rf /Applications/Icefall.app
```

Then remove Icefall from System Settings → General → Login Items if it is still
listed. Upgrading from 1.1 also leaves the old login agent behind — remove it with
`rm -f ~/Library/LaunchAgents/local.icefall.app.login.plist`.

More in [INSTALL.md](INSTALL.md#8-uninstalling-completely).

## Development notes

- `TESTING.md` — the manual checklist for a release, and what is still unverified.
- `CHANGELOG.md` — what changed in 1.2.
- `ICEFALL_DEBUG=1 open dist/Icefall.app` logs the pause decision and frame costs.
- `ICEFALL_RENDERER=cpu` forces the Core Graphics path.

## Licence

MIT — see [LICENSE](LICENSE).

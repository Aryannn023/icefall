# Icefall

Falling ice over your Mac desktop. A small menu-bar app — no dock icon, no
window, nothing to open — that draws slow, drifting ice crystals on top of your
wallpaper and behind your windows.

## Requirements

- macOS 13 or later (Apple silicon or Intel)
- The Swift toolchain from the Xcode Command Line Tools: `xcode-select --install`

No Xcode project, no package manager, no dependencies.

## Build and run

```sh
bash build.sh          # or ./build.sh if the executable bit survived the clone
open dist/Icefall.app
```

The built app is `dist/Icefall.app`. A snowflake appears in the menu bar;
everything else is controlled from there.

To install it, copy the bundle somewhere stable such as `/Applications`. The
login item follows the app if you move it, so doing this before turning on
**Start at login** is the tidy order.

## Menu bar

| Item | What it does |
| --- | --- |
| **Amount of ice** | Light (120 crystals), Medium (260), Blizzard (420) |
| **Draw** | *Behind windows* sits just above the desktop icons; *Above everything* floats over your apps |
| **Screens** | All displays, or the main one only |
| **Start at login** | Registers a per-user launch agent so it comes back after you log in |
| **Pause on battery** | Stops the animation while unplugged (off by default) |
| **Night only (6pm–6am)** | Only draws in the evening and early morning (off by default) |
| **Hide for an hour** | Temporary off switch; the item becomes *Show ice again* |
| **Pause** | Stops the animation until you resume |
| **Uninstall Icefall…** | Removes the login item and preferences, then moves the app to the Trash |

The overlay also stops on its own while the screen is asleep or the session is
in the background, and respects **Reduce Motion** in System Settings by dropping
to the lightest density with slower drift.

## How it works

One borderless, transparent, click-through `NSWindow` per screen, at the
desktop-icon window level. Particles are simulated in `IceView` at a 30 fps cap
and drawn through Core Graphics in alpha-quantised batches: crystals of the same
kind and opacity share a single path, so a full screen of ice costs a few dozen
draw calls per frame instead of one per crystal. That keeps a 14" display around
6% of one core at Medium.

`tools/main.swift` runs the same simulation and drawing code offscreen and fails
if nothing is painted; CI runs it on every push so a rendering regression can't
land silently.

## Uninstalling by hand

If you deleted the app without using the menu item, remove the leftover agent:

```sh
rm ~/Library/LaunchAgents/local.icefall.app.login.plist
defaults delete local.icefall.app
```

## Distribution

The build signs ad-hoc, which is fine on the machine that built it. Shipping a
copy to someone else needs an Apple Developer ID certificate:

```sh
codesign --force --deep --options runtime --sign "Developer ID Application: …" dist/Icefall.app
xcrun notarytool submit dist/Icefall.zip --keychain-profile … --wait
xcrun stapler staple dist/Icefall.app
```

## Licence

MIT — see [LICENSE](LICENSE).

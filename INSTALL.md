# Installing and using Icefall

Everything you need, from a fresh Mac to snow on your desktop and back off again.
Icefall is a single small menu-bar app: it has no window, no dock icon, no
account, no network access and no dependencies. It draws falling ice on your own
screen and nothing else.

---

## 1. What you need

|              |                                                                               |
| ------------ | ----------------------------------------------------------------------------- |
| **Computer** | Any Mac — Apple silicon (M1/M2/M3/M4) or Intel. The app is a universal binary |
| **System**   | macOS 13 Ventura or later                                                     |
| **Disk**     | ~5 MB for the app, ~200 MB for the build tools if you don't have them         |
| **Compiler** | The Swift toolchain from the Xcode **Command Line Tools** (not full Xcode)    |

Install the toolchain once, from Terminal:

```sh
xcode-select --install
```

A dialog appears; accept it and wait for "The software was installed." To check:

```sh
swiftc --version      # should print a Swift version, e.g. Apple Swift version 5.9
```

If `swiftc` prints nothing or "command not found", the tools are missing — that
is the cause of almost every build failure.

> **No Xcode project, no Homebrew, no package manager.** The repo is a handful of
> Swift files, one plist, three scripts and an icon generator.

---

## 2. Get the code

Pick one.

**With git**

```sh
git clone https://github.com/Aryannn023/icefall.git
cd icefall
```

**Without git** — on the GitHub page choose **Code → Download ZIP**, unzip it,
then `cd` into the unzipped folder (usually `icefall-main`).

A ZIP download loses the executable bit on the scripts, so use `bash <script>`
as shown below, or restore it once:

```sh
chmod +x build.sh install.sh build-release.sh
```

---

## 3. Install it (the whole thing, three commands)

```sh
cd icefall
bash install.sh
```

That is the complete install. `install.sh`:

1. builds `dist/Icefall.app` with the same steps as `build.sh`,
2. quits any copy of Icefall that is already running,
3. copies the app to `/Applications/Icefall.app`
   (falls back to `~/Applications` if `/Applications` isn't writable),
4. clears the download quarantine flag so Gatekeeper doesn't block it,
5. launches it.

Look at the right end of your menu bar: a small snowflake icon. That is the app.

### The build produces a universal app

`build.sh` compiles the app once for `arm64` and once for `x86_64`, merges the two
with `lipo`, then checks with `lipo -archs` that both survived. You can see it:

```sh
lipo -archs dist/Icefall.app/Contents/MacOS/Icefall
# x86_64 arm64
```

So the same file runs natively on Apple silicon and on Intel — no Rosetta. Building
both slices takes roughly twice as long as one; for local iteration use
`ICEFALL_ARCHS=arm64 bash build.sh` (or `=x86_64`).

### Other ways to install

**Build only, install by hand**

```sh
bash build.sh
cp -R dist/Icefall.app /Applications/
open /Applications/Icefall.app
```

**Install somewhere else**

```sh
bash install.sh --dest "$HOME/Applications"
```

**Build and install without launching**

```sh
bash install.sh --no-launch
```

`install.sh` accepts `--dest DIR` and `--no-launch`; without `--dest` it uses
`/Applications`. You can also set `ICEFALL_DEST=/some/dir`.

Install it somewhere permanent _before_ turning on **Start at login**.

### About Gatekeeper

`build.sh` signs the app **ad-hoc** (`codesign --sign -`), which is valid on the
machine that built it. Because you built it here, it starts without any prompt.

If you ever see _"Icefall can't be opened because it is from an unidentified
developer"_ or _"is damaged"_, it came from a machine that didn't build it. Fix
with one of:

```sh
# If you built it locally, this is normally enough:
xattr -dr com.apple.quarantine /Applications/Icefall.app

# Or approve it once in System Settings → Privacy & Security → Open Anyway.
```

For sharing with other people properly, see [§9 Sharing](#9-sharing-it-with-someone-else).

---

## 4. First run

- **No dock icon, no window.** The app is `LSUIElement`, so only the menu-bar
  snowflake exists.
- **Nothing to configure.** It starts at Medium density, behind your windows, on
  every display, drawing through Metal.
- **Click the snowflake** for the menu (§5). **Settings…** (⌘,) opens the window.
- **Closing and reopening:** the overlay stays until you quit it. Quit from the
  menu (_Quit Icefall_) — the menu-bar icon disappears with it.

If nothing appears to be falling, check Low Power Mode first: Icefall pauses there
by default (§5).

---

## 5. The menu and the settings window

The menu holds the quick switches; the settings window holds everything.

### Menu

| Menu item                   | Options                           | What it does                                                                                                                        |
| --------------------------- | --------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| **Amount of ice**           | Light · Medium · Blizzard         | 120 / 260 / 420 crystals. Medium is the default.                                                                                    |
| **Draw**                    | Behind windows · Above everything | _Behind windows_ puts the ice just above your desktop icons, so your apps cover it. _Above everything_ floats it over every window. |
| **Snow on windows**         | on/off                            | Crystals settle on the top edge of your windows. Off by default.                                                                    |
| **Screens**                 | All displays · Main display only  | Draw on every screen, or only the one with the menu bar. Per-display switches are in Settings.                                      |
| **Settings…**               | ⌘,                                | The settings window, described below.                                                                                               |
| **Start at login**          | on/off                            | Registers Icefall in macOS **Login Items** so it returns after you log in. Off by default.                                          |
| **Pause on battery**        | on/off                            | Stops the animation while the Mac is unplugged. Off by default — turn it on for a laptop.                                           |
| **Night only (6pm–6am)**    | on/off                            | Draws only between 18:00 and 06:00. Off by default.                                                                                 |
| **Hide for an hour**        | → becomes **Show ice again**      | Temporary off switch. It comes back by itself after 60 minutes, or immediately if you pick _Show ice again_.                        |
| **Pause in Low Power Mode** | on/off                            | Stops drawing while macOS is saving energy. **On** by default; see below.                                                           |
| **Pause** / **Resume**      |                                   | Freezes the animation until you resume. Separate from _Hide_, which hides the overlay.                                              |
| **Uninstall Icefall…**      |                                   | Asks for confirmation, removes the login item, deletes the preferences, moves the app to the Trash.                                 |

### Settings window

**Settings…** opens a window; every control applies immediately, while the snow
keeps falling.

| Section   | Control                 | What it does                                                                                             |
| --------- | ----------------------- | -------------------------------------------------------------------------------------------------------- |
| Snow      | Amount                  | Light / Medium / Blizzard, same as the menu.                                                             |
| Snow      | Wind                    | How hard the crystals drift sideways. 50% is the original look; 0% falls straight down.                  |
| Snow      | Crystal size            | 0.6× to 1.6× the drawn size.                                                                             |
| Windows   | Snow on windows         | Flakes settle on the top edge of windows.                                                                |
| Windows   | Slow melt               | Piles shrink over a few minutes instead of vanishing when released. Only meaningful with window snow on. |
| Draw      | Layer                   | Behind windows, or above everything.                                                                     |
| Draw      | Keep clear of edges     | Keeps the snow off the menu bar and the Dock, using the screen's visible area.                           |
| Displays  | One checkbox per screen | Which displays get snow. With a single display the app says so instead.                                  |
| Behaviour | Start at login          | Same as the menu item; macOS may ask you to approve it in Login Items.                                   |
| Behaviour | Pause when idle         | Stops drawing after five minutes without mouse or keyboard input. Off by default.                        |
| Behaviour | Pause in Low Power Mode | See below. On by default.                                                                                |
| Behaviour | Renderer                | _Automatic_ (Metal, falling back to Core Graphics), _GPU (Metal)_, or _CPU (Core Graphics)_.             |

### Snow on windows

Crystals land on the top edge of the windows on screen and build up in small
drifts: 3 pt columns, about 9 pt tall at most, spreading sideways once a column
fills. A pile is released when its window is moved quickly, closed, minimised or
made full screen. **Slow melt** turns that release into a gradual fade.

To find the edges, Icefall asks the window server for window **geometry** only.
It never reads titles or contents, so it does **not** need Screen Recording
permission and no permission prompt should ever appear. See §10 if one does.

Settled snow is drawn above windows even when the falling crystals are set to
_Behind windows_. Snow you cannot see, because the window it sits on covers it,
would be pointless; the falling layer still respects your choice.

### Low Power Mode pauses by default

macOS turns Low Power Mode on when the battery is low or the machine is warm.
Drawing snow then is rude, so Icefall stops. On a Mac that keeps Low Power Mode
on all the time this looks like the app is broken, so:

- the **Pause** item in the menu reads _Resume (Low Power Mode)_, saying why it
  is still, and
- **Pause in Low Power Mode** is one click away in the menu and a checkbox in
  Settings. Turn it off to keep the snow falling in that mode.

### It also pauses itself

- Screen asleep, display off, or the Mac going to sleep.
- The session resigning active (fast user switching, lock screen).
- **Reduce Motion** in System Settings → Accessibility → Display: density drops
  to Light with slower drift, so the effect stays calm. This is automatic.

Power, night and idle rules share a 20-second poll, so a change (plugging in, 6 pm
arriving, five idle minutes) takes at most 20 seconds to apply. Screen sleep and
wake are immediate.

---

## 6. Where things live

| Path                                              | What it is                                               |
| ------------------------------------------------- | -------------------------------------------------------- |
| `/Applications/Icefall.app`                       | The app (or wherever you installed it)                   |
| `~/Library/Preferences/com.aryannn.icefall.plist` | Your settings                                            |
| System Settings → General → Login Items           | The login item, only if _Start at login_ is on           |
| `dist/Icefall.app`                                | The freshly built bundle, inside the repo (git-ignored)  |
| `build/icongen`                                   | The icon generator, rebuilt by every build (git-ignored) |

The login item is owned by `SMAppService`, so there is no plist to inspect. Installs
from 1.1 or earlier used `~/Library/LaunchAgents/local.icefall.app.login.plist`;
that file is migrated to Login Items on first launch and removed.

The preference domain changed in 1.2 from `local.icefall.app` to
`com.aryannn.icefall`. On first launch your old settings are copied across once;
the old domain is left alone until you uninstall.

---

## 7. Updating

```sh
cd icefall
git pull            # or download the new ZIP
bash install.sh     # rebuilds, replaces the app, relaunches
```

Your settings and the login item survive: preferences are migrated by bundle
identifier, and `SMAppService` follows the app path.

---

## 8. Uninstalling completely

**The easy way:** _Uninstall Icefall…_ in the menu — it removes the login item,
deletes preferences (both the current and the pre-1.2 domain), and moves the app to
the Trash.

**By hand**, if the app is already gone:

```sh
# stop it, if it is somehow still running
pkill -x Icefall

# remove the preferences
defaults delete com.aryannn.icefall 2>/dev/null
defaults delete local.icefall.app 2>/dev/null      # only if you upgraded from 1.1

# remove a pre-1.2 login agent, if one survived
rm -f ~/Library/LaunchAgents/local.icefall.app.login.plist

# remove the app
rm -rf /Applications/Icefall.app
```

Then open **System Settings → General → Login Items** and remove Icefall if it is
still listed. (macOS usually drops the entry once the app is gone, but it keeps
refusing-to-launch entries around for a while.)

---

## 9. Sharing it with someone else

An ad-hoc signed copy works on the Mac that built it. To hand it to another person
cleanly you need an **Apple Developer ID** certificate. `build-release.sh` does the
whole pipeline — both architectures, hardened runtime, notarization, stapling and a
DMG:

```sh
# once: store the notarization credentials in your keychain
xcrun notarytool store-credentials "icefall-notary" \
  --apple-id you@example.com --team-id TEAMID --password app-specific-password

# every release
ICEFALL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
ICEFALL_NOTARY_PROFILE="icefall-notary" \
bash build-release.sh
```

The script:

1. builds the universal app and checks both slices with `lipo`,
2. signs the Mach-O and then the bundle with `--options runtime --timestamp` (no
   `--deep`, which hides signing mistakes),
3. zips it with `ditto`, submits to `notarytool --wait`, and staples the ticket,
4. creates `dist/Icefall-<version>.dmg` containing the app and an `Applications`
   shortcut, signs the DMG, and runs `spctl` to check that Gatekeeper accepts it.

Ship the DMG. Anyone can drag Icefall into Applications from it.

Without `ICEFALL_SIGN_IDENTITY` the script stops after step 1 with a message saying
what is missing — so it doubles as a "does the release build work" check. To sign
but skip notarization, set `ICEFALL_SKIP_NOTARIZE=1`.

Use an app-specific password for `notarytool`, never your Apple ID password.
**Never** work around Gatekeeper by disabling it.

---

## 10. Troubleshooting

| Symptom                                                     | Cause and fix                                                                                                                                                                                                                                                                                                                        |
| ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `swiftc: command not found` / build stops immediately       | Command Line Tools missing. Run `xcode-select --install`, then retry.                                                                                                                                                                                                                                                                |
| `error: unable to open ... src/main.swift`                  | You ran the script from another folder. `bash build.sh` resolves its own directory, so run it as `bash /path/to/icefall/build.sh`.                                                                                                                                                                                                   |
| `build.sh: x86_64 is missing from the binary`               | The cross-compile failed — scroll up for the `swiftc` error. Building `ICEFALL_ARCHS="$(uname -m)"` isolates it.                                                                                                                                                                                                                     |
| `build.sh: Permission denied`                               | You used `./build.sh` on a ZIP download. Use `bash build.sh`, or `chmod +x build.sh`.                                                                                                                                                                                                                                                |
| No snowflake in the menu bar                                | The icon is hidden if the menu bar is full or a notch is clipping it. Quit other menu-bar apps, or `open -a Icefall` again.                                                                                                                                                                                                          |
| Snowflake is there, no ice on screen                        | Check Low Power Mode first — the **Pause** item will read _Resume (Low Power Mode)_. Then: **Pause on battery** (unplugged), **Night only** (daytime), **Pause** (says _Resume_), **Hide for an hour** (says _Show ice again_). And check you are looking at the desktop: with **Draw → Behind windows** your windows cover the ice. |
| Ice is behind your windows and you want it in front         | **Draw → Above everything**.                                                                                                                                                                                                                                                                                                         |
| Second screen is empty                                      | **Screens → All displays**, and check the per-display switch in Settings.                                                                                                                                                                                                                                                            |
| Snow does not land on windows                               | **Snow on windows** off, or the window is full screen, or it is smaller than 120×60 pt, or it is a panel with a non-zero window level (menus, palettes) — those are ignored on purpose.                                                                                                                                              |
| Piles disappear when I move a window                        | By design: a fast move releases the snow rather than smearing it. Turn on **Slow melt** to fade instead.                                                                                                                                                                                                                             |
| Nothing after logging in                                    | _Start at login_ off, or macOS is waiting for approval: System Settings → General → Login Items.                                                                                                                                                                                                                                     |
| The animation is too subtle or too busy                     | **Settings…** → Amount, Wind, Crystal size. Or turn on **Reduce Motion** in System Settings for a calmer version.                                                                                                                                                                                                                    |
| Battery drain / fan noise                                   | Turn on **Pause on battery** and **Pause when idle**, use **Amount of ice → Light**, and leave **Pause in Low Power Mode** on.                                                                                                                                                                                                       |
| "Cannot be opened because the developer cannot be verified" | See [§3 Gatekeeper](#about-gatekeeper).                                                                                                                                                                                                                                                                                              |
| A permissions dialog appeared                               | It did not come from Icefall. The app requests nothing at all — no Screen Recording, no Accessibility, no network.                                                                                                                                                                                                                   |
| Stale settings after an update                              | `defaults delete com.aryannn.icefall` then relaunch.                                                                                                                                                                                                                                                                                 |

---

## 11. For developers

| File                         | Role                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------- |
| `src/main.swift`             | Entry point, `NSApplication` bootstrap                                                   |
| `src/AppDelegate.swift`      | Menu, overlays, pause rules, idle/low-power monitoring, single-instance guard, uninstall |
| `src/IceWindow.swift`        | The borderless, click-through, transparent window                                        |
| `src/IceView.swift`          | Simulation, window collision, renderer choice, frame pacing, quality governor            |
| `src/SnowParticle.swift`     | Particle and `SnowConfig` types, `SnowEngineChoice`                                      |
| `src/SnowGlyph.swift`        | Shared crystal path geometry                                                             |
| `src/CPUIceRenderer.swift`   | Core Graphics fallback: batched, alpha-quantised drawing                                 |
| `src/MetalIceRenderer.swift` | Instanced Metal renderer; MSL compiled at runtime                                        |
| `src/WindowTracker.swift`    | `CGWindowListCopyWindowInfo` → AppKit coordinates                                        |
| `src/SnowPile.swift`         | Pile physics (`SnowPile`, `PileStore`)                                                   |
| `src/PileView.swift`         | Draws settled snow on its own overlay                                                    |
| `src/SettingsStore.swift`    | Every persisted setting and the 1.1 → 1.2 migration                                      |
| `src/SettingsWindow.swift`   | The settings window                                                                      |
| `src/LoginItem.swift`        | `SMAppService`, plus launch-agent migration                                              |
| `tools/icon.swift`           | Draws every icns size and packs it with `iconutil`                                       |
| `tools/main.swift`           | 39 offscreen checks: simulation, piles, every weather, storm fire, both renderers         |
| `build.sh`                   | Universal build, icon, arch verification, ad-hoc sign                                    |
| `install.sh`                 | Builds, installs, relaunches                                                             |
| `build-release.sh`           | Developer ID, notarization, stapling, DMG                                                |
| `.github/workflows/ci.yml`   | Universal build + render checks on arm64 and Intel                                       |
| `TESTING.md`                 | Manual checklist and known limitations                                                   |

Run the checks the way CI does:

```sh
bash build.sh

swiftc -O -target "arm64-apple-macos13.0" \
  src/SnowParticle.swift src/Weather.swift src/SnowGlyph.swift src/WindowTracker.swift \
  src/SnowPile.swift src/CPUIceRenderer.swift src/MetalIceRenderer.swift \
  src/IceView.swift tools/main.swift -o build/rendercheck
./build/rendercheck     # exits non-zero on the first failure
```

Environment knobs:

| Variable                                           | Effect                                                                |
| -------------------------------------------------- | --------------------------------------------------------------------- |
| `ICEFALL_ARCHS`                                    | `arm64`, `x86_64` or `arm64 x86_64` (default)                         |
| `ICEFALL_MIN_MACOS`                                | Deployment target, default `13.0`                                     |
| `ICEFALL_DEST`                                     | Install folder for `install.sh`                                       |
| `ICEFALL_SIGN_IDENTITY` / `ICEFALL_NOTARY_PROFILE` | Release signing (`build-release.sh`)                                  |
| `ICEFALL_SKIP_NOTARIZE=1`                          | Sign only in `build-release.sh`                                       |
| `ICEFALL_DEBUG=1`                                  | Log the pause decision, frame cost, tracker cost and pile redraw cost |
| `ICEFALL_RENDERER=cpu`                             | Force the Core Graphics path                                          |

Secrets: none are needed to build or run. Release credentials stay in your
keychain and are passed by name.

---

MIT licensed — see [LICENSE](LICENSE).

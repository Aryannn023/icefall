# Installing and using Icefall

Everything you need, from a fresh Mac to snow on your desktop and back off again.
Icefall is a single small menu-bar app: it has no window, no dock icon, no
account, no network access and no dependencies. It draws falling ice on your own
screen and nothing else.

---

## 1. What you need

| | |
| --- | --- |
| **Computer** | Any Mac — Apple silicon (M1/M2/M3/M4) or Intel |
| **System** | macOS 13 Ventura or later |
| **Disk** | ~5 MB for the app, ~200 MB for the build tools if you don't have them |
| **Compiler** | The Swift toolchain from the Xcode **Command Line Tools** (not full Xcode) |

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

> **No Xcode project, no Homebrew, no package manager.** The repo is four Swift
> files, one plist, one build script and one icon generator.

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
chmod +x build.sh install.sh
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

Install it somewhere permanent *before* you turn on **Start at login** — the
login item follows the app bundle, so moving it afterwards is messy.

### About Gatekeeper

`build.sh` signs the app **ad-hoc** (`codesign --sign -`), which is valid on the
machine that built it. Because you built it here, it starts without any prompt.

If you ever see *"Icefall can't be opened because it is from an unidentified
developer"* or *"is damaged"*, it came from a machine that didn't build it. Fix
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
  every display.
- **Click the snowflake** for the menu (§5).
- **Closing and reopening:** the overlay stays until you quit it. Quit from the
  menu (*Quit Icefall*) — the menu-bar icon disappears with it.

---

## 5. Every menu item, explained

| Menu item | Options | What it does |
| --- | --- | --- |
| **Amount of ice** | Light · Medium · Blizzard | 120 / 260 / 420 crystals. Medium is the default. |
| **Draw** | Behind windows · Above everything | *Behind windows* puts the ice just above your desktop icons, so your apps cover it. *Above everything* floats it over every window. |
| **Screens** | All displays · Main display only | Draw on every screen, or only the one with the menu bar. |
| **Start at login** | on/off | Registers a per-user launch agent (`~/Library/LaunchAgents/local.icefall.app.login.plist`) so Icefall returns after you log in. Off by default. |
| **Pause on battery** | on/off | Stops the animation while the Mac is unplugged, saving battery. Off by default — turn it on for a laptop. |
| **Night only (6pm–6am)** | on/off | Draws only between 18:00 and 06:00. Off by default. |
| **Hide for an hour** | → becomes **Show ice again** | Temporary off switch. It comes back by itself after 60 minutes, or immediately if you pick *Show ice again*. |
| **Pause** / **Resume** | | Freezes the animation until you resume. Separate from *Hide*, which hides the overlay. |
| **Uninstall Icefall…** | | Asks for confirmation, removes the login item, deletes the preferences, moves the app to the Trash. |

Everything is remembered between launches (`defaults read local.icefall.app`).

### It also pauses itself

- Screen asleep, display off, or the Mac going to sleep.
- The session resigning active (fast user switching, lock screen).
- **Reduce Motion** in System Settings → Accessibility → Display: density drops
  to Light with slower drift, so the effect stays calm. This is automatic.

All pause rules share a 20-second poll, so a change (plugging in, 6 pm arriving)
takes at most 20 seconds to apply.

---

## 6. Where things live

| Path | What it is |
| --- | --- |
| `/Applications/Icefall.app` | The app (or wherever you installed it) |
| `~/Library/LaunchAgents/local.icefall.app.login.plist` | Login item, only if *Start at login* is on |
| `~/Library/Preferences/local.icefall.app.plist` | Your settings |
| `dist/Icefall.app` | The freshly built bundle, inside the repo (git-ignored) |
| `build/icongen` | The icon generator, rebuilt by every build (git-ignored) |

---

## 7. Updating

```sh
cd icefall
git pull            # or download the new ZIP
bash install.sh     # rebuilds, replaces the app, relaunches
```

Your settings and the login item survive; the bundle path stays the same, so
*Start at login* keeps working.

---

## 8. Uninstalling completely

**The easy way:** *Uninstall Icefall…* in the menu — it cleans up the login item
and preferences, then trashes the app.

**By hand**, if the app is already gone:

```sh
# stop it, if it is somehow still running
pkill -x Icefall

# remove the login item
rm -f ~/Library/LaunchAgents/local.icefall.app.login.plist

# remove the preferences
defaults delete local.icefall.app 2>/dev/null

# remove the app
rm -rf /Applications/Icefall.app
```

Log out and back in (or `launchctl bootout gui/$(id -u)/local.icefall.app.login`)
so macOS forgets the login item.

---

## 9. Sharing it with someone else

An ad-hoc signed copy works on the Mac that built it. To hand it to another
person cleanly you need an **Apple Developer ID** certificate, then:

```sh
# 1. build a release copy
bash build.sh

# 2. sign with your Developer ID, hardened runtime on
codesign --force --deep --options runtime \
  --sign "Developer ID Application: Your Name (TEAMID)" dist/Icefall.app

# 3. zip it (notarytool wants an archive)
ditto -c -k --keepParent dist/Icefall.app dist/Icefall.zip

# 4. notarize and staple
xcrun notarytool submit dist/Icefall.zip --keychain-profile "AC_PASSWORD" --wait
xcrun stapler staple dist/Icefall.app
```

Store the credentials once with
`xcrun notarytool store-credentials "AC_PASSWORD" --apple-id … --team-id … --password …`
(use an app-specific password, never your Apple ID password).

Without that certificate the recipient must strip quarantine themselves
(`xattr -dr com.apple.quarantine /Applications/Icefall.app`) or approve the app
under Privacy & Security. **Never** work around it by disabling Gatekeeper.

---

## 10. Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `swiftc: command not found` / build stops immediately | Command Line Tools missing. Run `xcode-select --install`, then retry. |
| `build.sh: Permission denied` | You used `./build.sh` on a ZIP download. Use `bash build.sh`, or `chmod +x build.sh`. |
| `error: unable to open ... src/main.swift` | You ran the script from another folder. `bash build.sh` resolves its own directory, so run it as `bash /path/to/icefall/build.sh`. |
| No snowflake in the menu bar | The icon is hidden if the menu bar is full or a notch is clipping it. Quit other menu-bar apps, or `open -a Icefall` again. |
| Snowflake is there, no ice on screen | Check **Amount of ice** isn't stuck on a paused state: the menu shows *Resume* when paused, *Show ice again* when hidden for an hour. Also check **Pause on battery** (unplugged) and **Night only** (daytime), and that you're looking at the desktop — with **Draw → Behind windows** your windows cover the ice. |
| Ice is behind your windows and you want it in front | **Draw → Above everything**. |
| Second screen is empty | **Screens → All displays**. |
| Nothing after logging in | *Start at login* off, or the app was moved after it was enabled: turn it off and on again. |
| The animation is too subtle or too busy | **Amount of ice**, or turn on **Reduce Motion** in System Settings for a calmer version. |
| "Cannot be opened because the developer cannot be verified" | See [§3 Gatekeeper](#about-gatekeeper). |
| Fan noise / battery drain | Turn on **Pause on battery** and use **Amount of ice → Light**. Medium is roughly 6% of one core on a 14" display. |
| Stale settings after an update | `defaults delete local.icefall.app` then relaunch. |

Nothing in Icefall asks for Screen Recording, Accessibility, network or any other
permission. If a dialog claims it does, it isn't this app.

---

## 11. For developers

| File | Role |
| --- | --- |
| `src/main.swift` | Entry point, `NSApplication` bootstrap |
| `src/AppDelegate.swift` | Menu bar, settings, login item, pause rules, single-instance guard, uninstall |
| `src/IceWindow.swift` | The borderless, click-through, transparent window |
| `src/IceView.swift` | Particle simulation and batched Core Graphics drawing |
| `tools/icon.swift` | Draws every icns size and packs it with `iconutil` |
| `tools/main.swift` | Offscreen render check — fails if nothing is painted |
| `build.sh` | Builds `dist/Icefall.app`, generates the icon, ad-hoc signs |
| `install.sh` | Builds, installs to `/Applications`, relaunches |
| `.github/workflows/ci.yml` | Builds, lints the plist, checks the icon, runs the render check on every push |

Build, then run the rendering check the same way CI does:

```sh
bash build.sh

swiftc -O -target "$(uname -m)-apple-macos13.0" \
  src/IceView.swift tools/main.swift -o rendercheck
./rendercheck     # exits non-zero if the simulation paints nothing
```

Environment knobs: `MACOS_TARGET` overrides the deployment target
(default `$(uname -m)-apple-macos13.0`), `ICEFALL_DEST` overrides the install
folder.

---

MIT licensed — see [LICENSE](LICENSE).

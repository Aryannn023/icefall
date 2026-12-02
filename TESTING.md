# Testing Icefall 1.2 by hand

What the automated checks cover, what has to be tried on a real machine, and
what is still unverified.

## Automated, every push

`.github/workflows/ci.yml` runs two jobs:

| Job | Runner | What it proves |
| --- | --- | --- |
| `build` | `macos-15` (arm64) | scripts parse, universal build succeeds, `lipo -archs` contains `arm64` **and** `x86_64`, plist lints, icon is generated, `install.sh` produces a runnable bundle, all 17 offscreen checks pass |
| `intel` | `macos-15-intel` (x86_64) | the Intel slice builds and the same 17 checks pass natively |

Run the render check locally:

```sh
bash build.sh
swiftc -O -target "arm64-apple-macos13.0" \
  src/SnowParticle.swift src/SnowGlyph.swift src/WindowTracker.swift \
  src/SnowPile.swift src/CPUIceRenderer.swift src/MetalIceRenderer.swift \
  src/IceView.swift tools/main.swift -o build/rendercheck
./build/rendercheck
```

It prints one line per check and exits non-zero on the first failure. The Metal
check is reported as `note` and skipped on machines without a device; every
other check must pass.

## Manual checklist

Build, install, and work through this once per release. Record the OS version,
the Mac model and the display layout — most of these depend on them.

### Universal binary

- [ ] `lipo -archs dist/Icefall.app/Contents/MacOS/Icefall` prints both `x86_64`
      and `arm64`.
- [ ] On Apple silicon, `open dist/Icefall.app` and confirm in Activity Monitor
      that the process is **not** marked *Intel* (no Rosetta translation).
- [ ] On an Intel Mac (or `arch -x86_64 dist/Icefall.app/Contents/MacOS/Icefall`
      with Rosetta installed), the app starts and draws. Rosetta is a fallback
      test, not proof: architecture-specific bugs only show on real hardware.
- [ ] `codesign --verify --strict dist/Icefall.app` succeeds.

### Window snow

- [ ] Turn on **Snow on windows**. Crystals land on the top edge of an ordinary
      window and accumulate there instead of passing behind it.
- [ ] The pile is widest where the flakes hit and spreads sideways into
      neighbouring columns rather than stacking into a single spike.
- [ ] A pile never exceeds roughly 9 pt in height and does not sink below the
      window's top edge.
- [ ] Drag a window slowly: the pile follows it. Fling it quickly: the pile is
      released and those crystals disappear rather than smearing.
- [ ] Close a window: its pile goes with it.
- [ ] Minimise a window: same.
- [ ] Put a window full screen: it collects nothing (there is no edge to sit on).
- [ ] With two overlapping windows, snow lands on the front one only.
- [ ] Turn on **Slow melt**: piles shrink over a few minutes instead of
      disappearing at once. Turn it off again and confirm piles now vanish when
      released.
- [ ] Toggle **Snow on windows** off: the pile layer disappears immediately and
      no orphaned snow is left on screen.
- [ ] With **Draw → Behind windows**, piles are still visible in front of window
      content — that is deliberate (snow you cannot see is pointless), while the
      falling crystals stay behind.

### Rendering and performance

- [ ] Both **Renderer → Automatic** and **GPU (Metal)** draw smoothly.
- [ ] **Renderer → CPU (Core Graphics)** looks the same and is slower; that is
      expected. `ICEFALL_RENDERER=cpu open dist/Icefall.app` forces the same path
      without touching preferences.
- [ ] At **Medium** on Apple silicon, Activity Monitor shows under 3% CPU.
      Measured here at ~2.0% without window snow and ~3.0% with it on an M4.
- [ ] On Intel, record the CPU figure at Light and Medium. **This is the main
      unverified performance claim.** Target: under 8% at Medium.
- [ ] Sparkle: crystals occasionally glint. It should read as a glint, not a
      flicker.
- [ ] Depth: the scene has near and far crystals; the far ones are smaller and
      dimmer.
- [ ] Resize the display resolution or change scaling: the overlay follows without
      leaving a stale window behind.

### Pause rules

- [ ] **Pause** freezes everything and the item becomes **Resume**.
- [ ] Sleep the display (⌃⇧⏏ or close the lid): on waking, the snow resumes and
      does not jump.
- [ ] Lock the screen, unlock: same.
- [ ] Turn on **Pause on battery**, unplug: snow stops within 20 seconds. Plug
      back in: it resumes.
- [ ] Turn on **Night only (6pm–6am)** during the day: snow stops within 20
      seconds.
- [ ] Turn on Low Power Mode in System Settings → Battery: snow stops and the
      menu says **Resume (Low Power Mode)**. Turn the mode off: snow resumes.
      Then untick **Pause in Low Power Mode** and confirm snow keeps falling in
      that mode.
- [ ] Turn on **Pause when idle** and leave the machine untouched for five
      minutes: snow stops. Move the mouse: it resumes.
- [ ] Fast user switch away and back: the overlay comes back, still click-through.
- [ ] **Reduce Motion** in Accessibility → Display: density drops and drift slows
      without a restart.

### Settings and persistence

- [ ] **Settings…** opens with ⌘, while the app is frontmost, and every control
      changes the snow immediately.
- [ ] Quit and relaunch: amount, wind, crystal size, window snow, slow melt,
      layer, edge, renderer and pause settings are all remembered.
- [ ] Upgrade over a 1.1 install (`local.icefall.app` preferences): density, layer
      and pause choices survive the identifier change, and the old login agent is
      replaced by a Login Items entry.
- [ ] **Keep clear of edges**: the snow layer no longer covers the menu bar or the
      Dock, and clicks in those areas still reach the system.

### Displays

- [ ] Two displays, **Screens → All displays**: snow on both.
- [ ] **Main display only**: snow on one, and the other is clean.
- [ ] In the settings window, untick one display: only that one clears.
- [ ] Unplug the second display: no ghost overlay is left where it used to be.
      Plug it back in: it returns with its own setting.
- [ ] With *Displays have separate Spaces* on, move between Spaces: overlays stay
      on their own Space's desktop.
- [ ] With a display in a different arrangement or above/below another, piles
      appear on the correct window edge (this exercises the CoreGraphics →
      AppKit coordinate flip).

### Login item and uninstall

- [ ] **Start at login** on: System Settings → General → Login Items lists
      Icefall. Log out and back in: it starts.
- [ ] If macOS asks for approval, the app says so instead of silently doing
      nothing.
- [ ] Move the app to another folder while the login item is on, then log in: it
      still starts (this is what `SMAppService` buys over the old launch agent).
- [ ] **Uninstall Icefall…**: confirms, removes the login item, clears
      preferences, moves the app to the Trash, quits.
- [ ] After uninstalling, `defaults read com.aryannn.icefall` fails and
      `~/Library/LaunchAgents/local.icefall.app.login.plist` is gone.

### Release

- [ ] `bash build-release.sh` without credentials stops after the universal build
      with a message explaining what to set — and exits non-zero, because no
      release was produced.
- [ ] With a Developer ID and `ICEFALL_NOTARY_PROFILE` set, the script signs,
      notarizes, staples, builds `dist/Icefall-<version>.dmg`, and
      `spctl -a -vv -t install` accepts the DMG.
- [ ] Open the DMG on a machine that did not build it: it opens without a
      Gatekeeper warning, has an Applications shortcut, and the app runs after
      being dragged in.

## Known limitations

- **No Intel hardware was available.** The `x86_64` slice compiles and passes all
  offscreen checks (including under the `intel` CI job), but nobody has watched it
  run on an Intel Mac. The CPU figure for Intel in this document is a target, not
  a measurement.
- **Notarization is untested.** There is no Developer ID certificate or
  `notarytool` keychain profile in this project, so the signing/notarizing half of
  `build-release.sh` has been written and syntax-checked but never executed end to
  end. The unsigned path and the DMG creation have.
- **No Sparkle updater.** Updating is `git pull && bash install.sh`.
- **No weather-linked scenes.** The optional "snow when it snows outside" mode was
  not built: it needs a network service, an API key and a privacy trade-off that
  the rest of the app deliberately avoids.
- **Window snow is geometry-only.** It does not read window titles or contents, so
  it needs no Screen Recording permission; the cost is that a full-screen window is
  treated as full screen whatever it contains.
- **Piles are above windows by design.** With *Draw → Behind windows* the falling
  crystals sit behind your apps but settled snow does not, because snow hidden
  behind the window it is sitting on would be invisible. This is documented in
  `AppDelegate.pileLevel`.
- **The dock and menu bar are avoided, not measured.** *Keep clear of edges* uses
  `visibleFrame`; on a display with an auto-hiding Dock the reserved strip is
  still excluded.
- **Low Power Mode pauses by default.** On a machine that keeps LPM on, Icefall
  looks switched off until you untick it. That is intentional, and the menu says
  so; the setting persists.

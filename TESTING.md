# Testing Icefall 1.5 by hand

What the automated checks cover, what has to be tried on a real machine, and
what is still unverified.

## Automated, every push

`.github/workflows/ci.yml` runs two jobs:

| Job     | Runner                    | What it proves                                                                                                                                                                                  |
| ------- | ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `build` | `macos-15` (arm64)        | scripts parse, universal build succeeds, `lipo -archs` contains `arm64` **and** `x86_64`, plist lints, icon is generated, `install.sh` produces a runnable bundle, all 78 offscreen checks pass |
| `intel` | `macos-15-intel` (x86_64) | the Intel slice builds and the same 78 checks pass natively                                                                                                                                     |

Run the render check locally:

```sh
bash build.sh
swiftc -O -target "arm64-apple-macos13.0" \
  src/SnowParticle.swift src/Weather.swift src/SnowGlyph.swift src/WindowTracker.swift \
  src/SnowPile.swift src/Cleaner.swift src/FocusSession.swift \
  src/CPUIceRenderer.swift src/MetalIceRenderer.swift src/IceView.swift \
  tools/main.swift -o build/rendercheck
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
      that the process is **not** marked _Intel_ (no Rosetta translation).
- [ ] On an Intel Mac (or `arch -x86_64 dist/Icefall.app/Contents/MacOS/Icefall`
      with Rosetta installed), the app starts and draws. Rosetta is a fallback
      test, not proof: architecture-specific bugs only show on real hardware.
- [ ] `codesign --verify --strict dist/Icefall.app` succeeds.

### Window snow

- [ ] Turn on **Snow on windows**. Crystals land on the top edge of an ordinary
      window and accumulate there instead of passing behind it.
- [ ] The pile is widest where the flakes hit and spreads sideways into
      neighbouring columns rather than stacking into a single spike.
- [ ] A pile never exceeds roughly 20 pt in height and does not sink below the
      window's top edge.
- [ ] With two overlapping windows, snow only accumulates on the front window's
      exposed top-edge segments; the part of the back window hidden behind the
      front one stays clear (occlusion).
- [ ] Drag a window slowly over another: the pile follows the dragged window and
      the occluded segments of the window behind stay empty.
- [ ] Resize a window: the pile resamples to the new width without losing its
      shape or crashing.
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

### Snow on the Dock and screen bottom

- [ ] Turn on **Snow on Dock** with the Dock at the bottom: crystals settle on the
      Dock's top edge and on the bottom edge of the display.
- [ ] **Dock width** slider narrows the Dock surface; snow beside it falls to the
      screen bottom instead.
- [ ] **Dock top adjustment** nudges the settle line up or down to match the Dock.
- [ ] **Show Dock edge** draws a thin green line where the app thinks the Dock top
      is; toggle it off and the line disappears.
- [ ] Move the Dock to the left or right: no Dock pile appears, and snow settles on
      the screen bottom only (no error).
- [ ] Turn on Dock auto-hide: same fallback, and a Dock pile that existed is
      released.
- [ ] Two displays: the Dock surface appears on the primary display only; both
      displays get a bottom-of-screen surface.
- [ ] Unplug the Dock display or change resolution: any Dock snow is released and
      no ghost pile is left.
- [ ] With **Keep clear of edges** on, the overlay no longer covers the Dock, so
      Dock snow is not visible there — documented, not a bug.

### Cleaner

- [ ] **Run Cleaner** in the menu: a small plow appears at the bottom, drives along
      the Dock, then up each window's top edge, lowering the piles as it passes.
- [ ] The plow flicks a few crystals back into the air while it works.
- [ ] When it finishes it drives off-screen and disappears; new snow settles again.
- [ ] **Run Cleaner** is disabled while a run is active, then re-enables.
- [ ] **Settings → Cleaner → Automatic cleaner**: with it on, the plow runs on the
      chosen interval (45 s–5 min) once enough snow has settled.
- [ ] While the plow is on a window, drag that window: the plow follows its edge
      without crashing, and finishes or moves on.
- [ ] Close the window under the plow: it moves to the next edge and finishes cleanly.
- [ ] The plow draws the same with **Renderer → GPU (Metal)** and **CPU** (it lives on
      the pile overlay, not the falling-snow layer).

### Snowballs and snowmen

- [ ] **Settings → Interaction mode** is **Hold Option key** by default.
- [ ] Hold Option and drag the pointer through a settled pile on a window edge: a
      ball forms and grows as it rolls, and the pile columns it passed through
      shrink.
- [ ] Hold Option, click a ball, drag it, and release: it falls with gravity and
      rests on the window edge, the Dock, or the screen bottom.
- [ ] Toss a ball: it keeps the throw's velocity, flies, and settles.
- [ ] Drag a ball with a window: if the window moves out from under it or closes,
      the ball falls to the next surface.
- [ ] Make three balls of clearly different sizes and stack them (large bottom,
      medium, small top): they turn into a snowman with eyes, nose and scarf.
- [ ] Hold Option and flick the pointer quickly through snow: loose snow is
      brushed off.
- [ ] **Menu → Clear Objects** removes every ball, snowman and tree.
- [ ] Quit and relaunch: no stray ball/snowman remains and the monitors are gone
      (no crash, normal app behaviour).
- [ ] Balls and snowmen draw the same with **Renderer → GPU (Metal)** and **CPU**.

### Interaction modes and title bars

- [ ] Drag a window by its title bar straight through a snow pile with **no
      Option**: the window moves, the pile stays, and no ball is gathered or
      brushed.
- [ ] Repeat in **Interaction → Always on**: still nothing starts in the top 40 pt
      of a tracked window without Option.
- [ ] Hold Option and drag through the snow: a ball forms and grows.
- [ ] With **Always on**, gather and drag a ball without Option. With **Off**,
      nothing responds even with Option.
- [ ] Hold Option, start dragging a ball, then release Option while still moving:
      the ball is released where the cursor is, it falls/settles, and the overlay
      stops accepting the mouse immediately — the next click goes to the app below.
- [ ] **Click-through**: in Safari, Finder and a text editor, with Option not held,
      selecting text, clicking links, dragging icons and scrolling all behave
      normally even when the pointer is over a ball or a window's top edge.
- [ ] Hover a ball with Option held: the overlay accepts the mouse; release Option
      without clicking and, within a fraction of a second, clicks pass through
      again.
- [ ] The menu title reads **Interaction: Hold Option** (or Always on / Off) and
      the current mode has a checkmark.

### Reduce Motion

- [ ] Turn on **System Settings → Accessibility → Display → Reduce motion**. With
      **Follow Reduce Motion** on (the default), within a second the crystal count
      roughly halves, the overlay stays at 30 fps, sparkle twinkles stop, and hail
      has no new lightning strikes or flames. Run the cleaner: it still clears snow
      but flicks no crystals back into the air.
- [ ] Turn Reduce Motion off: density and twinkle return without a restart.
- [ ] Turn **Follow Reduce Motion** off while the system setting is on: Icefall
      ignores it and runs normally.
- [ ] Switching **Follow Reduce Motion** does not restart or jump the snow.

### Diwali

- [ ] **Weather → Diwali** switches the falling weather without a relaunch:
      golden sparks and marigold petals fall slowly and shimmer. Snow piles do
      not grow, because Diwali sparks do not settle.
- [ ] Diyas appear on the **visible** top edges of ordinary windows, evenly
      spaced. At most six sit on one window and no more than 24 across the
      display.
- [ ] Move a window: its diyas follow the edge. Resize it: they respace.
      Close it: they disappear with it.
- [ ] Put one window in front of another: diyas on the back window appear only on
      the exposed part of its edge, never in the covered gap.
- [ ] **Clear Objects** removes diyas along with snowballs, snowmen and trees.
      Toggle **Diwali Diyas** off and on: they return.
- [ ] Try to drag a diya with Option held: nothing happens. Diwali leaves the
      Phase A interaction rules and click-through alone.
- [ ] **Rangoli** off by default. Turn it on: a warm geometric petal band appears
      at the bottom of the screen, or just above a bottom Dock. Move the Dock to
      the side: the band falls back to the screen bottom.
- [ ] Turn on **Christmas Lights** with Diwali selected: the window-edge strand
      uses warm marigold, gold, red and white bulbs instead of the Christmas
      colours.
- [ ] **Renderer → CPU (Core Graphics)** and **GPU (Metal)** both paint sparks,
      petals, diyas, rangoli and the warm strand; switch between Snow and Diwali
      repeatedly and confirm no stale snow piles or diyas remain.
- [ ] Two displays: both get the Diwali weather; diyas follow windows on each;
      the rangoli is at the Dock top on the primary display and the screen bottom
      on the other.
- [ ] Reduce Motion on: the shimmer, petal flutter, flames and rangoli stop
      moving; the particles still fall. Turn it off: the shimmer and flames
      resume without a relaunch.
- [ ] Turn Reduce Motion on mid-session: existing Diwali particles stop
      shimmering (their phase freezes) and the flames calm.
- [ ] Activity Monitor at Medium with Diwali and diyas on, no windows moving:
      CPU stays around 3% or below on Apple silicon. Note the Mac model and
      whether Low Power Mode is on.

### Focus Snow

- [ ] Temporarily set **Settings → Focus Snow → Focus length** to **1 minute**.
      **Start Focus**: the menu bar shows **1m**, the snow starts at the chosen
      amount and visibly increases over the minute, and window/Dock drifts are
      allowed to grow past the normal 20 pt cap.
- [ ] **Pause Focus** mid-session: the countdown and the snow ramp freeze; the
      menu title stops changing. **Resume Focus** continues with the remaining
      time.
- [ ] Sleep the Mac mid-session (close the lid) and wake after the focus end:
      the session has moved to the break (or to idle if the break also elapsed),
      the plow has run, and the snow is gentle.
- [ ] Let a focus end with **Auto-clear** on: the plow drives across the Dock and
      window edges, then the snow settles at the gentle break level.
- [ ] Turn **Auto-clear** off and repeat: no plow at the break, but the snow still
      drops to the gentle level.
- [ ] **Skip Break**: the break ends and the next focus starts at the normal
      amount.
- [ ] **Stop Focus**: normal weather returns and the menu-bar minutes disappear.
- [ ] Quit mid-session and relaunch: Icefall starts idle with normal weather; the
      old session does not resume.
- [ ] **Show time** off: no minutes in the menu bar, but the session still runs.
- [ ] **Sound** off (default): no sound at a transition. Turn it on: a system
      sound plays at the focus end and at the break end.
- [ ] Complete four 1-minute focus sessions (set **Long break length** to 2
      minutes): the fourth break is the long one.
- [ ] Change displays mid-session: the overlays rebuild and the countdown
      continues correctly.
- [ ] With Reduce Motion on, the break plow still clears the snow but flicks no
      crystals; the timer and the gentle snow still work.
- [ ] Open Settings on a small display: the window scrolls, and every section
      (including Focus Snow) is reachable.

### Christmas lights and trees

- [ ] **Menu → Christmas Lights** is off by default. Turn it on: a strand of
      coloured bulbs appears along each window's top edge, hanging below the edge.
- [ ] Move a window: the strand follows it. Resize it: the strand resamples.
- [ ] Put a window in front of another: the hidden part of the back window's strand
      is not drawn (occlusion), matching the snow piles.
- [ ] Close a window: its strand disappears. Turn **Christmas Lights** off: every
      strand goes immediately.
- [ ] **Menu → Add Christmas Tree** places a decorated tree (pot, trunk, three
      green tiers, star and baubles) near the bottom of each display.
- [ ] Drag the tree onto a window's top edge: it snaps there and stays upright.
- [ ] Drag that window: the tree follows its edge. Drag the tree onto the Dock: it
      stays on the Dock edge.
- [ ] Close the window under the tree: the tree drops to the nearest surface rather
      than floating.
- [ ] **Clear Objects** removes the tree along with any snowballs and snowmen.
- [ ] Trees and lights draw the same with **Renderer → GPU (Metal)** and **CPU**
      (they live on the pile overlay).

### Dock icon, Settings and first launch

- [ ] Fresh preferences (`defaults delete com.aryannn.icefall`, relaunch): the
      Settings window opens by itself on first launch. Quit and relaunch: it does
      not open again.
- [ ] **Settings…** and ⌘, bring the window to the front reliably, even while
      another app is frontmost.
- [ ] **Settings → Show Dock icon** off (default): no Dock icon, only the menu bar.
- [ ] Turn it on: an Icefall icon appears in the Dock and in ⌘-Tab immediately, no
      relaunch. Clicking the Dock icon with no window open brings Settings back.
- [ ] Turn it off again: the Dock icon disappears immediately and ⌘-Tab no longer
      lists Icefall.
- [ ] Quit and relaunch: the Dock icon choice is remembered.

### Energy Saver and full-screen

- [ ] Turn on Low Power Mode with **Pause in Low Power Mode** off: the snow keeps
      falling with noticeably fewer crystals and stays smooth at 30 fps.
- [ ] Open a full-screen app (a video, a game, a full-screen browser window): the
      snow stops within a couple of seconds. Leave full screen: it resumes.
- [ ] With a normal maximised window (menu bar still visible), the snow keeps
      falling; only a true full-screen window pauses it.
- [ ] A full-screen app on one display pauses the overlays on every display.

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
- [ ] **Reduce Motion** in Accessibility → Display: density drops, drift slows,
      sparkle/lightning/cleaner flicks stop, and the overlay stays at 30 fps,
      without a restart. Untick **Follow Reduce Motion** and confirm Icefall
      ignores the system setting.

### Settings and persistence

- [ ] **Settings…** opens with ⌘, while the app is frontmost, and every control
      changes the snow immediately.
- [ ] Quit and relaunch: amount, wind, crystal size, window snow, slow melt,
      layer, edge, renderer, pause, Diwali and Focus Snow settings are all
      remembered.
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
- [ ] With _Displays have separate Spaces_ on, move between Spaces: overlays stay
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

- [ ] `dist/Icefall.app/Contents/Info.plist` reports `CFBundleShortVersionString`
      **1.5** and `CFBundleVersion` **6**.
- [ ] `bash build.sh` prints `Architectures: x86_64 arm64`; deliberately build with
      `ICEFALL_ARCHS=arm64` and confirm the resulting bundle has one slice (the
      check is per requested architecture).
- [ ] `grep -rE "URLSession|NSURLConnection|Analytics|paywall|licen[cs]e.?check|StoreKit" src tools`
      finds nothing but the copyright string in `Info.plist`; there is no payment,
      licence, network or analytics code in the app.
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
- **Piles are above windows by design.** With _Draw → Behind windows_ the falling
  crystals sit behind your apps but settled snow does not, because snow hidden
  behind the window it is sitting on would be invisible. This is documented in
  `AppDelegate.pileLevel`.
- **The dock and menu bar are avoided, not measured.** _Keep clear of edges_ uses
  `visibleFrame`; on a display with an auto-hiding Dock the reserved strip is
  still excluded.
- **Low Power Mode pauses by default.** On a machine that keeps LPM on, Icefall
  looks switched off until you untick it. That is intentional, and the menu says
  so; the setting persists.

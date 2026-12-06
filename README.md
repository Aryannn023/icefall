# Icefall

Falling ice over your Mac desktop. A small menu-bar app — no window, nothing to open —
that draws slow, drifting ice crystals on top of your wallpaper, behind your windows,
and (if you want) piled up on their top edges. It stays out of the Dock unless you ask
for an icon there.

![Icefall: ice crystals drifting down over a moonlit winter wallpaper](assets/icefall.gif)

_The app's own simulation and Metal renderer, drawn over a plain night wallpaper
(12 fps)._

## Focus Snow

Icefall can be a focus timer that shows its progress on the desktop. **Start Focus**
begins a 25-minute session: the snowfall multiplier rises smoothly from your chosen
amount to about 1.8×, and settled drifts are allowed to grow from the normal 20 pt cap
toward 28 pt. When the focus ends, a 5-minute break starts and, with **Auto-clear** on,
the plow runs along the Dock and window edges; the snow then drops to a gentle 45% for
the break. Every fourth focus session takes a 15-minute long break. **Pause Focus**
freezes both the clock and the ramp, **Skip Break** starts the next focus immediately,
and **Stop Focus** returns the weather to normal.

While a session exists, the menu bar shows the remaining minutes next to the snowflake
(for example **18m**). All timing is absolute (`Date`-based), so sleeping the Mac, a slow
timer tick or a display change cannot make it drift: on wake it catches up, moves to the
break, or finishes if the break also elapsed. Quitting ends the session, so the next
launch starts with normal weather. There is no network use and no notification permission.
The optional system sound at a transition is off by default (`NSSound`); the visual cue is
the break plow.

**Settings → Focus Snow** sets the focus length (1–180 min), break length (1–60 min) and
long-break length (1–120 min), and turns **Auto-clear**, **Show time** and **Sound** on
or off. A long break follows every four completed focus sessions.

## Hail with Lightning (Phase D)

Icefall 1.6 introduces a new storm weather mode: **Hail with lightning**.

### What's new

- **Realistic lightning:** Each strike generates a unique jagged channel using recursive
  midpoint displacement, with downward-forking branches that taper from core to tip.
  Width tapering makes the core thicker and the tips thinner.
- **Animation timeline:** Stepped leader (70 ms), return stroke (instant brightening),
  1-3 re-strikes (250 ms apart), and a 300 ms afterglow fade.
- **Screen illumination:** A full-screen cool-white/blue flash peaks with each return
  stroke and re-strike. Intensity is user-configurable (0-100%, default ~60%). A soft
  8-10% vignette darkens the screen while Hail is active.
- **Hailstones:** Small ice pellets (white-blue, slightly translucent) fall fast at a
  steep wind-driven angle with short motion streaks. They bounce 1-2 times at the screen
  bottom, window edges, or Dock with small spark bursts, then vanish (no piling up).
  Light rain streaks drift along the screen top, brightening during flashes.
- **Optional thunder:** Synthesized via AVAudioEngine (filtered noise burst with low-pass
  sweep, 0.3-3 s delay based on strike distance). Off by default.
- **Reduce Motion:** Shows a single soft bolt with gentle fade; no full-screen flicker.
- **Settings:** Flash intensity slider (0-100%, default ~60%), "Thunder sound" toggle,
  "Fires from strikes" toggle (never more than 3 concurrent fires).
- **Menu:** "Strike Lightning Now" triggers an immediate hail strike.

### How to use

Select **Weather → Hail** in the menu, or the "Strike Lightning Now" item for an
instant strike. Adjust flash intensity and thunder in **Settings → Weather**.

### Performance

The lightning system is designed to be cheap: geometry is generated once per strike
as pure functions, the flash layer is a single CALayer, and the particle system reuses
existing infrastructure. Idle CPU usage during active Hail stays under ~3% on Apple silicon.

## Install

```sh
git clone https://github.com/Aryannn023/icefall.git
cd icefall
```

### Gatekeeper workaround (macOS)

Since Icefall is not notarized by Apple, the first launch will be blocked. Right-click
the `Icefall.app` icon and select **Open** from the context menu. In the dialog that
appears, click **Open** again. After this, Icefall will launch normally and remember
your choice.

### Build from source

```sh
# Install dependencies
brew install swift

# Build
cd icefall
bash build.sh

# Install
bash install.sh
```

The app is signed with a development certificate only; it runs on macOS 13+ with Apple
silicon or Intel.

## Privacy

Icefall is completely offline. It does not:

- Connect to any network servers
- Send or collect usage data
- Include analytics, advertising, or tracking code
- Require accounts, licence keys, or trials
- Access microphone, camera, or location

All weather rendering happens entirely on your Mac using only Apple frameworks
(`CoreAnimation`, `CoreGraphics`, `Metal`). No data leaves your machine.

## License

Icefall is released under the [MIT License](LICENSE). See `LICENSE` for details.

## Credits

Created by Aryannn023. Icefall is maintained as a free, open-source project with no
planned paid features, subscriptions, or licence keys.
README rewritten

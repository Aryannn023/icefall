# Icefall

Falling ice over your Mac desktop. A small menu-bar app — no window, nothing to
open — that draws slow, drifting ice crystals on top of your wallpaper, behind your
windows, and (if you want) piled up on their top edges. It stays out of the Dock
unless you ask for an icon there.

![Icefall: ice crystals drifting down over a moonlit winter wallpaper](assets/icefall.gif)

_The app's own simulation and Metal renderer, drawn over a plain night wallpaper
(12 fps)._



## Hail with Lightning (Phase D)

Icefall 1.6 introduces a new storm weather mode: **Hail with lightning**.

### What's new

- **Realistic lightning:** Each strike generates a unique jagged channel using
  recursive midpoint displacement, with downward-forking branches that taper
  from core to tip. Width tapering makes the core thicker and the tips thinner.
- **Animation timeline:** Stepped leader (70 ms), return stroke (instant brightening),
  1-3 re-strikes (250 ms apart), and a 300 ms afterglow fade.
- **Screen illumination:** A full-screen cool-white/blue flash peaks with each
  return stroke and re-strike. Intensity is user-configurable (0-100%, default ~60%).
  A soft 8-10% vignette darkens the screen while Hail is active.
- **Hailstones:** Small ice pellets (white-blue, slightly translucent) fall fast
  at a steep wind-driven angle with short motion streaks. They bounce 1-2 times
  at the screen bottom, window edges, or Dock with small spark bursts, then vanish
  (no piling up). Light rain streaks drift along the screen top, brightening
  during flashes.
- **Optional thunder:** Synthesized via AVAudioEngine (filtered noise burst with
  low-pass sweep, 0.3-3 s delay based on strike distance). Off by default.
- **Reduce Motion:** Shows a single soft bolt with gentle fade; no full-screen
  flicker.
- **Settings:** Flash intensity slider (0-100%, default ~60%), "Thunder sound"
  toggle, "Fires from strikes" toggle (never more than 3 concurrent fires).
- **Menu:** "Strike Lightning Now" triggers an immediate hail strike.

### How to use

Select **Weather → Hail** in the menu, or the "Strike Lightning Now" item for an
instant strike. Adjust flash intensity and thunder in **Settings → Weather**.

### Performance

The lightning system is designed to be cheap: geometry is generated once per strike
as pure functions, the flash layer is a single CALayer, and the particle system
reuses existing infrastructure. Idle CPU usage during active Hail stays under
~3% on Apple silicon.

## Focus Snow
# Changelog

Notable changes to Icefall. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are simple
`major.minor` pairs.

## 1.2 — 2026-12-02

Icefall now runs natively on both kinds of Mac, settles snow on the windows you
have open, draws through the GPU, and ships through a reproducible release script.

### Added

- **Universal binary.** `build.sh` compiles once per architecture
  (`arm64-apple-macos13.0`, `x86_64-apple-macos13.0`) and merges the results with
  `lipo`. The build fails if either slice is missing. Whatever your Mac is, it runs
  natively — no Rosetta.
- **Snow on windows.** Crystals land on the top edge of the windows on screen and
  build up in piles: 3 pt columns, capped at 9 pt high, spreading sideways into
  their neighbours when a column fills. Piles are released when the window moves
  quickly, closes, is minimised or goes full screen, and (optionally) melt away
  slowly over a couple of minutes.
- **Settings window** (**Settings…**, ⌘,): amount, wind, crystal size, snow on
  windows, slow melt, layer, keep clear of the menu bar and Dock, per-display
  switches, start at login, pause when idle, pause in Low Power Mode and the
  renderer choice. Every control applies live.
- **Metal renderer.** Instanced sprites, six draw calls for the whole screen
  (three crystal kinds × two depths), with a sprite atlas built at runtime. The
  original Core Graphics path stays as a fallback and as a **Renderer** option.
- **Adaptive quality.** If frames cost too much — an old integrated GPU, a large
  external display — the particle budget steps down and later recovers.
- **Pause when idle** (5 minutes without input).
- **Pause in Low Power Mode**, on by default. macOS turns that mode on when the
  battery is low or the machine is hot; drawing snow then is rude. The menu shows
  *Resume (Low Power Mode)* so a still desktop never looks like a bug.
- **Per-display control** through the settings window; the display identifiers are
  CoreGraphics UUIDs, so they survive replugging and rearranging.
- **`build-release.sh`**: universal build → Developer ID signature with hardened
  runtime → `notarytool` → `stapler` → compressed DMG with an Applications
  shortcut, then a Gatekeeper assessment.
- `CHANGELOG.md`, `TESTING.md`.

### Changed

- **Bundle identifier** is now `com.aryannn.icefall` (was `local.icefall.app`),
  with `LSApplicationCategoryType` and a copyright string. Existing settings are
  copied from the old preference domain once, on first launch.
- **Login item** uses `SMAppService.mainApp` instead of a hand-written launch
  agent, so moving the app no longer leaves a stale agent behind. An existing
  `local.icefall.app.login.plist` is migrated on launch and kept if migration
  fails.
- **Frame pacing** is 30 Hz, capped to 24 Hz on 30 Hz displays. Full-screen
  compositing, not the simulation, dominates the cost; snow at 30 Hz is
  indistinguishable from 60.
- The **window tracker** refreshes at 6.7 Hz and the pile overlay redraws at
  15 Hz. `CGWindowListCopyWindowInfo` costs about 2 ms per call, so it does not
  belong in the frame loop.
- The old grey disc behind large crystals was replaced by a soft bloom (1.1).
- The menu gained *Snow on windows*, *Settings…* and *Pause in Low Power Mode*.

### Performance

Measured on this machine (Apple M4, macOS 27.2, one built-in display), 20-second
samples of `ps -o time=` with Low Power Mode overridden, arm64 slice:

| Configuration | CPU (one core) |
| --- | --- |
| Light | ~1.9% |
| Medium | ~2.0% |
| Medium + snow on windows | ~3.0% |
| Blizzard + snow on windows | ~3.2% |

The target was under 3% at Medium on Apple silicon. Light and Medium cost almost
 the same: compositing a full-screen transparent overlay is the floor, and the
crystal count barely moves it. **There is no Intel measurement yet** — see
`TESTING.md`.

### Fixed

- `CADisplayLink` is only used inside an availability check for macOS 14+, so the
  macOS 13 target is honest; macOS 13 falls back to a `Timer`.
- The settings migration compares against the stored preference domain rather
  than `object(forKey:)`, which returns registered defaults and made every key
  look already set.
- A crystal is only tested against windows that exist, instead of walking an
  empty list every frame.

### Known limitations

- No code signing or notarization credentials are included, so `build-release.sh`
  stops after the universal build unless `ICEFALL_SIGN_IDENTITY` and
  `ICEFALL_NOTARY_PROFILE` are set. See `TESTING.md`.
- The Intel slice builds and passes the offscreen checks, but has not been run on
  Intel hardware by the author.
- No Sparkle updater and no weather-linked scenes (both optional in the brief).
- Window snow reads window geometry only. It never reads window titles or
  contents and needs no Screen Recording permission, so it works on windows it
  cannot see into, but it cannot tell a full-screen video from any other
  full-screen window.

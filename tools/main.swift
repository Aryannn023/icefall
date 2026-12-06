import AppKit
import CoreGraphics

// Offscreen checks. Everything here runs without a visible window, so CI can
// prove that the simulation draws, that snow settles on window edges correctly,
// and that the Metal path compiles and paints on this machine.

var failures: [String] = []

func check(_ name: String, _ passed: Bool, _ detail: String = "") {
    if passed {
        print("ok    \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    } else {
        print("FAIL  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        failures.append(name)
    }
}

func architectureName() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { raw in
        let bytes = raw.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}

print("Icefall checks (\(architectureName()))")

// MARK: - 1. Core Graphics render

let width = 900
let height = 600

func makeView(_ config: SnowConfig) -> IceView {
    IceView(
        frame: NSRect(x: 0, y: 0, width: width, height: height),
        screen: nil,
        config: config,
        pileStore: nil,
        animated: false
    )
}

/// Draws a view offscreen with Core Graphics and counts the pixels it painted.
func paintedPixels(of view: IceView) -> (painted: Int, maxAlpha: Int)? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: width * 4,
        bitsPerPixel: 32
    ), let context = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    view.draw(view.bounds)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    var painted = 0
    var maxAlpha = 0
    for index in stride(from: 3, to: width * height * 4, by: 4) {
        let alpha = Int(data[index])
        if alpha > 0 { painted += 1 }
        if alpha > maxAlpha { maxAlpha = alpha }
    }
    return (painted, maxAlpha)
}

var config = SnowConfig()
config.engine = .cpu // force the fallback so this check exercises it everywhere

let view = makeView(config)
for _ in 0..<180 {
    view.advance(1.0 / 60.0)
}

if let pixels = paintedPixels(of: view) {
    check(
        "CPU render paints",
        pixels.painted > 500 && pixels.maxAlpha > 100,
        "particles=\(view.particleCount) painted=\(pixels.painted) maxAlpha=\(pixels.maxAlpha)"
    )
} else {
    check("CPU render bitmap", false, "could not create a bitmap context")
}

// MARK: - 1b. Weather shapes

// Every weather has to paint on its own: a shape missing from either renderer
// would otherwise only show up as an empty desktop.
for weather in Weather.allCases {
    var weatherConfig = SnowConfig()
    weatherConfig.engine = .cpu
    weatherConfig.weather = weather
    let weatherView = makeView(weatherConfig)
    for _ in 0..<120 {
        weatherView.advance(1.0 / 60.0)
    }
    if let pixels = paintedPixels(of: weatherView) {
        check(
            "CPU paints \(weather.title)",
            pixels.painted > 200,
            "particles=\(weatherView.particleCount) painted=\(pixels.painted)"
        )
    } else {
        check("CPU bitmap for \(weather.title)", false, "could not create a bitmap context")
    }
}

// The bolt never joins the particle array, so it needs its own check.
var strikeConfig = SnowConfig()
strikeConfig.engine = .cpu
strikeConfig.weather = .hail
let strikeView = makeView(strikeConfig)
for _ in 0..<30 {
    strikeView.advance(1.0 / 60.0)
}
strikeView.strikeLightning()
if let pixels = paintedPixels(of: strikeView) {
    check("CPU paints lightning", pixels.painted > 400, "painted=\(pixels.painted)")
} else {
    check("CPU bitmap for lightning", false, "could not create a bitmap context")
}

// MARK: - 1c. The hail storm

// A strike every five seconds, its tip on the bottom edge, a fire lit there, the
// rain putting that fire out over eight seconds, and smoke left where it stopped.
var stormConfig = SnowConfig()
stormConfig.engine = .cpu
stormConfig.weather = .hail
let stormView = makeView(stormConfig)

func stormShapes(_ view: IceView) -> [ParticleShape] {
    view.renderParticles.map(\.shape)
}

for _ in 0..<240 { stormView.advance(1.0 / 60.0) } // four seconds
check(
    "hail holds its first strike until five seconds",
    !stormShapes(stormView).contains(.bolt),
    "after 4 s: fires=\(stormView.fireCount)"
)

for _ in 0..<90 { stormView.advance(1.0 / 60.0) } // to 5.5 seconds
let boltParticle = stormView.renderParticles.first { $0.shape == .bolt }
check("hail strikes at five seconds", boltParticle != nil)
check(
    "the strike lights a fire",
    stormView.fireCount == 1 && stormShapes(stormView).contains(.flame),
    "fires=\(stormView.fireCount) effects=\(stormView.effectCount)"
)
if let boltParticle {
    let tip = boltParticle.y + boltParticle.size * SnowGlyph.boltSpan * 0.5
    check(
        "the bolt reaches the bottom edge",
        abs(tip - stormView.bounds.height) < 0.5,
        "tip=\(Int(tip)) height=\(Int(stormView.bounds.height))"
    )
} else {
    check("the bolt reaches the bottom edge", false, "no bolt on screen")
}

// One fire on its own, with the automatic strikes off, so the eight seconds are
// not mixed up with the next bolt's flames.
let oneFire = makeView(stormConfig)
oneFire.automaticStrikes = false
oneFire.strikeLightning()
for _ in 0..<60 { oneFire.advance(1.0 / 60.0) } // one second of burning
check(
    "the fire is still burning a second in",
    oneFire.fireCount == 1 && stormShapes(oneFire).contains(.flame),
    "fires=\(oneFire.fireCount) effects=\(oneFire.effectCount)"
)
for _ in 0..<492 { oneFire.advance(1.0 / 60.0) } // to 9.2 seconds
let lateShapes = stormShapes(oneFire)
check(
    "rain puts the fire out by eight seconds",
    oneFire.fireCount == 0 && !lateShapes.contains(.flame),
    "fires=\(oneFire.fireCount) effects=\(oneFire.effectCount)"
)
check(
    "smoke is left where the fire stopped",
    lateShapes.contains(.smoke),
    "effects=\(oneFire.effectCount)"
)

// The fire and smoke follow the height of the screen, so a 27-inch display does not
// get the same small campfire a laptop does.
func averageFlameSize(_ view: IceView) -> CGFloat {
    let flames = view.renderParticles.filter { $0.shape == .flame }
    guard !flames.isEmpty else { return 0 }
    return flames.reduce(0) { $0 + $1.size } / CGFloat(flames.count)
}

func burningView(width: CGFloat, height: CGFloat) -> IceView {
    let view = IceView(
        frame: NSRect(x: 0, y: 0, width: width, height: height),
        screen: nil,
        config: stormConfig,
        pileStore: nil,
        animated: false
    )
    view.automaticStrikes = false
    view.strikeLightning()
    for _ in 0..<60 { view.advance(1.0 / 60.0) }
    return view
}

let laptopFire = burningView(width: 1440, height: 900)
let displayFire = burningView(width: 2560, height: 1440)
let laptopFlame = averageFlameSize(laptopFire)
let displayFlame = averageFlameSize(displayFire)
let flameRatio = laptopFlame > 0 ? displayFlame / laptopFlame : 0
check(
    "the fire scales with screen height",
    flameRatio > 1.3 && flameRatio < 1.9,
    "900pt \(String(format: "%.1f", laptopFlame))pt, 1440pt \(String(format: "%.1f", displayFlame))pt, ratio \(String(format: "%.2f", flameRatio))"
)
let laptopSmoke = burningView(width: 1440, height: 900)
let displaySmoke = burningView(width: 2560, height: 1440)
for _ in 0..<60 * 8 { laptopSmoke.advance(1.0 / 60.0) }
for _ in 0..<60 * 8 { displaySmoke.advance(1.0 / 60.0) }
func averageSmokeSize(_ view: IceView) -> CGFloat {
    let puffs = view.renderParticles.filter { $0.shape == .smoke }
    guard !puffs.isEmpty else { return 0 }
    return puffs.reduce(0) { $0 + $1.size } / CGFloat(puffs.count)
}
let smokeRatio = averageSmokeSize(laptopSmoke) > 0
    ? averageSmokeSize(displaySmoke) / averageSmokeSize(laptopSmoke)
    : 0
check(
    "the smoke scales with screen height",
    smokeRatio > 1.2 && smokeRatio < 2.2,
    "ratio \(String(format: "%.2f", smokeRatio))"
)

// MARK: - 2. Window snow physics

let store = PileStore()
let screen = CGRect(x: 0, y: 0, width: 900, height: 600)

// A normal window: 400 x 300 at (100, 200) in AppKit global coordinates, so its
// top edge — the edge snow lands on — is at y = 500.
let window = TrackedWindow(
    number: 42,
    ownerPID: 1,
    frame: CGRect(x: 100, y: 200, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
store.refresh(windows: [window], now: 1, melt: false)
check("pile created for a window", store.pileCount == 1, "piles=\(store.pileCount)")

let landed = store.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3)
check("flake crossing the top edge lands", landed)
check("snow exists after landing", !store.isEmpty)
check("pile is drawable", store.drawablePiles().count == 1)

let beforeInset = store.drawablePiles().first?.columns.reduce(0, +) ?? 0
let edgeLanding = store.trySettle(globalX: 102, fromY: 506, toY: 494, radius: 3)
check("4 pt inset rejects a flake at the very edge", edgeLanding == false)
let afterInset = store.drawablePiles().first?.columns.reduce(0, +) ?? 0
check("rejected flake adds no snow", abs(afterInset - beforeInset) < 0.001)

let below = store.trySettle(globalX: 300, fromY: 320, toY: 300, radius: 3)
check("flake below the top edge does not land", below == false)

// The cap: keep landing on one column until the pile refuses more snow. A drift
// deeper than this would swallow the window's title bar.
let capped = PileStore()
capped.refresh(windows: [window], now: 1, melt: false)
for _ in 0..<200 {
    _ = capped.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3)
}
let peak = capped.drawablePiles().first?.columns.max() ?? 0
check(
    "pile height is capped",
    peak >= 8 && peak <= SnowPile.maximumHeight + 0.001,
    "peak=\(String(format: "%.2f", peak)) cap=\(SnowPile.maximumHeight)"
)

// Front-to-back order: a flake inside two overlapping windows must stop at the
// front one.
let back = TrackedWindow(
    number: 7,
    ownerPID: 1,
    frame: CGRect(x: 100, y: 500, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
let front = TrackedWindow(
    number: 8,
    ownerPID: 1,
    frame: CGRect(x: 300, y: 300, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
let layered = PileStore()
layered.refresh(windows: [front, back], now: 1, melt: false)
_ = layered.trySettle(globalX: 400, fromY: 610, toY: 590, radius: 3)
let heights = Dictionary(uniqueKeysWithValues: layered.drawablePiles().map { ($0.frame.minX, $0.columns.reduce(0, +)) })
check("flake lands on the front-most window", (heights[300] ?? 0) > 0, "front=\(heights[300] ?? 0)")
check("window behind it stays clear", (heights[100] ?? 0) < 0.001, "back=\(heights[100] ?? 0)")

// Occlusion: a front window covering part of a back window's top edge hides those
// columns, so snow neither settles nor is drawn there.
let occluder = TrackedWindow(
    number: 50,
    ownerPID: 1,
    frame: CGRect(x: 200, y: 100, width: 200, height: 450),
    alpha: 1,
    isFullScreen: false
)
let behind = TrackedWindow(
    number: 51,
    ownerPID: 1,
    frame: CGRect(x: 100, y: 200, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
let occludedStore = PileStore()
occludedStore.refresh(windows: [occluder, behind], now: 1, melt: false)
// Land on the back window where the occluder covers it: must be rejected.
let hiddenLanding = occludedStore.trySettle(globalX: 250, fromY: 510, toY: 490, radius: 3)
check("occlusion rejects a flake on a hidden segment", hiddenLanding == false)
// Land on an exposed part of the back window: must succeed.
let exposedLanding = occludedStore.trySettle(globalX: 120, fromY: 510, toY: 490, radius: 3)
check("occlusion allows a flake on an exposed segment", exposedLanding == true)
// The occluded run must not be drawable.
if let pile = occludedStore.drawablePiles().first(where: { $0.frame.minX == 100 }) {
    let occludedColumn = Int((250 - 100) / SnowPile.columnWidth)
    let visible = occludedColumn >= 0 && occludedColumn < pile.visible.count ? pile.visible[occludedColumn] : true
    check("occluded column is not drawable", visible == false)
} else {
    check("occluded pile exists", false)
}

// Dock and screen-bottom surfaces: snow settles on the Dock's top edge and on the
// bottom edge of the display, using the same column piles as windows.
let dockSurface = PileSurface(kind: .dock, frame: CGRect(x: 200, y: 99, width: 500, height: 1))
let bottomSurface = PileSurface(kind: .screenBottom, frame: CGRect(x: 0, y: -1, width: 900, height: 1))
let dockStore = PileStore()
dockStore.refresh(windows: [], surfaces: [dockSurface, bottomSurface], now: 1, melt: false)
let dockLanded = dockStore.trySettle(globalX: 400, fromY: 110, toY: 90, radius: 3)
check(
    "snow settles on the Dock top",
    dockLanded && dockStore.drawablePiles().contains { abs($0.frame.maxY - 100) < 0.001 },
    "piles=\(dockStore.drawablePiles().count)"
)

let groundStore = PileStore()
groundStore.refresh(windows: [], surfaces: [bottomSurface], now: 1, melt: false)
let groundLanded = groundStore.trySettle(globalX: 450, fromY: 6, toY: -4, radius: 3)
check("snow settles on the screen bottom", groundLanded, "piles=\(groundStore.drawablePiles().count)")

// A store with only Dock/bottom piles must not report empty, or the overlay's
// sparkle and redraw timer stops while surface snow is on screen.
check("Dock-only store is not empty", !dockStore.isEmpty && !groundStore.isEmpty)

// Removing the Dock surface (auto-hidden, moved, or a display change) releases its
// snow instead of leaving a ghost pile.
dockStore.refresh(windows: [], surfaces: [bottomSurface], now: 1.1, melt: false)
check("removed Dock releases its snow", !dockStore.takeReleased().isEmpty)

// The cleaner drives an edge and lowers the settled snow it passes.
let cleanerStore = PileStore()
cleanerStore.screenBounds = CGRect(x: 0, y: 0, width: 900, height: 600)
cleanerStore.refresh(windows: [window], now: 1, melt: false)
for _ in 0..<60 { _ = cleanerStore.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3) }
let massBeforeClean = cleanerStore.totalMass
cleanerStore.startCleaner()
for _ in 0..<120 { cleanerStore.updateCleaner(1.0 / 60.0) }
check(
    "cleaner lowers settled snow",
    cleanerStore.totalMass < massBeforeClean,
    "\(String(format: "%.1f", massBeforeClean)) -> \(String(format: "%.1f", cleanerStore.totalMass))"
)

// Snowballs: dragging through a pile gathers a ball, removes snow, and the ball
// settles on the window edge when released.
let ballStore = PileStore()
ballStore.screenBounds = CGRect(x: 0, y: 0, width: 900, height: 600)
ballStore.refresh(windows: [window], now: 1, melt: false)
for _ in 0..<80 { _ = ballStore.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3) }
let ballMassBefore = ballStore.totalMass
let began = ballStore.beginDrag(at: CGPoint(x: 300, y: 500), time: 1)
for i in 0..<20 {
    ballStore.drag(to: CGPoint(x: 300 + CGFloat(i) * 5, y: 500), time: 1 + CGFloat(i) / 60)
}
ballStore.endDrag(at: CGPoint(x: 400, y: 500), time: 1.34)
check("dragging a pile makes a snowball", began && !ballStore.balls.isEmpty, "balls=\(ballStore.balls.count)")
check(
    "gathering snow shrinks the pile",
    ballStore.totalMass < ballMassBefore,
    "\(String(format: "%.1f", ballMassBefore)) -> \(String(format: "%.1f", ballStore.totalMass))"
)
for _ in 0..<180 { ballStore.updateObjects(1.0 / 60.0) }
check("released snowball comes to rest", ballStore.balls.contains { $0.settled }, "balls=\(ballStore.balls.count)")

// Christmas tree: placing it, snapping to a window edge, and following the window.
let treeStore = PileStore()
treeStore.screenBounds = CGRect(x: 0, y: 0, width: 900, height: 600)
treeStore.refresh(windows: [window], now: 1, melt: false)
treeStore.addChristmasTree()
check("a Christmas tree is added", treeStore.trees.count == 1, "trees=\(treeStore.trees.count)")
if let tree = treeStore.trees.first {
    _ = treeStore.beginDrag(at: CGPoint(x: tree.x, y: tree.y + 20), time: 1)
    treeStore.drag(to: CGPoint(x: 300, y: 502), time: 1.1)
    treeStore.endDrag(at: CGPoint(x: 300, y: 502), time: 1.2)
}
check(
    "tree snaps to the window edge",
    treeStore.trees.first?.restingWindow == window.number,
    "rest=\(String(describing: treeStore.trees.first?.restingWindow))"
)
let movedTree = TrackedWindow(
    number: 42,
    ownerPID: 1,
    frame: CGRect(x: 300, y: 200, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
treeStore.refresh(windows: [movedTree], now: 2, melt: false)
treeStore.updateObjects(1.0 / 30.0)
check(
    "tree follows the window",
    abs((treeStore.trees.first?.x ?? 0) - 500) < 1,
    "x=\(treeStore.trees.first?.x ?? 0)"
)
treeStore.showChristmasLights = true
check(
    "lights have a string per window",
    treeStore.lightStrings().count == treeStore.pileCount,
    "strings=\(treeStore.lightStrings().count)"
)
treeStore.clearObjects()
check("Clear Objects removes trees", treeStore.trees.isEmpty, "trees=\(treeStore.trees.count)")

// Title-bar guard: the top 40 pt of a tracked window is a window drag, not snow.
let titleStore = PileStore()
titleStore.screenBounds = CGRect(x: 0, y: 0, width: 900, height: 600)
titleStore.refresh(windows: [window], now: 1, melt: false)
check("window title bar is recognised", titleStore.isOnWindowTitleBar(CGPoint(x: 300, y: 495)), "y=495")
check("snow above the edge is not a title bar", !titleStore.isOnWindowTitleBar(CGPoint(x: 300, y: 520)), "y=520")
check("below the title bar is not a title bar", !titleStore.isOnWindowTitleBar(CGPoint(x: 300, y: 450)), "y=450")

// Reduce Motion stops the cleaner's cosmetic flick, but the plow still clears.
let calmStore = PileStore()
calmStore.screenBounds = CGRect(x: 0, y: 0, width: 900, height: 600)
calmStore.refresh(windows: [window], now: 1, melt: false)
for _ in 0..<80 { _ = calmStore.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3) }
calmStore.reduceMotion = true
if let pile = calmStore.windowPile(42) {
    calmStore.cleanerSweep(pile: pile, fromX: 250, toX: 350, dt: 0.2)
}
let flicked = calmStore.takeReleased()
check("reduced motion stops cleaner flicks", flicked.isEmpty, "released=\(flicked.count)")

// Flicked window: snow must be released back into the air instead of teleporting.
let moved = TrackedWindow(
    number: 42,
    ownerPID: 1,
    frame: CGRect(x: 300, y: 200, width: 400, height: 300),
    alpha: 1,
    isFullScreen: false
)
store.refresh(windows: [moved], now: 1.1, melt: false)
check("fast window movement releases the pile", !store.takeReleased().isEmpty, "piles=\(store.pileCount)")

// Closing the window releases too. Fresh store: the one above was already emptied
// by the flick test.
let closing = PileStore()
closing.refresh(windows: [window], now: 1, melt: false)
_ = closing.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3)
closing.refresh(windows: [], now: 1.1, melt: false)
check("closed window is cleaned up", closing.pileCount == 0)
check("closed window releases its snow", !closing.takeReleased().isEmpty)

// Slow melt shrinks an untouched pile.
let melting = PileStore()
melting.refresh(windows: [window], now: 1, melt: false)
_ = melting.trySettle(globalX: 300, fromY: 506, toY: 494, radius: 3)
let beforeMelt = melting.drawablePiles().first?.columns.reduce(0, +) ?? 0
melting.refresh(windows: [window], now: 3, melt: true)
let afterMelt = melting.drawablePiles().first?.columns.reduce(0, +) ?? 0
check("slow melt reduces the pile", afterMelt < beforeMelt, "\(beforeMelt) -> \(afterMelt)")

// Full screen windows have no visible top edge.
let fullScreen = TrackedWindow(
    number: 9,
    ownerPID: 1,
    frame: (NSScreen.main?.frame ?? screen),
    alpha: 1,
    isFullScreen: true
)
let fullStore = PileStore()
fullStore.refresh(windows: [fullScreen], now: 1, melt: false)
check("full-screen window gets no pile", fullStore.pileCount == 0)

// MARK: - 2b. Focus Snow

// Absolute dates mean a whole sleep can be caught up in one tick.
let focus = FocusSession()
focus.configure(focusMinutes: 1, shortBreakMinutes: 1, longBreakMinutes: 2)
let focusStart = Date(timeIntervalSince1970: 1_000_000)
focus.startFocus(now: focusStart)
check(
    "focus starts at the chosen amount",
    abs(focus.amountScale(now: focusStart) - 1) < 0.001,
    "scale=\(focus.amountScale(now: focusStart))"
)
check(
    "focus stays in focus halfway",
    focus.tick(now: focusStart.addingTimeInterval(30)).isEmpty && focus.state == .focus,
    "state=\(focus.state.rawValue)"
)
check(
    "focus ramps toward 1.8x",
    focus.amountScale(now: focusStart.addingTimeInterval(50)) > 1.5,
    "scale=\(focus.amountScale(now: focusStart.addingTimeInterval(50)))"
)
let focusEnd = focus.tick(now: focusStart.addingTimeInterval(61))
check(
    "focus ends in a break",
    focusEnd == [.focusEnded] && focus.isBreak,
    "events=\(focusEnd.count) state=\(focus.state.rawValue)"
)
check(
    "break snow is gentle",
    abs(focus.amountScale(now: focusStart.addingTimeInterval(62)) - 0.45) < 0.001,
    "scale=\(focus.amountScale(now: focusStart.addingTimeInterval(62)))"
)
let breakEnd = focus.tick(now: focusStart.addingTimeInterval(130))
check(
    "short break returns to idle",
    breakEnd == [.breakEnded] && focus.state == .idle,
    "events=\(breakEnd.count) state=\(focus.state.rawValue)"
)

// The fourth completed focus in a cycle takes the long break.
let longCycle = FocusSession()
longCycle.configure(focusMinutes: 1, shortBreakMinutes: 1, longBreakMinutes: 2)
var cycleClock = Date(timeIntervalSince1970: 2_000_000)
longCycle.startFocus(now: cycleClock)
for _ in 0..<3 {
    cycleClock = cycleClock.addingTimeInterval(61)
    _ = longCycle.tick(now: cycleClock)
    longCycle.skipBreak(now: cycleClock)
}
cycleClock = cycleClock.addingTimeInterval(61)
_ = longCycle.tick(now: cycleClock)
check(
    "fourth focus gets a long break",
    longCycle.state == .longBreak,
    "state=\(longCycle.state.rawValue)"
)

// Sleeping through a whole focus and break lands back at idle.
let sleeping = FocusSession()
sleeping.configure(focusMinutes: 1, shortBreakMinutes: 1, longBreakMinutes: 2)
sleeping.startFocus(now: cycleClock)
let slept = sleeping.tick(now: cycleClock.addingTimeInterval(3600))
check(
    "a long sleep catches up to idle",
    slept.count == 2 && sleeping.state == .idle,
    "events=\(slept.count) state=\(sleeping.state.rawValue)"
)

// Pausing freezes both the clock and the visual ramp.
let pausing = FocusSession()
pausing.configure(focusMinutes: 1, shortBreakMinutes: 1, longBreakMinutes: 2)
pausing.startFocus(now: cycleClock)
let frozenScale = pausing.amountScale(now: cycleClock.addingTimeInterval(30))
let didPause = pausing.pause(now: cycleClock.addingTimeInterval(30))
check(
    "pause freezes the ramp",
    didPause && abs(pausing.amountScale(now: cycleClock.addingTimeInterval(90)) - frozenScale) < 0.001,
    "frozen=\(frozenScale) now=\(pausing.amountScale(now: cycleClock.addingTimeInterval(90)))"
)
check(
    "resume keeps the remaining time",
    pausing.resume(now: cycleClock.addingTimeInterval(90))
        && pausing.state == .focus
        && pausing.tick(now: cycleClock.addingTimeInterval(119)).isEmpty,
    "state=\(pausing.state.rawValue) remaining=\(pausing.remaining(now: cycleClock.addingTimeInterval(119)))"
)

// Focus raises the drift cap, but only toward the absolute limit.
let boosted = PileStore()
boosted.screenBounds = screen
boosted.refresh(windows: [window], now: 1, melt: false)
let normalCap = boosted.windowPile(42)?.heightLimit ?? 0
boosted.focusBoost = 1
boosted.refresh(windows: [window], now: 1.1, melt: false)
let focusCap = boosted.windowPile(42)?.heightLimit ?? 0
if let pile = boosted.windowPile(42) {
    for _ in 0..<300 { _ = pile.add(atRelativeX: 100, mass: 1) }
}
let tallest = boosted.windowPile(42)?.columns.max() ?? 0
check(
    "focus raises the drift cap",
    normalCap == SnowPile.maximumHeight
        && focusCap == SnowPile.focusMaximumHeight
        && tallest > SnowPile.maximumHeight,
    "\(normalCap) -> \(focusCap), tallest \(tallest)"
)

// MARK: - 2d. Diwali

var diwaliConfig = SnowConfig()
diwaliConfig.weather = .diwali
let diwaliView = makeView(diwaliConfig)
for _ in 0..<60 {
    diwaliView.advance(1.0 / 60.0)
}
let diwaliShapes = Set(diwaliView.particles.map(\.shape))
check(
    "Diwali mixes sparks and petals",
    diwaliShapes.contains(.spark) && diwaliShapes.contains(.petal),
    "shapes=\(diwaliShapes.map(\.rawValue).sorted())"
)

// Diyas are recomputed from the visible edge intervals, so they follow windows,
// avoid occluded gaps and disappear with their window.
let diwaliStore = PileStore()
diwaliStore.screenBounds = screen
diwaliStore.configureDiwali(diyas: true, rangoli: true, warmPalette: true)
diwaliStore.refresh(windows: [window], now: 1, melt: false)
let diyas = diwaliStore.diyas()
check(
    "Diwali places diyas on the window edge",
    !diyas.isEmpty && diyas.allSatisfy { abs($0.y - window.frame.maxY) < 0.01 },
    "diyas=\(diyas.count)"
)
check("diyas are capped per window", diyas.count <= 6, "diyas=\(diyas.count)")

let frontWindow = TrackedWindow(
    number: 43,
    ownerPID: 1,
    frame: CGRect(x: 300, y: 250, width: 300, height: 300),
    alpha: 1,
    isFullScreen: false
)
diwaliStore.refresh(windows: [frontWindow, window], now: 1.1, melt: false)
let backDiyas = diwaliStore.diyas().filter { abs($0.y - window.frame.maxY) < 0.01 }
check(
    "diyas respect window occlusion",
    !backDiyas.isEmpty && backDiyas.allSatisfy { $0.x < 300 },
    "back diyas=\(backDiyas.count)"
)

diwaliStore.clearObjects()
check("Clear Objects removes diyas", diwaliStore.diyas().isEmpty)
diwaliStore.configureDiwali(diyas: false, rangoli: true, warmPalette: true)
diwaliStore.configureDiwali(diyas: true, rangoli: true, warmPalette: true)
check("diyas return when the toggle changes", !diwaliStore.diyas().isEmpty)

// MARK: - 3. Metal path

func painted(_ pixels: [UInt8]) -> Int {
    var count = 0
    for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] > 0 {
        count += 1
    }
    return count
}

if let metal = MetalIceRenderer() {
    if let pixels = metal.renderOffscreen(particles: view.particles, size: CGSize(width: width, height: height)) {
        check("Metal instanced render paints", painted(pixels) > 500, "painted=\(painted(pixels)) instances=\(view.particles.count)")
    } else {
        check("Metal offscreen render", false, "no pixels returned")
    }

    // One sprite per shape: render every weather, and a bolt, so a missing atlas
    // entry fails here rather than on someone's desktop.
    for weather in Weather.allCases {
        var weatherConfig = SnowConfig()
        weatherConfig.weather = weather
        let weatherView = makeView(weatherConfig)
        for _ in 0..<60 {
            weatherView.advance(1.0 / 60.0)
        }
        if weather == .hail {
            weatherView.strikeLightning()
        }
        guard let pixels = metal.renderOffscreen(
            particles: weatherView.renderParticles,
            size: CGSize(width: width, height: height)
        ) else {
            check("Metal paints \(weather.title)", false, "no pixels returned")
            continue
        }
        check("Metal paints \(weather.title)", painted(pixels) > 200, "painted=\(painted(pixels))")
    }

    print("note  Metal device: \(metal.device.name)")
} else {
    print("skip  Metal renderer unavailable here (CPU path is what would run)")
}

// MARK: - Summary

if failures.isEmpty {
    print("All checks passed.")
    exit(0)
} else {
    print("\(failures.count) check(s) failed: \(failures.joined(separator: ", "))")
    exit(1)
}

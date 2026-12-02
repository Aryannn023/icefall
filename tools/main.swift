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

var config = SnowConfig()
config.engine = .cpu // force the fallback so this check exercises it everywhere

let view = IceView(
    frame: NSRect(x: 0, y: 0, width: width, height: height),
    screen: nil,
    config: config,
    pileStore: nil,
    animated: false
)
for _ in 0..<180 {
    view.advance(1.0 / 60.0)
}

if let rep = NSBitmapImageRep(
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
), let context = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData {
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
    check("CPU render paints", painted > 500 && maxAlpha > 100, "particles=\(view.particleCount) painted=\(painted) maxAlpha=\(maxAlpha)")
} else {
    check("CPU render bitmap", false, "could not create a bitmap context")
}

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

// MARK: - 3. Metal path

if let metal = MetalIceRenderer() {
    if let pixels = metal.renderOffscreen(particles: view.particles, size: CGSize(width: width, height: height)) {
        var painted = 0
        for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] > 0 {
            painted += 1
        }
        check("Metal instanced render paints", painted > 500, "painted=\(painted) instances=\(view.particles.count)")
    } else {
        check("Metal offscreen render", false, "no pixels returned")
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

import AppKit
import QuartzCore

/// A transparent, click-through layer of falling ice crystals.
///
/// The view owns the simulation and picks a renderer: Metal instanced sprites when
/// the machine has a GPU we could get a device for, Core Graphics otherwise (see
/// `CPUIceRenderer`). It also asks the `PileStore` — when window snow is on —
/// whether a crystal just hit the top edge of a window and should stop falling.
final class IceView: NSView {

    // MARK: - State

    private(set) var config: SnowConfig
    private(set) var particles: [SnowParticle] = []

    /// The screen rectangle this overlay covers, in AppKit global coordinates.
    /// Everything the window tracker reports is global, so this is the bridge.
    private let screenFrame: CGRect
    private let refreshRateCap: Int
    private let tracker = WindowTracker()
    private let pileStore: PileStore?

    private let cpuRenderer = CPUIceRenderer()
    private let metalRenderer: MetalIceRenderer?

    private var time: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    private var accumulator: CGFloat = 0
    private var frameInterval: CGFloat = 1.0 / 30.0
    /// Held as `AnyObject` because CADisplayLink only exists on macOS 14+, where
    /// `NSView.displayLink(target:selector:)` was introduced; the stored value is
    /// a CADisplayLink inside an availability check and a no-op otherwise.
    private var link: AnyObject?
    private var timer: Timer?
    private var isAnimating = false

    /// 1 = full particle budget. The governor lowers this when frames get slow
    /// (an old Intel iGPU, a big external display) and restores it when there is
    /// headroom again.
    private var quality: CGFloat = 1
    private var frameCost: Double = 0
    private var lastQualityChange: CFTimeInterval = 0
    private var lastPileRefresh: CFTimeInterval = 0
    private var lastPileNotify: CFTimeInterval = 0

    /// Called whenever the settled snow changed, so the pile overlay can redraw.
    var onPilesChanged: (() -> Void)?

    var particleCount: Int { particles.count }
    var usesMetal: Bool { metalRenderer != nil }
    var pileCount: Int { pileStore?.pileCount ?? 0 }

    // MARK: - Init

    /// - Parameters:
    ///   - screen: the display this overlay covers, or nil for an offscreen check.
    ///   - overlay: the exact rectangle the window covers. Normally the screen's
    ///     frame; smaller when the user asked to keep clear of the menu bar and Dock.
    ///   - pileStore: shared with the pile overlay; nil means window snow is off.
    init(
        frame frameRect: NSRect,
        screen: NSScreen?,
        overlay: CGRect? = nil,
        config: SnowConfig,
        pileStore: PileStore?,
        animated: Bool = true
    ) {
        self.config = config
        self.screenFrame = overlay ?? screen?.frame ?? frameRect
        self.pileStore = pileStore
        self.refreshRateCap = screen?.maximumFramesPerSecond ?? 60

        let forced = ProcessInfo.processInfo.environment["ICEFALL_RENDERER"]?.lowercased()
        let wantsGPU = forced != "cpu" && config.engine != .cpu
        self.metalRenderer = wantsGPU ? MetalIceRenderer() : nil

        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        wantsLayer = true

        if let metalRenderer {
            let layer = CAMetalLayer()
            metalRenderer.attach(layer: layer)
            self.layer = layer
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }

        // Never assume ProMotion, and never chase it either: an overlay that is
        // composited over the whole screen costs CPU per presented frame, and
        // drifting snow at 30 Hz is indistinguishable from 120. Pace at 30 Hz, and
        // slower still on a display that only refreshes at 30.
        let fps = max(24, min(30, refreshRateCap))
        frameInterval = 1 / CGFloat(fps)

        seed()
        if animated { startAnimating() }
    }

    required init?(coder: NSCoder) {
        fatalError("IceView is created in code")
    }

    deinit {
        stopAnimating()
    }

    // MARK: - Public controls

    /// Applies a settings change without rebuilding windows.
    func apply(_ newConfig: SnowConfig) {
        let oldScale = config.clampedScale
        let oldIntensity = config.clampedIntensity
        config = newConfig

        let scale = config.clampedScale
        if abs(scale - oldScale) > 0.001, oldScale > 0.01 {
            let ratio = scale / oldScale
            for index in particles.indices {
                particles[index].size *= ratio
            }
        }
        if config.clampedIntensity != oldIntensity {
            resizePopulation()
        }
        needsDisplay = true
    }

    /// Slower fall and gentler drift, for people who ask macOS to reduce motion.
    var reducedMotion: Bool {
        get { config.reducedMotion }
        set { apply(SnowConfig(
            intensity: config.intensity,
            wind: config.wind,
            flakeScale: config.flakeScale,
            windowSnow: config.windowSnow,
            slowMelt: config.slowMelt,
            reducedMotion: newValue,
            engine: config.engine
        )) }
    }

    var isPaused = false {
        didSet { isPaused ? stopAnimating() : startAnimating() }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// Advances the simulation by `seconds`. Used by the animation loop and by the
    /// offscreen render check.
    func advance(_ seconds: CGFloat) {
        guard bounds.width > 0, bounds.height > 0, seconds > 0 else { return }
        time += seconds

        let calm: CGFloat = config.reducedMotion ? 0.35 : 1
        let speedScale: CGFloat = config.reducedMotion ? 0.7 : 1
        let windStrength = 0.15 + 0.85 * config.clampedWind
        let wind = (sin(time * 0.21) * 13 + sin(time * 0.53 + 1.7) * 6) * calm * windStrength
        let height = bounds.height
        let width = bounds.width
        let store = config.windowSnow ? pileStore : nil

        refreshPilesIfNeeded(store)
        // Nothing on screen to land on: skip the per-crystal collision test entirely.
        let canSettle = (store?.windows.isEmpty == false)

        for index in particles.indices {
            var particle = particles[index]
            particle.phase += particle.swaySpeed * seconds
            particle.rotation += particle.spin * seconds
            let previousY = particle.y
            particle.y += particle.speed * speedScale * seconds
            particle.x += (sin(particle.phase) * particle.sway * calm + wind * (0.35 + particle.size * 0.09)) * seconds

            if canSettle, let store, settle(particle, previousY: previousY, store: store) {
                particle = makeParticle()
                particle.y = -CGFloat.random(in: 2...30)
                particles[index] = particle
                continue
            }

            if particle.y - particle.size * 2 > height + 10 {
                particle = makeParticle()
                particle.y = -CGFloat.random(in: 2...(max(8, height * 0.12)))
            } else if particle.x < -30 {
                particle.x = width + 20
            } else if particle.x > width + 30 {
                particle.x = -20
            }

            particles[index] = particle
        }

        drainReleasedSnow(store)
        if let store, store.consumeChange() {
            notifyPiles()
        }
    }

    /// The pile overlay is a separate, mostly-static layer: redrawing it on every
    /// landing (60 times a second) costs more than the falling snow itself. 15 Hz
    /// is indistinguishable for something that grows by a point at a time.
    private func notifyPiles() {
        let now = CACurrentMediaTime()
        guard now - lastPileNotify > 1.0 / 15.0 else { return }
        lastPileNotify = now
        onPilesChanged?()
    }

    // MARK: - Window snow

    /// The window list is re-read at ~8 Hz: fast enough to follow a window being
    /// dragged, far too cheap to do 60 times a second.
    private func refreshPilesIfNeeded(_ store: PileStore?) {
        guard let store else { return }
        let now = CACurrentMediaTime()
        // 6.7 Hz: `CGWindowListCopyWindowInfo` costs a couple of milliseconds, so
        // querying it every frame would cost more than drawing the snow. A window
        // dragged at speed still updates its snow every 150 ms.
        guard now - lastPileRefresh > 0.15 else { return }
        lastPileRefresh = now
        let started = CACurrentMediaTime()
        store.refresh(
            windows: tracker.windows(on: screenFrame),
            now: now,
            melt: config.slowMelt
        )
        if ProcessInfo.processInfo.environment["ICEFALL_DEBUG"] != nil {
            trackerCost = trackerCost * 0.8 + (CACurrentMediaTime() - started) * 0.2
        }
    }

    /// Global AppKit y of a particle: the view is flipped, so y grows downwards.
    private func settle(_ particle: SnowParticle, previousY: CGFloat, store: PileStore) -> Bool {
        let globalX = screenFrame.minX + particle.x
        let fromY = screenFrame.maxY - previousY
        let toY = screenFrame.maxY - particle.y
        return store.trySettle(globalX: globalX, fromY: fromY, toY: toY, radius: particle.size)
    }

    /// Snow that slid off a moving window becomes falling crystals again.
    private func drainReleasedSnow(_ store: PileStore?) {
        guard let store else { return }
        let released = store.takeReleased()
        guard !released.isEmpty else { return }

        for snow in released {
            var particle = makeParticle()
            particle.x = snow.point.x - screenFrame.minX + CGFloat.random(in: -6...6)
            particle.y = screenFrame.maxY - snow.point.y + CGFloat.random(in: -4...8)
            particle.size = min(particle.size, 4)
            particle.alpha = min(particle.alpha, 0.85)
            particle.speed = max(30, particle.speed)
            if particles.count < targetCount + 70 {
                particles.append(particle)
            }
        }
        notifyPiles()
    }

    // MARK: - Animation

    private func startAnimating() {
        guard !isAnimating, isPaused == false else { return }
        isAnimating = true
        lastTick = CACurrentMediaTime()
        accumulator = 0

        if #available(macOS 14.0, *) {
            let displayLink = self.displayLink(target: self, selector: #selector(tick(_:)))
            displayLink.add(to: .main, forMode: .common)
            link = displayLink
        } else {
            // macOS 13 fallback: NSView.displayLink does not exist there.
            let timer = Timer(
                timeInterval: TimeInterval(frameInterval),
                target: self,
                selector: #selector(timerTick),
                userInfo: nil,
                repeats: true
            )
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func stopAnimating() {
        guard isAnimating else { return }
        isAnimating = false
        if #available(macOS 14.0, *), let displayLink = link as? CADisplayLink {
            displayLink.invalidate()
        }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    private func step(referenceNow now: CFTimeInterval) {
        let dt = min(0.1, max(0, CGFloat(now - lastTick)))
        lastTick = now
        accumulator += dt
        guard accumulator >= frameInterval else { return }

        let stepSeconds = accumulator
        accumulator = 0

        let start = CACurrentMediaTime()
        advance(stepSeconds)
        present()
        noteFrameCost(CACurrentMediaTime() - start)

        if ProcessInfo.processInfo.environment["ICEFALL_DEBUG"] != nil {
            debugFrames += 1
            debugTotal += CACurrentMediaTime() - start
            if debugFrames >= 120 {
                NSLog(
                    "Icefall frame: avg=%.2fms particles=%d piles=%d quality=%.2f gpu=%d",
                    debugTotal / Double(debugFrames) * 1000,
                    particles.count,
                    pileStore?.pileCount ?? 0,
                    Double(quality),
                    metalRenderer != nil ? 1 : 0
                )
                NSLog("Icefall tracker: %.2fms per refresh", trackerCost * 1000)
                debugFrames = 0
                debugTotal = 0
            }
        }
    }

    private var debugFrames = 0
    private var debugTotal: CFTimeInterval = 0
    private var trackerCost: CFTimeInterval = 0

    private func present() {
        guard let metalRenderer, let layer = self.layer as? CAMetalLayer else {
            needsDisplay = true
            return
        }
        metalRenderer.render(
            particles: particles,
            pointSize: bounds.size,
            scale: window?.backingScaleFactor ?? 2,
            layer: layer
        )
    }

    /// A cheap governor rather than a fixed particle count: if a frame costs more
    /// than 12 ms of work the budget shrinks, and it recovers when there is slack.
    private func noteFrameCost(_ seconds: Double) {
        frameCost = frameCost * 0.9 + seconds * 0.1
        let now = CACurrentMediaTime()
        guard now - lastQualityChange > 1.0 else { return }

        let previous = quality
        if frameCost > 0.012, quality > 0.5 {
            quality = max(0.5, quality - 0.1)
        } else if frameCost < 0.004, quality < 1 {
            quality = min(1, quality + 0.05)
        }
        if abs(quality - previous) > 0.001 {
            lastQualityChange = now
            resizePopulation()
        }
    }

    @objc private func tick(_ sender: Any) {
        step(referenceNow: CACurrentMediaTime())
    }

    @objc private func timerTick() {
        step(referenceNow: CACurrentMediaTime())
    }

    // MARK: - Population

    /// Particle count scales with the display's point area and refresh rate so a
    /// 30 Hz external panel is not asked to do 60 Hz work, and a 4K screen is not
    /// asked for eight times a laptop's crystals.
    private var targetCount: Int {
        var base: Int
        switch config.clampedIntensity {
        case 0: base = 110
        case 2: base = 400
        default: base = 250
        }

        let reference: CGFloat = 1920 * 1080
        let area = max(1, screenFrame.width * screenFrame.height)
        let areaScale = min(1.55, max(0.55, (area / reference).squareRoot()))
        var count = CGFloat(base) * areaScale * quality
        if refreshRateCap <= 30 { count *= 0.7 }
        return max(40, Int(count))
    }

    private func resizePopulation() {
        let target = targetCount
        if particles.count > target {
            particles.removeLast(particles.count - target)
        } else {
            while particles.count < target {
                var particle = makeParticle()
                particle.y = CGFloat.random(in: 0...max(1, bounds.height))
                particles.append(particle)
            }
        }
    }

    private func seed() {
        particles.removeAll(keepingCapacity: true)
        for _ in 0..<targetCount {
            var particle = makeParticle()
            particle.y = CGFloat.random(in: 0...max(1, bounds.height))
            particles.append(particle)
        }
    }

    private func makeParticle() -> SnowParticle {
        let roll = Int.random(in: 0..<100)
        let kind: SnowKind = roll < 55 ? .speck : (roll < 85 ? .flake : .shard)
        var particle = SnowParticle()
        particle.kind = kind

        switch kind {
        case .speck:
            particle.size = CGFloat.random(in: 0.9...2.0)
            particle.alpha = CGFloat.random(in: 0.22...0.55)
        case .flake:
            particle.size = CGFloat.random(in: 3.2...7.0)
            particle.alpha = CGFloat.random(in: 0.45...0.9)
        case .shard:
            particle.size = CGFloat.random(in: 2.2...4.6)
            particle.alpha = CGFloat.random(in: 0.45...0.8)
        }

        // Depth is derived from size: small crystals are the distant layer, and
        // the same value drives the softer sprite and the smaller parallax.
        particle.depth = min(1, max(0, (particle.size - 0.9) / 6.1))
        particle.size *= config.clampedScale

        particle.speed = 26 + particle.size * 4.2 + CGFloat.random(in: 0...22)
        if kind == .speck { particle.speed *= 0.8 }
        particle.sway = CGFloat.random(in: 4...18)
        particle.swaySpeed = CGFloat.random(in: 0.5...1.7)
        particle.phase = CGFloat.random(in: 0...(2 * .pi))
        particle.rotation = CGFloat.random(in: 0...(2 * .pi))
        particle.spin = kind == .flake ? CGFloat.random(in: -0.5...0.5) : CGFloat.random(in: -1.2...1.2)
        particle.x = CGFloat.random(in: 0...max(1, bounds.width))
        particle.y = -CGFloat.random(in: 0...40)
        return particle
    }

    // MARK: - Drawing (CPU fallback only)

    override func draw(_ dirtyRect: NSRect) {
        guard metalRenderer == nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        cpuRenderer.draw(particles: particles, bounds: bounds, in: ctx)
    }
}

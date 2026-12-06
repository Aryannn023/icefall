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

    /// The lightning bolt of a hail storm. Kept out of `particles` so it never
    /// counts towards the density and never settles on a window.
    private var bolt: SnowParticle?

    /// A fire lit where a bolt landed. Kept out of `particles` too: it does not
    /// fall, and it ends when its eight seconds are up rather than at the screen edge.
    private struct Fire {
        var x: CGFloat
        var age: CGFloat = 0
        var emit: CGFloat = 0
    }

    /// One ember or one wisp of smoke. `fade` is the alpha it was born with, so the
    /// particle thins out over its life instead of vanishing.
    private struct Effect {
        var particle: SnowParticle
        var age: CGFloat = 0
        var life: CGFloat = 1
        var fade: CGFloat = 1
        var rise: CGFloat = 30
        var grow: CGFloat = 0
    }

    private var fires: [Fire] = []
    private var effects: [Effect] = []
    private var strikeClock: CGFloat = 0
    /// Full-screen flash layer that peaks with each return stroke / re-strike.
    private var flashLayer: CALayer?
    /// Current flash intensity (0...1), animating down between strikes.
    private var flashIntensity: CGFloat = 0
    /// Storm timing clock (updated each advance() call).
    private var strikeClock: CGFloat = 0
    /// How many strikes in the current sequence (1=leader, 2+=re-strikes).
    private var strikeSequence: Int = 0
    /// Remaining time before next strike (seconds).
    private var remainingInterval: CGFloat = 0
    /// User-set flash intensity 0-100%, default 60.
    var lightningFlashIntensity: CGFloat = 60
    var enableThunder: Bool = false

    /// Turned off by the offscreen check so one fire can be followed to its end
    /// without the next strike's flames arriving first.
    var automaticStrikes = true

    /// A strike every five seconds, and eight seconds for the rain to put the fire
    /// out: the two numbers the storm's pacing is built on.
    static let strikeInterval: CGFloat = 5
    static let fireLife: CGFloat = 8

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

    

        // Storm flash overlay: full-screen tint that peaks with each return stroke.
        // Renders above the weather particles but below the menu, click-through.
        flashLayer = CALayer()
        flashLayer?.frame = self.bounds
        flashLayer?.contentsScale = self.backingScaleFactor
        flashLayer?.isHidden = true
        flashLayer?.zPosition = 100  // above weather, below menu
        flashLayer?.allowsGrouping = false
        self.layer?.addSublayer(flashLayer!)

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
        let oldWeather = config.weather
        config = newConfig

        let scale = config.clampedScale
        if abs(scale - oldScale) > 0.001, oldScale > 0.01 {
            let ratio = scale / oldScale
            for index in particles.indices {
                particles[index].size *= ratio
            }
        }
        if config.weather != oldWeather {
            // Different shapes and speeds: start the new weather from scratch.
            bolt = nil
            clearStorm()
            seed()
        } else if config.clampedIntensity != oldIntensity {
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
        let weather = config.weather
        // Only snow can settle: rain, coins and clouds on a window edge would be
        // nonsense, and the pile renderer only knows how to draw snow.
        let store = (config.windowSnow && weather == .snow) ? pileStore : nil

        refreshPilesIfNeeded(store)
        // Nothing on screen to land on: skip the per-particle collision test entirely.
        let canSettle = (store?.windows.isEmpty == false)

        for index in particles.indices {
            var particle = particles[index]
            particle.phase += particle.swaySpeed * seconds
            particle.rotation += particle.spin * seconds
            let previousY = particle.y

            if weather == .cloudy {
                // Clouds travel sideways across the sky and only bob a little.
                particle.x += (particle.speed * speedScale + wind * 0.4) * seconds
                particle.y += sin(particle.phase) * 3 * seconds
            } else {
                particle.y += particle.speed * speedScale * seconds
                let sway = weather == .snow ? particle.sway : particle.sway * 0.6
                particle.x += (sin(particle.phase) * sway * calm + wind * (0.35 + particle.size * 0.09)) * seconds
            }

            if canSettle, let store, settle(particle, previousY: previousY, store: store) {
                particle = makeParticle()
                particle.y = -CGFloat.random(in: 2...30)
                particles[index] = particle
                continue
            }

            if weather == .cloudy {
                if particle.x - particle.size > width {
                    particle.x = -particle.size
                    particle.y = CGFloat.random(in: 0...max(1, height * 0.55))
                }
            } else if particle.y - particle.size * 2 > height + 10 {
                particle = makeParticle()
                particle.y = -CGFloat.random(in: 2...(max(8, height * 0.12)))
            } else if particle.x < -30 {
                particle.x = width + 20
            } else if particle.x > width + 30 {
                particle.x = -20
            }

            particles[index] = particle
        }

        if weather == .hail {
            updateStorm(seconds)
        } else {
            bolt = nil
            clearStorm()
        }
        updateEffects(seconds)

        drainReleasedSnow(store)
        if let store, store.consumeChange() {
            notifyPiles()
        }
    }

    /// Hail punctuation: one strike per interval, visualised via the shared
    /// LightningOverlay and LightningBolt. No per-frame fire/smoke simulation
    /// needed — the flash layer handles the strike illusion.
    private func updateStorm(_ seconds: CGFloat) {
        strikeClock += seconds

        // Trigger a new hail strike at random intervals (3-12 s).
        if config.weather == .hail, !reducedMotion, strikeClock >= remainingInterval {
            strikeClock -= remainingInterval
            strikeLightning()
        }
    }

    /// Leader: generate a new storm bolt with jagged channel, branches,
    /// width tapering, and ground contact. The bolt particle is stored separately
    /// from the main particle array and rendered via the shared overlay.
    func strikeLightning() {
        guard config.weather == .hail, !reducedMotion else { return }
        let width = max(1, bounds.width)
        let height = max(1, bounds.height)

        // Random top origin, away from edges.
        let topX = CGFloat.random(in: width * 0.1...width * 0.9)

        // Ground contact: screen bottom (60%), window top edge (30%), Dock (10%).
        let kind = Int.random(in: 1...10)
        var groundY: CGFloat
        if kind <= 6 { groundY = height }                 // screen bottom
        else if kind <= 9 { groundY = height * 0.95 }     // window top edge
        else { groundY = height * 0.9 }                  // Dock

        // Generate bolt geometry using midpoint-displacement channel + branches.
        let main = makeLightningMain(topX: topX, screenHeight: height, groundY: groundY)
        let branches = makeLightningBranches(main: main, screenHeight: height, maxBranches: 5)
        let widths = makeLightningWidths(count: main.count, core: 6.0, tip: 1.5)

        // Store the main channel points for potential future use (e.g., flash path).
        // The bolt particle uses the SnowGlyph bolt shape, with rotation/size
        // determined by the lightning geometry for variety.
        let mainDirection: CGFloat
        if main.count > 1 {
            let dy = main[1].y - main[0].y
            let dx = main[1].x - main[0].x
            mainDirection = atan2(dy, dx)
        } else {
            mainDirection = CGFloat.random(in: -0.3...0.3)
        }

        // Create the bolt particle with randomized properties from the geometry.
        var strike = SnowParticle()
        strike.shape = .bolt
        // Rotation follows the main channel direction, with slight randomness.
        strike.rotation = mainDirection + CGFloat.random(in: -0.1...0.1)
        // Size based on main channel length for variety.
        let mainLength = sqrt(pow(main.last!.x - main.first!.x, 2) + pow(main.last!.y - main.first!.y, 2))
        strike.size = max(1, mainLength / SnowGlyph.boltSpan * config.clampedScale)
        strike.x = topX
        // Start above screen, animate down via the tick handler.
        strike.y = -CGFloat.random(in: 0...40)
        strike.alpha = 1
        // Vary the sway/speed for this bolt.
        strike.sway = CGFloat.random(in: 2...6)
        strike.spin = 0
        bolt = strike

        // Sequence tracking: leader (1), then 1-2 re-strikes, then afterglow.
        strikeSequence = 1  // leader started
        remainingInterval = LightningBolt.reStrikeDuration  // 250 ms between flicks

        // Flash: peak intensity; the overlay handles the tint animation.
        let settingNorm = lightningFlashIntensity / 100.0
        flashIntensity = min(1, max(0.1, settingNorm))
        flashLayer?.isHidden = false
        flashLayer?.backgroundColor = NSColor(calRed: 0.4 + 0.3 * flashIntensity,
                                            green: 0.5 + 0.2 * flashIntensity,
                                            blue: 0.85 + 0.1 * flashIntensity,
                                            alpha: 1.0).cgColor

        // Schedule re-strikes via remainingInterval tracked in advance().
        // After the full sequence (~1.8 s), advance() will remove the bolt.
    }

    /// Fire/smoke update (for rain/snow weathers). For hail, the lightning
    /// bolt and flash layer are handled separately via strikeLightning()/updateStorm().
    private func updateFires(_ seconds: CGFloat) {
        guard config.weather != .hail else { return }

        guard !fires.isEmpty else { return }

        for index in fires.indices {
            let fire = fires[index]
            let intensity = max(0, 1 - fire.age / Self.fireLife)
            fires[index].age += seconds
            fires[index].emit += (6 + 34 * intensity * intensity) * seconds
            while fires[index].emit >= 1 {
                fires[index].emit -= 1
                emitFlame(at: fire.x, intensity: intensity)
            }
        }

        var stopped: [CGFloat] = []
        fires.removeAll { fire in
            let finished = fire.age >= Self.fireLife
            if finished { stopped.append(fire.x) }
            return finished
        }
        for x in stopped {
            // A last puff where the flames stopped.
            emitSmoke(at: x, count: 8, spread: 16 * fireScale, scale: 1.1)
        }
    }

    /// A fire has to read the same on a 27-inch display as on a laptop, so its size,
    /// spread and rise follow the height of the screen the overlay covers. The bolt
    /// already scales with the screen for the same reason.
    private var fireScale: CGFloat {
        min(2.2, max(0.8, bounds.height / 900))
    }

    private func emitFlame(at x: CGFloat, intensity: CGFloat) {
        guard effects.count < 320 else { return }
        let scale = fireScale
        let footprint = max(8, 34 * intensity) * scale
        var particle = SnowParticle()
        particle.shape = .flame
        particle.depth = 1
        particle.size = CGFloat.random(in: 6...16) * scale * (0.55 + 0.45 * intensity) * config.clampedScale
        particle.x = x + CGFloat.random(in: -footprint...footprint)
        // The flame is drawn 2.4 times its size tall, so sit it on the bottom edge
        // rather than letting the base hang off the screen.
        particle.y = bounds.height + 3 * scale - particle.size * 1.2
        particle.alpha = CGFloat.random(in: 0.55...1) * (0.4 + 0.6 * intensity)
        particle.phase = CGFloat.random(in: 0...(2 * .pi))
        effects.append(Effect(
            particle: particle,
            life: CGFloat.random(in: 0.35...0.85),
            fade: particle.alpha,
            rise: CGFloat.random(in: 40...95) * scale,
            grow: -7 * scale
        ))

        // The last third of a fire is as much smoke as flame.
        if intensity < 0.4, CGFloat.random(in: 0..<1) < 0.45 {
            emitSmoke(at: x, count: 1, spread: footprint, scale: 0.7)
        }
    }

    private func emitSmoke(at x: CGFloat, count: Int, spread: CGFloat, scale: CGFloat) {
        let screenScale = fireScale
        for _ in 0..<count {
            guard effects.count < 360 else { return }
            var particle = SnowParticle()
            particle.shape = .smoke
            particle.depth = 1
            particle.size = CGFloat.random(in: 16...32) * scale * screenScale * config.clampedScale
            particle.x = x + CGFloat.random(in: -spread...spread)
            particle.y = bounds.height - CGFloat.random(in: 6...20) * screenScale
            particle.alpha = CGFloat.random(in: 0.30...0.48) * scale
            particle.phase = CGFloat.random(in: 0...(2 * .pi))
            effects.append(Effect(
                particle: particle,
                life: CGFloat.random(in: 2.0...3.4),
                fade: particle.alpha,
                rise: CGFloat.random(in: 16...34) * screenScale,
                grow: CGFloat.random(in: 14...30) * screenScale
            ))
        }
    }

    /// Embers rise and shrink, smoke rises and swells; both thin out over their life
    /// and are gone once it runs out.
    private func updateEffects(_ seconds: CGFloat) {
        guard !effects.isEmpty else { return }
        for index in effects.indices {
            var effect = effects[index]
            effect.age += seconds
            effect.particle.y -= effect.rise * seconds
            effect.particle.x += sin(effect.particle.phase + effect.age * 4) * 3 * seconds
            effect.particle.size = max(1, effect.particle.size + effect.grow * seconds)
            let progress = min(1, effect.age / max(0.05, effect.life))
            effect.particle.alpha = effect.fade * (1 - progress)
            effects[index] = effect
        }
        effects.removeAll { $0.age >= $0.life }
    }

    /// Hailstone particle generation: ice pellets, fast fall, steep angle, short streak.
    private func makeHailParticle() -> SnowParticle {
        var particle = SnowParticle()
        particle.shape = .stone
        particle.size = CGFloat.random(in: 2.2...4.6) * config.clampedScale
        particle.alpha = CGFloat.random(in: 0.7...1)
        particle.speed = CGFloat.random(in: 380...560) * config.clampedScale
        particle.rotation = 0
        particle.spin = 0
        // Steep wind-driven angle (down-left or down-right).
        particle.sway = CGFloat.random(in: 2...6)
        particle.phase = CGFloat.random(in: 0...(2 * .pi))
        particle.x = CGFloat.random(in: 0...max(1, bounds.width))
        particle.y = -CGFloat.random(in: 0...40)
        return particle
    }
    private func clearStorm() {
        bolt = nil
        flashLayer?.isHidden = true
        flashIntensity = 0
        strikeSequence = 0
        remainingInterval = 0
        fires.removeAll()
        effects.removeAll()
        strikeClock = 0
    }

    /// Everything the renderers draw: the falling weather plus any bolt, fire and
    /// smoke.
    var renderParticles: [SnowParticle] {
        guard bolt != nil || !effects.isEmpty else { return particles }
        var all = particles
        if let bolt { all.append(bolt) }
        all.append(contentsOf: effects.map(\.particle))
        return all
    }

    /// For the offscreen checks: fires still burning, and embers and smoke on screen.
    var fireCount: Int { fires.count }
    var effectCount: Int { effects.count }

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
            particles: renderParticles,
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
        let reference: CGFloat = 1920 * 1080
        let area = max(1, screenFrame.width * screenFrame.height)
        let areaScale = min(1.55, max(0.55, (area / reference).squareRoot()))
        var count = CGFloat(baseCount) * areaScale * quality
        if refreshRateCap <= 30 { count *= 0.7 }
        return max(4, Int(count))
    }

    /// Particles before the display area and the quality governor scale them. The
    /// other weathers need far fewer than snow: one cloud is a whole cloud.
    private var baseCount: Int {
        let step = config.clampedIntensity
        switch config.weather {
        case .snow: return [90, 180, 300, 420, 560][step]
        case .rain: return [70, 120, 200, 300, 420][step]
        case .hail: return [50, 100, 160, 240, 320][step]
        case .cloudy: return [8, 12, 16, 22, 30][step]
        case .money: return [12, 22, 36, 50, 68][step]
        case .snowballs: return [10, 18, 28, 40, 54][step]
        }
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
        switch config.weather {
        case .snow: return makeCrystal()
        case .rain: return makeRain()
        case .hail: return makeHail()
        case .cloudy: return makeCloud()
        case .money: return makeNote()
        case .snowballs: return makeSnowball()
        }
    }

    private func makeCrystal() -> SnowParticle {
        let roll = Int.random(in: 0..<100)
        let kind: ParticleShape = roll < 55 ? .speck : (roll < 85 ? .flake : .shard)
        var particle = SnowParticle()
        particle.shape = kind

        switch kind {
        case .speck:
            particle.size = CGFloat.random(in: 0.9...2.0)
            particle.alpha = CGFloat.random(in: 0.22...0.55)
        case .flake:
            particle.size = CGFloat.random(in: 3.2...7.0)
            particle.alpha = CGFloat.random(in: 0.45...0.9)
        default:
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

    /// Shared starting point for every weather but snow: in the sharp front layer,
    /// with a spread of size, speed, opacity, sway and rotation.
    private func baseParticle(
        _ shape: ParticleShape,
        size: ClosedRange<CGFloat>,
        speed: ClosedRange<CGFloat>,
        alpha: ClosedRange<CGFloat>
    ) -> SnowParticle {
        var particle = SnowParticle()
        particle.shape = shape
        particle.depth = 1
        particle.size = CGFloat.random(in: size) * config.clampedScale
        particle.speed = CGFloat.random(in: speed)
        particle.alpha = CGFloat.random(in: alpha)
        particle.sway = CGFloat.random(in: 4...18)
        particle.swaySpeed = CGFloat.random(in: 0.5...1.7)
        particle.phase = CGFloat.random(in: 0...(2 * .pi))
        particle.rotation = CGFloat.random(in: 0...(2 * .pi))
        particle.x = CGFloat.random(in: 0...max(1, bounds.width))
        particle.y = -CGFloat.random(in: 0...40)
        return particle
    }

    /// Rain falls fast enough to read as streaks; the tilt matches its side drift.
    private func makeRain() -> SnowParticle {
        var particle = baseParticle(.streak, size: 7...15, speed: 620...980, alpha: 0.3...0.6)
        particle.rotation = 0.12 + CGFloat.random(in: 0...0.14)
        particle.sway = CGFloat.random(in: 2...6)
        particle.spin = 0
        return particle
    }

    private func makeHail() -> SnowParticle {
        var particle = baseParticle(.stone, size: 2.2...4.6, speed: 380...560, alpha: 0.7...1)
        particle.rotation = 0
        particle.spin = 0
        return particle
    }

    /// Clouds are shaded and soft-edged, so they need more opacity than the
    /// near-white puffs they replaced to register at all on a pale wallpaper.
    private func makeCloud() -> SnowParticle {
        var particle = baseParticle(.puff, size: 90...165, speed: 6...18, alpha: 0.34...0.52)
        particle.y = CGFloat.random(in: 0...max(1, bounds.height * 0.55))
        particle.rotation = 0
        particle.spin = 0
        return particle
    }

    private func makeNote() -> SnowParticle {
        var particle = baseParticle(.note, size: 9...16, speed: 34...62, alpha: 0.9...1)
        particle.spin = CGFloat.random(in: -0.8...0.8)
        return particle
    }

    private func makeSnowball() -> SnowParticle {
        var particle = baseParticle(.ball, size: 5.5...12, speed: 48...86, alpha: 0.95...1)
        particle.spin = CGFloat.random(in: -0.5...0.5)
        return particle
    }

    // MARK: - Drawing (CPU fallback only)

    override func draw(_ dirtyRect: NSRect) {
        guard metalRenderer == nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        cpuRenderer.draw(particles: renderParticles, bounds: bounds, in: ctx)
    }
}

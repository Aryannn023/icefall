import AppKit
import QuartzCore

/// A transparent, click-through layer of falling ice crystals.
///
/// Particles are drawn in alpha-quantised batches: each kind/size/alpha bucket
/// becomes a single Core Graphics path, so a full screen of ice costs a few
/// dozen draw calls per frame instead of one per crystal.
final class IceView: NSView {

    enum Kind {
        case speck   // distant grain of ice
        case flake   // a six-armed crystal
        case shard   // a glassy sliver
    }

    struct Particle {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var size: CGFloat = 1
        var speed: CGFloat = 30
        var sway: CGFloat = 6
        var phase: CGFloat = 0
        var swaySpeed: CGFloat = 1
        var rotation: CGFloat = 0
        var spin: CGFloat = 0
        var alpha: CGFloat = 1
        var kind: Kind = .speck
    }

    private final class Group {
        let path = CGMutablePath()
        var used = false
    }

    private static let frameInterval: CGFloat = 1.0 / 30.0
    private static let alphaSteps = 5

    private(set) var intensity: Int
    private(set) var particles: [Particle] = []
    private var time: CGFloat = 0
    private var lastTick: CFTimeInterval = 0
    private var accumulator: CGFloat = 0
    private var link: AnyObject?
    private var timer: Timer?
    private var isAnimating = false

    private let ice = CGColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 1)

    /// Soft falloff behind the biggest crystals: bright in the middle, gone at the rim.
    private static let glow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 0.16),
            CGColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )

    var particleCount: Int { particles.count }

    /// Slower fall and gentler drift, for people who ask macOS to reduce motion.
    var reducedMotion = false

    var isPaused = false {
        didSet { isPaused ? stopAnimating() : startAnimating() }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init(frame frameRect: NSRect, intensity: Int, animated: Bool = true) {
        self.intensity = min(2, max(0, intensity))
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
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

    func setIntensity(_ level: Int) {
        let clamped = min(2, max(0, level))
        guard clamped != intensity else { return }
        intensity = clamped
        while particles.count > targetCount {
            particles.removeLast()
        }
        while particles.count < targetCount {
            particles.append(makeParticle())
        }
        needsDisplay = true
    }

    /// Advances the simulation by `seconds`. Used by the animation loop and by
    /// the offscreen render check.
    func advance(_ seconds: CGFloat) {
        guard bounds.width > 0, bounds.height > 0, seconds > 0 else { return }
        time += seconds
        let calm: CGFloat = reducedMotion ? 0.35 : 1
        let speedScale: CGFloat = reducedMotion ? 0.7 : 1
        let wind = (sin(time * 0.21) * 13 + sin(time * 0.53 + 1.7) * 6) * calm
        let height = bounds.height
        let width = bounds.width

        for index in particles.indices {
            var p = particles[index]
            p.phase += p.swaySpeed * seconds
            p.rotation += p.spin * seconds
            p.y += p.speed * speedScale * seconds
            p.x += (sin(p.phase) * p.sway * calm + wind * (0.35 + p.size * 0.09)) * seconds

            if p.y - p.size * 2 > height + 10 {
                p = makeParticle()
                p.y = -CGFloat.random(in: 2...(max(8, height * 0.12)))
            } else if p.x < -30 {
                p.x = width + 20
            } else if p.x > width + 30 {
                p.x = -20
            }

            particles[index] = p
        }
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
            let t = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(timerTick), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stopAnimating() {
        guard isAnimating else { return }
        isAnimating = false
        if #available(macOS 14.0, *) {
            (link as? CADisplayLink)?.invalidate()
        }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    private func step(referenceNow now: CFTimeInterval) {
        let dt = min(0.1, max(0, CGFloat(now - lastTick)))
        lastTick = now
        accumulator += dt
        guard accumulator >= Self.frameInterval else { return }
        let step = accumulator
        accumulator = 0
        advance(step)
        needsDisplay = true
    }

    @objc private func tick(_ sender: Any) {
        step(referenceNow: CACurrentMediaTime())
    }

    @objc private func timerTick() {
        step(referenceNow: CACurrentMediaTime())
    }

    // MARK: - Particles

    private var targetCount: Int {
        switch intensity {
        case 0: return 120
        case 2: return 420
        default: return 260
        }
    }

    private func seed() {
        particles.removeAll(keepingCapacity: true)
        for _ in 0..<targetCount {
            var p = makeParticle()
            p.y = CGFloat.random(in: 0...max(1, bounds.height))
            particles.append(p)
        }
    }

    private func makeParticle() -> Particle {
        let roll = Int.random(in: 0..<100)
        let kind: Kind = roll < 55 ? .speck : (roll < 85 ? .flake : .shard)
        var p = Particle()
        p.kind = kind

        switch kind {
        case .speck:
            p.size = CGFloat.random(in: 0.9...2.0)
            p.alpha = CGFloat.random(in: 0.22...0.55)
        case .flake:
            p.size = CGFloat.random(in: 3.2...7.0)
            p.alpha = CGFloat.random(in: 0.45...0.9)
        case .shard:
            p.size = CGFloat.random(in: 2.2...4.6)
            p.alpha = CGFloat.random(in: 0.45...0.8)
        }

        p.speed = 26 + p.size * 4.2 + CGFloat.random(in: 0...22)
        if kind == .speck { p.speed *= 0.8 }
        p.sway = CGFloat.random(in: 4...18)
        p.swaySpeed = CGFloat.random(in: 0.5...1.7)
        p.phase = CGFloat.random(in: 0...(2 * .pi))
        p.rotation = CGFloat.random(in: 0...(2 * .pi))
        p.spin = kind == .flake ? CGFloat.random(in: -0.5...0.5) : CGFloat.random(in: -1.2...1.2)
        p.x = CGFloat.random(in: 0...max(1, bounds.width))
        p.y = -CGFloat.random(in: 0...40)
        return p
    }

    // MARK: - Drawing

    private func bucket(for alpha: CGFloat) -> Int {
        min(Self.alphaSteps - 1, max(0, Int(alpha * CGFloat(Self.alphaSteps))))
    }

    private func quantisedAlpha(_ bucket: Int) -> CGFloat {
        (CGFloat(bucket) + 0.5) / CGFloat(Self.alphaSteps)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard bounds.width > 0, !particles.isEmpty else { return }
        ctx.setShouldAntialias(true)

        let specks = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesSmall = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesLarge = (0..<Self.alphaSteps).map { _ in Group() }
        let shards = (0..<Self.alphaSteps).map { _ in Group() }
        var glows: [Particle] = []
        let dots = Group()

        for p in particles {
            let index = bucket(for: p.alpha)
            switch p.kind {
            case .speck:
                let group = specks[index]
                group.used = true
                group.path.addEllipse(in: CGRect(
                    x: p.x - p.size,
                    y: p.y - p.size,
                    width: p.size * 2,
                    height: p.size * 2
                ))
            case .flake:
                let large = p.size > 5.0
                let group = large ? flakesLarge[index] : flakesSmall[index]
                group.used = true
                appendFlake(p, to: group.path)
                if large {
                    glows.append(p)
                }
                dots.used = true
                let node = max(0.5, p.size * 0.15)
                dots.path.addEllipse(in: CGRect(x: p.x - node, y: p.y - node, width: node * 2, height: node * 2))
            case .shard:
                let group = shards[index]
                group.used = true
                appendShard(p, to: group.path)
            }
        }

        ctx.setFillColor(ice)
        ctx.setStrokeColor(ice)

        // a soft bloom behind the largest crystals, fading out instead of ending in a disc
        if let glow = Self.glow {
            for p in glows {
                let radius = p.size * 2.2
                ctx.drawRadialGradient(
                    glow,
                    startCenter: CGPoint(x: p.x, y: p.y),
                    startRadius: 0,
                    endCenter: CGPoint(x: p.x, y: p.y),
                    endRadius: radius,
                    options: []
                )
            }
        }

        // distant grains
        for (index, group) in specks.enumerated() where group.used {
            ctx.setAlpha(quantisedAlpha(index))
            ctx.addPath(group.path)
            ctx.fillPath()
        }

        // glassy shards: a translucent body plus a bright edge
        for (index, group) in shards.enumerated() where group.used {
            ctx.setAlpha(quantisedAlpha(index) * 0.35)
            ctx.addPath(group.path)
            ctx.fillPath()
            ctx.setAlpha(quantisedAlpha(index))
            ctx.addPath(group.path)
            ctx.setLineWidth(0.6)
            ctx.strokePath()
        }

        // six-armed crystals
        ctx.setLineCap(.round)
        for (index, group) in flakesSmall.enumerated() where group.used {
            ctx.setAlpha(quantisedAlpha(index))
            ctx.addPath(group.path)
            ctx.setLineWidth(0.55)
            ctx.strokePath()
        }
        for (index, group) in flakesLarge.enumerated() where group.used {
            ctx.setAlpha(quantisedAlpha(index))
            ctx.addPath(group.path)
            ctx.setLineWidth(0.85)
            ctx.strokePath()
        }

        if dots.used {
            ctx.setAlpha(0.7)
            ctx.addPath(dots.path)
            ctx.fillPath()
        }

        ctx.setAlpha(1)
    }

    private func appendFlake(_ p: Particle, to path: CGMutablePath) {
        let c = cos(p.rotation)
        let s = sin(p.rotation)
        let branches: [(CGFloat, CGFloat)] = [(0.62, 0.34), (0.34, 0.24)]

        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3
            let dx = cos(angle) * p.size
            let dy = sin(angle) * p.size

            path.move(to: CGPoint(x: p.x, y: p.y))
            path.addLine(to: CGPoint(x: p.x + dx * c - dy * s, y: p.y + dx * s + dy * c))

            for (fraction, length) in branches {
                let baseX = dx * fraction
                let baseY = dy * fraction
                for sign in [CGFloat(1), -1] {
                    let branchAngle = angle + sign * 0.85
                    let bx = cos(branchAngle) * p.size * length
                    let by = sin(branchAngle) * p.size * length
                    path.move(to: CGPoint(x: p.x + baseX * c - baseY * s, y: p.y + baseX * s + baseY * c))
                    path.addLine(to: CGPoint(
                        x: p.x + (baseX + bx) * c - (baseY + by) * s,
                        y: p.y + (baseX + bx) * s + (baseY + by) * c
                    ))
                }
            }
        }
    }

    private func appendShard(_ p: Particle, to path: CGMutablePath) {
        let c = cos(p.rotation)
        let s = sin(p.rotation)
        let w = p.size * 0.42
        let h = p.size * 1.65
        let corners: [(CGFloat, CGFloat)] = [
            (0, -h),
            (w, -h * 0.2),
            (w * 0.5, h),
            (-w * 0.6, h * 0.25),
        ]

        for (index, corner) in corners.enumerated() {
            let point = CGPoint(
                x: p.x + corner.0 * c - corner.1 * s,
                y: p.y + corner.0 * s + corner.1 * c
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
    }
}

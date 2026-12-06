import AppKit
import QuartzCore

/// Draws settled snow.
///
/// This lives in its own overlay window, above normal windows, even when the
/// falling crystals are configured to fall *behind* windows — snow that piles up on
/// a window's top edge has to be visible there, or the effect makes no sense. See
/// the layering note in `AppDelegate`.
final class PileView: NSView {

    let store: PileStore
    private let screenFrame: CGRect
    /// The overlay's rectangle in global AppKit coordinates, for hit testing.
    var overlayFrame: CGRect { screenFrame }
    private var sparkleTimer: Timer?
    private var rangoliImage: CGImage?
    private var rangoliImageWidth: CGFloat = 0
    private var rangoliImageScale: CGFloat = 0

    private static let body = CGColor(srgbRed: 0.93, green: 0.97, blue: 1.0, alpha: 0.9)
    private static let highlight = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.8)
    private static let shadow = CGColor(srgbRed: 0.16, green: 0.22, blue: 0.32, alpha: 0.22)

    private static let plowBody = CGColor(srgbRed: 0.98, green: 0.63, blue: 0.13, alpha: 1)
    private static let plowDark = CGColor(srgbRed: 0.45, green: 0.24, blue: 0.04, alpha: 1)
    private static let plowSteel = CGColor(srgbRed: 0.82, green: 0.86, blue: 0.92, alpha: 1)
    private static let plowGlass = CGColor(srgbRed: 0.62, green: 0.82, blue: 0.98, alpha: 1)
    private static let plowTire = CGColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1)

    private static let ballBody = CGColor(srgbRed: 0.97, green: 0.99, blue: 1.0, alpha: 0.97)
    private static let ballShade = CGColor(srgbRed: 0.66, green: 0.76, blue: 0.90, alpha: 0.55)
    private static let coal = CGColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1)
    private static let carrot = CGColor(srgbRed: 0.95, green: 0.55, blue: 0.10, alpha: 1)
    private static let scarfRed = CGColor(srgbRed: 0.82, green: 0.16, blue: 0.18, alpha: 1)
    private static let lightWire = CGColor(srgbRed: 0.18, green: 0.22, blue: 0.28, alpha: 0.55)
    private static let lights: [CGColor] = [
        CGColor(srgbRed: 0.95, green: 0.20, blue: 0.20, alpha: 1),
        CGColor(srgbRed: 0.25, green: 0.78, blue: 0.35, alpha: 1),
        CGColor(srgbRed: 1.0, green: 0.80, blue: 0.20, alpha: 1),
        CGColor(srgbRed: 0.30, green: 0.55, blue: 1.0, alpha: 1),
        CGColor(srgbRed: 0.85, green: 0.35, blue: 0.85, alpha: 1)
    ]
    /// Diwali keeps the same strand but in marigold, gold, deep red and warm white.
    private static let warmLights: [CGColor] = [
        CGColor(srgbRed: 1.0, green: 0.68, blue: 0.12, alpha: 1),
        CGColor(srgbRed: 0.98, green: 0.42, blue: 0.06, alpha: 1),
        CGColor(srgbRed: 0.85, green: 0.16, blue: 0.10, alpha: 1),
        CGColor(srgbRed: 1.0, green: 0.88, blue: 0.48, alpha: 1),
        CGColor(srgbRed: 1.0, green: 0.96, blue: 0.82, alpha: 1)
    ]
    private static let diyaClay = CGColor(srgbRed: 0.52, green: 0.25, blue: 0.14, alpha: 1)
    private static let diyaRim = CGColor(srgbRed: 0.84, green: 0.52, blue: 0.27, alpha: 0.9)
    private static let diyaGlow = CGColor(srgbRed: 1.0, green: 0.58, blue: 0.14, alpha: 0.16)
    private static let diyaFlame = CGColor(srgbRed: 1.0, green: 0.52, blue: 0.08, alpha: 0.95)
    private static let diyaCore = CGColor(srgbRed: 1.0, green: 0.91, blue: 0.56, alpha: 0.98)
    private static let rangoli: [CGColor] = [
        CGColor(srgbRed: 0.86, green: 0.16, blue: 0.12, alpha: 0.92),
        CGColor(srgbRed: 0.98, green: 0.52, blue: 0.08, alpha: 0.92),
        CGColor(srgbRed: 1.0, green: 0.80, blue: 0.22, alpha: 0.92),
        CGColor(srgbRed: 0.88, green: 0.30, blue: 0.48, alpha: 0.88),
        CGColor(srgbRed: 0.32, green: 0.58, blue: 0.28, alpha: 0.88)
    ]
    private static let treeGreen = CGColor(srgbRed: 0.15, green: 0.48, blue: 0.28, alpha: 1)
    private static let treeEdge = CGColor(srgbRed: 0.09, green: 0.32, blue: 0.19, alpha: 1)
    private static let treeTrunk = CGColor(srgbRed: 0.42, green: 0.26, blue: 0.12, alpha: 1)
    private static let treePot = CGColor(srgbRed: 0.72, green: 0.22, blue: 0.18, alpha: 1)
    private static let treeStar = CGColor(srgbRed: 1.0, green: 0.85, blue: 0.25, alpha: 1)
    private static let ornaments: [CGColor] = [
        CGColor(srgbRed: 0.95, green: 0.25, blue: 0.25, alpha: 1),
        CGColor(srgbRed: 1.0, green: 0.82, blue: 0.25, alpha: 1),
        CGColor(srgbRed: 0.30, green: 0.55, blue: 1.0, alpha: 1)
    ]

    init(overlay: CGRect, store: PileStore) {
        self.screenFrame = overlay
        self.store = store
        super.init(frame: NSRect(origin: .zero, size: overlay.size))
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("PileView is created in code")
    }

    deinit {
        sparkleTimer?.invalidate()
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The overlay must accept the first click on a ball without needing activation.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Sparkle only exists while there is snow to sparkle on, so the redraw timer
    /// stops itself with the last pile.
    func startSparkling() {
        // Snow twinkles slowly; Diwali flames and rangoli want a cheap redraw. 6 Hz
        // is enough for a gentle flicker and keeps the full-screen overlay cheap.
        let interval: TimeInterval = store.animatedDecoration ? 1.0 / 6.0 : 0.5
        if let timer = sparkleTimer, abs(timer.timeInterval - interval) < 0.001 { return }
        sparkleTimer?.invalidate()
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(twinkle), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        sparkleTimer = timer
    }

    func stopSparkling() {
        sparkleTimer?.invalidate()
        sparkleTimer = nil
    }

    @objc private func twinkle() {
        guard !store.isEmpty || store.showDockEdge || store.showsDiwaliDecor else {
            stopSparkling()
            return
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        let start = CACurrentMediaTime()
        ctx.clear(bounds)
        let piles = store.drawablePiles()
        ctx.setShouldAntialias(true)

        let time = CGFloat(CACurrentMediaTime())
        drawRangoli(in: ctx, time: time)
        for pile in piles {
            draw(pile: pile, in: ctx, time: time)
        }

        drawChristmasLights(in: ctx)
        drawDiyas(in: ctx, time: time)
        drawObjects(in: ctx)
        drawCleaner(in: ctx, time: time)

        if store.showDockEdge, let edge = store.dockEdge {
            drawDockEdge(edge, in: ctx)
        }

        if ProcessInfo.processInfo.environment["ICEFALL_DEBUG"] != nil {
            let cost = CACurrentMediaTime() - start
            drawCost = drawCost * 0.85 + cost * 0.15
            drawCount += 1
            if drawCount % 40 == 0 {
                NSLog("Icefall pile overlay: avg=%.2fms piles=%d", drawCost * 1000, piles.count)
            }
        }
    }

    private var drawCost: CFTimeInterval = 0
    private var drawCount = 0

    /// Snowballs and snowmen, drawn in code on the pile overlay so they appear with
    /// both the Metal and Core Graphics falling-snow renderers.
    private func drawObjects(in ctx: CGContext) {
        for ball in store.balls {
            drawBall(ball, in: ctx)
        }
        for snowman in store.snowmen {
            drawSnowman(snowman, in: ctx)
        }
        for tree in store.trees {
            drawTree(tree, in: ctx)
        }
    }

    /// A strand of coloured bulbs along each window edge, skipping the columns the
    /// window tracker says are hidden by a window in front.
    private func drawChristmasLights(in ctx: CGContext) {
        guard store.showChristmasLights else { return }
        let palette = store.warmLights ? Self.warmLights : Self.lights
        for (frame, visible) in store.lightStrings() {
            let baseY = screenFrame.maxY - frame.maxY
            guard baseY > -20, baseY < bounds.height + 20 else { continue }
            let spacing: CGFloat = 22
            var previous: CGFloat? = nil
            var colorIndex = 0
            var x = frame.minX + 8
            while x <= frame.maxX - 8 {
                let column = Int((x - frame.minX) / SnowPile.columnWidth)
                let isVisible = visible.indices.contains(column) ? visible[column] : true
                let vx = x - screenFrame.minX
                if isVisible && vx >= -20 && vx <= bounds.width + 20 {
                    if let prev = previous {
                        ctx.setStrokeColor(Self.lightWire)
                        ctx.setLineWidth(0.8)
                        ctx.move(to: CGPoint(x: prev, y: baseY + 1))
                        ctx.addLine(to: CGPoint(x: vx, y: baseY + 1))
                        ctx.strokePath()
                    }
                    let bulbY = baseY + 6
                    let color = palette[colorIndex % palette.count]
                    ctx.setFillColor(color)
                    ctx.fillEllipse(in: CGRect(x: vx - 3, y: bulbY - 3, width: 6, height: 6))
                    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.7))
                    ctx.fillEllipse(in: CGRect(x: vx - 1.2, y: bulbY - 2, width: 2, height: 2))
                    previous = vx
                    colorIndex += 1
                } else {
                    previous = nil
                }
                x += spacing
            }
        }
    }

    /// Clay lamps along the visible parts of each window's top edge. The flame is
    /// a deterministic sine flicker with no allocation; Reduce Motion holds it still.
    private func drawDiyas(in ctx: CGContext, time: CGFloat) {
        let list = store.diyas()
        guard !list.isEmpty else { return }
        let scale = min(1.6, max(1.0, bounds.height / 900))

        for diya in list {
            let vx = diya.x - screenFrame.minX
            let base = screenFrame.maxY - diya.y
            guard vx > -24, vx < bounds.width + 24, base > -28, base < bounds.height + 28 else { continue }
            let phase = CGFloat(diya.seed % 628) / 100
            let flicker: CGFloat = store.reduceMotion
                ? 1
                : 0.84 + 0.16 * (0.5 + 0.5 * sin(time * 6.0 + phase))
            let lean: CGFloat = store.reduceMotion ? 0 : sin(time * 2.7 + phase) * 0.45 * scale

            ctx.setFillColor(Self.diyaGlow)
            ctx.setAlpha(0.7 + 0.3 * flicker)
            ctx.fillEllipse(in: CGRect(
                x: vx - 14 * scale,
                y: base - 24 * scale,
                width: 28 * scale,
                height: 28 * scale
            ))
            ctx.setAlpha(1)

            // The shallow clay bowl sits on the edge with its lip catching the light.
            ctx.setFillColor(Self.diyaClay)
            ctx.fillEllipse(in: CGRect(
                x: vx - 7 * scale,
                y: base - 6.3 * scale,
                width: 14 * scale,
                height: 6.3 * scale
            ))
            ctx.setStrokeColor(Self.diyaRim)
            ctx.setLineWidth(max(0.7, 1.1 * scale))
            ctx.strokeEllipse(in: CGRect(
                x: vx - 7 * scale,
                y: base - 6.3 * scale,
                width: 14 * scale,
                height: 6.3 * scale
            ))

            // Wick and two-layer flame.
            ctx.setStrokeColor(Self.diyaClay)
            ctx.setLineWidth(max(0.7, 0.9 * scale))
            ctx.move(to: CGPoint(x: vx, y: base - 6 * scale))
            ctx.addLine(to: CGPoint(x: vx, y: base - 8 * scale))
            ctx.strokePath()

            let flameX = vx + lean
            let flameHeight = (8.0 + 1.8 * flicker) * scale
            ctx.setFillColor(Self.diyaFlame)
            ctx.fillEllipse(in: CGRect(
                x: flameX - 2.6 * scale,
                y: base - 7.5 * scale - flameHeight,
                width: 5.2 * scale,
                height: flameHeight
            ))
            ctx.setFillColor(Self.diyaCore)
            ctx.fillEllipse(in: CGRect(
                x: flameX - 1.2 * scale,
                y: base - 8.2 * scale - flameHeight * 0.55,
                width: 2.4 * scale,
                height: flameHeight * 0.55
            ))
        }
    }

    /// A warm geometric rangoli band, either along the bottom of the display or on
    /// the Dock top when one is detected. It is deliberately a band, not a carpet:
    /// the desktop stays usable and the overlay stays cheap.
    private func drawRangoli(in ctx: CGContext, time: CGFloat) {
        guard store.showRangoli else { return }
        let surface = store.dockEdge?.y ?? screenFrame.minY
        let base = screenFrame.maxY - surface
        guard base > -30, base < bounds.height + 30 else { return }

        let inset: CGFloat = 28
        guard bounds.width > inset * 2 + 60 else { return }
        let step: CGFloat = 54
        let midY: CGFloat = 12
        let bandHeight: CGFloat = 24

        ctx.setFillColor(Self.rangoli[2])
        ctx.setAlpha(0.40)
        ctx.fill(CGRect(x: inset, y: base - 1.4, width: bounds.width - inset * 2, height: 1.8))

        // The band is static except for a gentle pulse, so build the rosettes once
        // per width and blit them instead of re-tessellating every frame.
        let scale = window?.backingScaleFactor ?? 2
        if rangoliImage == nil || abs(rangoliImageWidth - bounds.width) > 0.5 || abs(rangoliImageScale - scale) > 0.01 {
            rangoliImage = makeRangoliImage(width: bounds.width, height: bandHeight, scale: scale, inset: inset, step: step, midY: midY)
            rangoliImageWidth = bounds.width
            rangoliImageScale = scale
        }
        guard let image = rangoliImage else { return }

        let pulse: CGFloat = store.reduceMotion ? 1 : 0.86 + 0.14 * (0.5 + 0.5 * sin(time * 1.4))
        ctx.setAlpha(pulse)
        ctx.draw(image, in: CGRect(x: 0, y: base - bandHeight, width: bounds.width, height: bandHeight))
        ctx.setAlpha(1)
    }

    private func makeRangoliImage(width: CGFloat, height: CGFloat, scale: CGFloat, inset: CGFloat, step: CGFloat, midY: CGFloat) -> CGImage? {
        let pixelWidth = Int(ceil(width * scale))
        let pixelHeight = Int(ceil(height * scale))
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setShouldAntialias(true)

        var index = 0
        var x = inset + step / 2
        while x <= width - inset {
            for petal in 0..<8 {
                let angle = CGFloat(petal) * .pi / 4
                let px = x + cos(angle) * 9
                let py = midY + sin(angle) * 9
                context.setFillColor(Self.rangoli[(index + petal) % Self.rangoli.count])
                context.fillEllipse(in: CGRect(x: px - 3.0, y: py - 3.0, width: 6.0, height: 6.0))
            }
            context.setFillColor(Self.rangoli[(index + 2) % Self.rangoli.count])
            context.fillEllipse(in: CGRect(x: x - 3.4, y: midY - 3.4, width: 6.8, height: 6.8))
            context.setFillColor(Self.rangoli[(index + 4) % Self.rangoli.count])
            context.fillEllipse(in: CGRect(x: x - 1.5, y: midY - 1.5, width: 3.0, height: 3.0))
            index += 1
            x += step
        }
        return context.makeImage()
    }

    private func drawTree(_ tree: Tree, in ctx: CGContext) {
        let vx = tree.x - screenFrame.minX
        let baseY = screenFrame.maxY - tree.y
        guard vx > -80, vx < bounds.width + 80, baseY > -160, baseY < bounds.height + 160 else { return }
        let s = min(1.6, max(0.8, bounds.height / 900))

        // Pot and trunk.
        ctx.setFillColor(Self.treeTrunk)
        ctx.fill(CGRect(x: vx - 4 * s, y: baseY - 14 * s, width: 8 * s, height: 14 * s))
        ctx.setFillColor(Self.treePot)
        let pot = CGMutablePath()
        pot.move(to: CGPoint(x: vx - 10 * s, y: baseY))
        pot.addLine(to: CGPoint(x: vx + 10 * s, y: baseY))
        pot.addLine(to: CGPoint(x: vx + 7 * s, y: baseY - 12 * s))
        pot.addLine(to: CGPoint(x: vx - 7 * s, y: baseY - 12 * s))
        pot.closeSubpath()
        ctx.addPath(pot)
        ctx.fillPath()

        // Three evergreen tiers.
        let tiers: [(y0: CGFloat, y1: CGFloat, half: CGFloat)] = [
            (12, 44, 26), (30, 62, 20), (46, 78, 14)
        ]
        for tier in tiers {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: vx - tier.half * s, y: baseY - tier.y0 * s))
            path.addLine(to: CGPoint(x: vx + tier.half * s, y: baseY - tier.y0 * s))
            path.addLine(to: CGPoint(x: vx, y: baseY - tier.y1 * s))
            path.closeSubpath()
            ctx.setFillColor(Self.treeGreen)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(Self.treeEdge)
            ctx.setLineWidth(1)
            ctx.addPath(path)
            ctx.strokePath()
        }

        // Star on top.
        ctx.setFillColor(Self.treeStar)
        let starY = baseY - 84 * s
        let star = CGMutablePath()
        let outer = 6 * s
        let inner = 2.6 * s
        for i in 0..<10 {
            let angle = CGFloat(i) * .pi / 5 - .pi / 2
            let radius = i % 2 == 0 ? outer : inner
            let point = CGPoint(x: vx + cos(angle) * radius, y: starY + sin(angle) * radius)
            if i == 0 { star.move(to: point) } else { star.addLine(to: point) }
        }
        star.closeSubpath()
        ctx.addPath(star)
        ctx.fillPath()

        // Baubles.
        let spots: [(Int, CGFloat, CGFloat)] = [
            (0, -0.45, 22), (1, 0.35, 30), (2, -0.15, 44), (0, 0.2, 58)
        ]
        for (colour, dx, dy) in spots {
            ctx.setFillColor(Self.ornaments[colour % Self.ornaments.count])
            let ox = vx + dx * 26 * s
            let oy = baseY - dy * s
            ctx.fillEllipse(in: CGRect(x: ox - 2.4 * s, y: oy - 2.4 * s, width: 4.8 * s, height: 4.8 * s))
        }
    }

    private func drawBall(_ ball: Snowball, in ctx: CGContext) {
        let vx = ball.x - screenFrame.minX
        let vy = screenFrame.maxY - ball.y
        let r = max(2, ball.radius)
        guard vx > -r - 60, vx < bounds.width + r + 60, vy > -r - 60, vy < bounds.height + r + 60 else { return }

        ctx.setFillColor(Self.ballShade)
        ctx.fillEllipse(in: CGRect(x: vx - r + 1.5, y: vy - r + 2.5, width: r * 2, height: r * 2))
        ctx.setFillColor(Self.ballBody)
        ctx.fillEllipse(in: CGRect(x: vx - r, y: vy - r, width: r * 2, height: r * 2))
        ctx.setStrokeColor(Self.ballShade)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: vx - r, y: vy - r, width: r * 2, height: r * 2))

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.75))
        let hr = max(1, r * 0.28)
        ctx.fillEllipse(in: CGRect(x: vx - r * 0.42, y: vy - r * 0.52, width: hr * 2, height: hr * 2))
    }

    private func drawSnowman(_ snowman: Snowman, in ctx: CGContext) {
        let vx = snowman.x - screenFrame.minX
        let groundY = screenFrame.maxY - snowman.y
        let s = snowman.scale
        let rBottom = 22 * s
        let rMid = 15 * s
        let rTop = 11 * s
        guard groundY > -140, groundY < bounds.height + 140 else { return }

        let bottomCenter = CGPoint(x: vx, y: groundY - rBottom)
        let midCenter = CGPoint(x: vx, y: bottomCenter.y - (rBottom + rMid) + 3 * s)
        let topCenter = CGPoint(x: vx, y: midCenter.y - (rMid + rTop) + 3 * s)

        // Shadow on the edge.
        ctx.setFillColor(Self.ballShade)
        ctx.fillEllipse(in: CGRect(x: vx - rBottom, y: groundY - 3 * s, width: rBottom * 2, height: 7 * s))

        for (center, radius) in [(bottomCenter, rBottom), (midCenter, rMid), (topCenter, rTop)] {
            ctx.setFillColor(Self.ballBody)
            ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            ctx.setStrokeColor(Self.ballShade)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }

        // Buttons.
        ctx.setFillColor(Self.coal)
        for offset in [-0.4, 0.05, 0.5] {
            let by = midCenter.y + CGFloat(offset) * rMid
            ctx.fillEllipse(in: CGRect(x: midCenter.x - 1.3 * s, y: by - 1.3 * s, width: 2.6 * s, height: 2.6 * s))
        }

        // Eyes.
        for dx in [-0.35, 0.35] {
            let ex = topCenter.x + CGFloat(dx) * rTop
            let ey = topCenter.y - rTop * 0.18
            ctx.fillEllipse(in: CGRect(x: ex - 1.6 * s, y: ey - 1.6 * s, width: 3.2 * s, height: 3.2 * s))
        }

        // Carrot nose.
        ctx.setFillColor(Self.carrot)
        let nose = CGMutablePath()
        nose.move(to: CGPoint(x: topCenter.x, y: topCenter.y))
        nose.addLine(to: CGPoint(x: topCenter.x + rTop * 0.95, y: topCenter.y + rTop * 0.12))
        nose.addLine(to: CGPoint(x: topCenter.x, y: topCenter.y + rTop * 0.28))
        nose.closeSubpath()
        ctx.addPath(nose)
        ctx.fillPath()

        // Scarf.
        ctx.setStrokeColor(Self.scarfRed)
        ctx.setLineWidth(3 * s)
        ctx.setLineCap(.round)
        let scarfY = topCenter.y + rTop * 0.82
        ctx.move(to: CGPoint(x: vx - rTop, y: scarfY))
        ctx.addLine(to: CGPoint(x: vx + rTop, y: scarfY))
        ctx.strokePath()
        ctx.move(to: CGPoint(x: vx + rTop * 0.5, y: scarfY))
        ctx.addLine(to: CGPoint(x: vx + rTop * 0.95, y: scarfY + rTop * 0.7))
        ctx.strokePath()
    }

    /// The cleaner, drawn entirely in code. It lives on this pile overlay, so it
    /// appears no matter which engine draws the falling snow.
    private func drawCleaner(in ctx: CGContext, time: CGFloat) {
        let cleaner = store.cleaner
        guard cleaner.isRunning else { return }
        let w = Cleaner.width
        let h = Cleaner.height
        let vx = cleaner.position.x - screenFrame.minX
        let vy = screenFrame.maxY - cleaner.position.y
        guard vx > -w, vx < bounds.width + w, vy > -h, vy < bounds.height + h else { return }

        ctx.saveGState()
        ctx.translateBy(x: vx, y: vy)
        if cleaner.facing < 0 { ctx.scaleBy(x: -1, y: 1) }
        ctx.setShouldAntialias(true)

        let halfW = w / 2

        // Contact shadow on the edge.
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.12, blue: 0.16, alpha: 0.18))
        ctx.fillEllipse(in: CGRect(x: -halfW + 4, y: -2, width: w - 6, height: 5))

        // Blade at the front.
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: halfW - 8, y: -1))
        blade.addLine(to: CGPoint(x: halfW + 2, y: -1))
        blade.addLine(to: CGPoint(x: halfW - 1, y: -15))
        blade.addLine(to: CGPoint(x: halfW - 11, y: -12))
        blade.closeSubpath()
        ctx.setFillColor(Self.plowSteel)
        ctx.addPath(blade)
        ctx.fillPath()
        ctx.setStrokeColor(Self.plowDark)
        ctx.setLineWidth(1)
        ctx.addPath(blade)
        ctx.strokePath()

        // Chassis.
        let chassis = CGPath(roundedRect: CGRect(x: -halfW + 3, y: -20, width: w - 14, height: 14), cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(Self.plowBody)
        ctx.addPath(chassis)
        ctx.fillPath()
        ctx.setStrokeColor(Self.plowDark)
        ctx.setLineWidth(1.2)
        ctx.addPath(chassis)
        ctx.strokePath()

        // Cab.
        let cab = CGPath(roundedRect: CGRect(x: -halfW + 8, y: -h + 2, width: 22, height: 14), cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(Self.plowBody)
        ctx.addPath(cab)
        ctx.fillPath()
        ctx.setStrokeColor(Self.plowDark)
        ctx.addPath(cab)
        ctx.strokePath()

        // Window.
        let window = CGPath(roundedRect: CGRect(x: -halfW + 11, y: -h + 5, width: 10, height: 7), cornerWidth: 2, cornerHeight: 2, transform: nil)
        ctx.setFillColor(Self.plowGlass)
        ctx.addPath(window)
        ctx.fillPath()

        // Wheels.
        ctx.setFillColor(Self.plowTire)
        ctx.fillEllipse(in: CGRect(x: -halfW + 8, y: -7, width: 10, height: 10))
        ctx.fillEllipse(in: CGRect(x: halfW - 24, y: -7, width: 10, height: 10))
        ctx.setFillColor(Self.plowSteel)
        ctx.fillEllipse(in: CGRect(x: -halfW + 11, y: -4, width: 4, height: 4))
        ctx.fillEllipse(in: CGRect(x: halfW - 21, y: -4, width: 4, height: 4))

        // Pulsing beacon.
        let pulse = 0.55 + 0.45 * (0.5 + 0.5 * sin(time * 6))
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.25, blue: 0.15, alpha: pulse))
        ctx.fillEllipse(in: CGRect(x: -halfW + 15, y: -h - 3, width: 5, height: 5))

        // A little snow caught on the blade.
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.98, blue: 1.0, alpha: 0.95))
        let cap = CGMutablePath()
        cap.move(to: CGPoint(x: halfW - 8, y: -12))
        cap.addQuadCurve(to: CGPoint(x: halfW - 1, y: -15), control: CGPoint(x: halfW - 5, y: -18))
        cap.addQuadCurve(to: CGPoint(x: halfW - 9, y: -10), control: CGPoint(x: halfW - 3, y: -10))
        cap.closeSubpath()
        ctx.addPath(cap)
        ctx.fillPath()

        ctx.restoreGState()
    }

    /// Diagnostic: a thin green stroke where the app believes the Dock's top edge
    /// is. Drawn only while the "Show Dock edge" setting is on.
    private func drawDockEdge(_ edge: (minX: CGFloat, maxX: CGFloat, y: CGFloat), in ctx: CGContext) {
        let y = screenFrame.maxY - edge.y
        let x0 = edge.minX - screenFrame.minX
        let x1 = edge.maxX - screenFrame.minX
        guard y >= -2, y <= bounds.height + 2, x1 > x0 else { return }
        ctx.setStrokeColor(CGColor(srgbRed: 0.15, green: 0.9, blue: 0.35, alpha: 0.9))
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: x0, y: y))
        ctx.addLine(to: CGPoint(x: x1, y: y))
        ctx.strokePath()
    }

    private func draw(pile: (frame: CGRect, columns: [CGFloat], visible: [Bool]), in ctx: CGContext, time: CGFloat) {
        let columns = pile.columns
        let visible = pile.visible
        guard columns.count > 1 else { return }

        // Global AppKit y -> flipped view y.
        let baseY = screenFrame.maxY - pile.frame.maxY
        let originX = pile.frame.minX - screenFrame.minX
        let width = SnowPile.columnWidth
        guard baseY >= -20, baseY <= bounds.height + 20 else { return }

        // Build per-column points, marking occluded ones so the drift only draws on
        // the visible parts of the window's top edge.
        var points: [(point: CGPoint, visible: Bool)] = []
        points.reserveCapacity(columns.count)
        for (index, height) in columns.enumerated() {
            let x = originX + CGFloat(index) * width + width / 2
            guard x >= -width, x <= bounds.width + width else { continue }
            let isVisible = visible.indices.contains(index) ? visible[index] : true
            points.append((CGPoint(x: x, y: baseY - height), isVisible))
        }
        guard points.count > 1 else { return }

        // Draw each contiguous visible run separately so occluded gaps read as
        // empty rather than as a flat line along the base.
        var runs: [[(point: CGPoint, height: CGFloat)]] = []
        var current: [(point: CGPoint, height: CGFloat)] = []
        for (index, entry) in points.enumerated() {
            let height = columns[index]
            if entry.visible && height > 0.05 {
                current.append((entry.point, height))
            } else {
                if current.count > 1 { runs.append(current) }
                current.removeAll(keepingCapacity: true)
            }
        }
        if current.count > 1 { runs.append(current) }

        for run in runs {
            guard let first = run.first, let last = run.last else { continue }
            let body = CGMutablePath()
            body.move(to: CGPoint(x: first.point.x - width / 2, y: baseY))
            body.addLine(to: CGPoint(x: first.point.x - width / 2, y: first.point.y))
            // Smooth top edge with quadratic curves through midpoints.
            if run.count == 2 {
                body.addLine(to: run[1].point)
            } else {
                body.addLine(to: run[1].point)
                var i = 2
                while i < run.count {
                    let mid = CGPoint(
                        x: (run[i - 1].point.x + run[i].point.x) / 2,
                        y: (run[i - 1].point.y + run[i].point.y) / 2
                    )
                    body.addQuadCurve(to: mid, control: run[i - 1].point)
                    i += 1
                }
                body.addLine(to: last.point)
            }
            body.addLine(to: CGPoint(x: last.point.x + width / 2, y: last.point.y))
            body.addLine(to: CGPoint(x: last.point.x + width / 2, y: baseY))
            body.closeSubpath()

            let base = CGMutablePath()
            base.move(to: CGPoint(x: first.point.x - width / 2, y: baseY + 0.8))
            base.addLine(to: CGPoint(x: last.point.x + width / 2, y: baseY + 0.8))
            ctx.setStrokeColor(Self.shadow)
            ctx.setLineWidth(1.4)
            ctx.addPath(base)
            ctx.strokePath()

            ctx.setFillColor(Self.body)
            ctx.addPath(body)
            ctx.fillPath()

            // Bright top edge: the part facing the sky.
            let edge = CGMutablePath()
            edge.move(to: run[0].point)
            var j = 1
            while j < run.count {
                let mid = CGPoint(
                    x: (run[j - 1].point.x + run[j].point.x) / 2,
                    y: (run[j - 1].point.y + run[j].point.y) / 2
                )
                edge.addQuadCurve(to: mid, control: run[j - 1].point)
                j += 1
            }
            edge.addLine(to: run.last!.point)
            ctx.setStrokeColor(Self.highlight)
            ctx.setLineWidth(0.9)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(edge)
            ctx.strokePath()
        }

        if !store.reduceMotion {
            drawSparkles(columns: columns, originX: originX, baseY: baseY, width: width, visible: visible, in: ctx, time: time)
        }
    }

    /// Deterministic twinkles: the hash of a column decides whether it sparkles, so
    /// the highlights stay put instead of crawling along the drift.
    private func drawSparkles(
        columns: [CGFloat],
        originX: CGFloat,
        baseY: CGFloat,
        width: CGFloat,
        visible: [Bool],
        in ctx: CGContext,
        time: CGFloat
    ) {
        ctx.setFillColor(Self.highlight)
        for (index, height) in columns.enumerated() where height > 1.5 {
            guard visible.indices.contains(index), visible[index] else { continue }
            let hash = (index &* 2654435761) & 0xFFFF
            guard hash % 7 == 0 else { continue }
            let phase = CGFloat(hash % 100) / 100 * 2 * CGFloat.pi
            let alpha = 0.25 + 0.55 * (0.5 + 0.5 * sin(time * 1.6 + phase))
            let x = originX + CGFloat(index) * width + width / 2
            guard x >= 0, x <= bounds.width else { continue }
            let y = baseY - height + 0.6
            let radius: CGFloat = 0.55 + CGFloat(hash % 3) * 0.15
            ctx.setAlpha(alpha)
            ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        ctx.setAlpha(1)
    }
}

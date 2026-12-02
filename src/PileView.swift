import AppKit
import QuartzCore

/// Draws settled snow.
///
/// This lives in its own overlay window, above normal windows, even when the
/// falling crystals are configured to fall *behind* windows — snow that piles up on
/// a window's top edge has to be visible there, or the effect makes no sense. See
/// the layering note in `AppDelegate`.
final class PileView: NSView {

    private let store: PileStore
    private let screenFrame: CGRect
    private var sparkleTimer: Timer?

    private static let body = CGColor(srgbRed: 0.93, green: 0.97, blue: 1.0, alpha: 0.9)
    private static let highlight = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.8)
    private static let shadow = CGColor(srgbRed: 0.16, green: 0.22, blue: 0.32, alpha: 0.22)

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

    /// Sparkle only exists while there is snow to sparkle on, so the redraw timer
    /// stops itself with the last pile.
    func startSparkling() {
        guard sparkleTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(twinkle), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        sparkleTimer = timer
    }

    func stopSparkling() {
        sparkleTimer?.invalidate()
        sparkleTimer = nil
    }

    @objc private func twinkle() {
        guard !store.isEmpty else {
            stopSparkling()
            return
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let start = CACurrentMediaTime()
        ctx.clear(bounds)
        let piles = store.drawablePiles()
        guard !piles.isEmpty, bounds.width > 0 else { return }
        ctx.setShouldAntialias(true)

        let time = CGFloat(CACurrentMediaTime())
        for pile in piles {
            draw(pile: pile, in: ctx, time: time)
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

    private func draw(pile: (frame: CGRect, columns: [CGFloat]), in ctx: CGContext, time: CGFloat) {
        let columns = pile.columns
        guard columns.count > 1 else { return }

        // Global AppKit y -> flipped view y.
        let baseY = screenFrame.maxY - pile.frame.maxY
        let originX = pile.frame.minX - screenFrame.minX
        let width = SnowPile.columnWidth
        guard baseY >= -20, baseY <= bounds.height + 20 else { return }

        var top: [CGPoint] = []
        top.reserveCapacity(columns.count)
        for (index, height) in columns.enumerated() {
            let x = originX + CGFloat(index) * width + width / 2
            guard x >= -width, x <= bounds.width + width else { continue }
            top.append(CGPoint(x: x, y: baseY - height))
        }
        guard top.count > 1, let first = top.first, let last = top.last else { return }

        let body = CGMutablePath()
        body.move(to: CGPoint(x: first.x - width / 2, y: baseY))
        body.addLine(to: CGPoint(x: first.x - width / 2, y: first.y))
        for point in top {
            body.addLine(to: point)
        }
        body.addLine(to: CGPoint(x: last.x + width / 2, y: last.y))
        body.addLine(to: CGPoint(x: last.x + width / 2, y: baseY))
        body.closeSubpath()

        // A thin dark line under the drift instead of a CG shadow: the shadow blur
        // forced an offscreen pass across the window's whole width, which was the
        // single most expensive thing in the overlay.
        let base = CGMutablePath()
        base.move(to: CGPoint(x: first.x - width / 2, y: baseY + 0.8))
        base.addLine(to: CGPoint(x: last.x + width / 2, y: baseY + 0.8))
        ctx.setStrokeColor(Self.shadow)
        ctx.setLineWidth(1.4)
        ctx.addPath(base)
        ctx.strokePath()

        ctx.setFillColor(Self.body)
        ctx.addPath(body)
        ctx.fillPath()

        // Bright top edge: the part facing the sky.
        let edge = CGMutablePath()
        edge.addLines(between: top)
        ctx.setStrokeColor(Self.highlight)
        ctx.setLineWidth(0.9)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(edge)
        ctx.strokePath()

        drawSparkles(columns: columns, originX: originX, baseY: baseY, width: width, in: ctx, time: time)
    }

    /// Deterministic twinkles: the hash of a column decides whether it sparkles, so
    /// the highlights stay put instead of crawling along the drift.
    private func drawSparkles(
        columns: [CGFloat],
        originX: CGFloat,
        baseY: CGFloat,
        width: CGFloat,
        in ctx: CGContext,
        time: CGFloat
    ) {
        ctx.setFillColor(Self.highlight)
        for (index, height) in columns.enumerated() where height > 1.5 {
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

import CoreGraphics

/// The particle outlines, in one place, so the Core Graphics fallback and the Metal
/// sprite atlas can never drift apart.
enum SnowGlyph {

    /// Six arms with two pairs of side branches each, rotated as a whole.
    static func appendFlake(to path: CGMutablePath, center: CGPoint, size: CGFloat, rotation: CGFloat) {
        let c = cos(rotation)
        let s = sin(rotation)
        let branches: [(CGFloat, CGFloat)] = [(0.62, 0.34), (0.34, 0.24)]

        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3
            let dx = cos(angle) * size
            let dy = sin(angle) * size

            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c))

            for (fraction, length) in branches {
                let baseX = dx * fraction
                let baseY = dy * fraction
                for sign in [CGFloat(1), -1] {
                    let branchAngle = angle + sign * 0.85
                    let bx = cos(branchAngle) * size * length
                    let by = sin(branchAngle) * size * length
                    path.move(to: CGPoint(
                        x: center.x + baseX * c - baseY * s,
                        y: center.y + baseX * s + baseY * c
                    ))
                    path.addLine(to: CGPoint(
                        x: center.x + (baseX + bx) * c - (baseY + by) * s,
                        y: center.y + (baseX + bx) * s + (baseY + by) * c
                    ))
                }
            }
        }
    }

    /// A glassy sliver: a narrow quad, tallest along its long axis.
    static func appendShard(to path: CGMutablePath, center: CGPoint, size: CGFloat, rotation: CGFloat) {
        let c = cos(rotation)
        let s = sin(rotation)
        let w = size * 0.42
        let h = size * 1.65
        let corners: [(CGFloat, CGFloat)] = [
            (0, -h),
            (w, -h * 0.2),
            (w * 0.5, h),
            (-w * 0.6, h * 0.25),
        ]

        for (index, corner) in corners.enumerated() {
            let point = CGPoint(
                x: center.x + corner.0 * c - corner.1 * s,
                y: center.y + corner.0 * s + corner.1 * c
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
    }

    /// A banknote: a rounded rectangle wider than it is tall.
    static func appendNote(to path: CGMutablePath, center: CGPoint, halfWidth: CGFloat, rotation: CGFloat) {
        let rect = CGRect(
            x: -halfWidth,
            y: -halfWidth * 0.54,
            width: halfWidth * 2,
            height: halfWidth * 1.08
        )
        let body = CGPath(
            roundedRect: rect,
            cornerWidth: halfWidth * 0.12,
            cornerHeight: halfWidth * 0.12,
            transform: nil
        )
        path.addPath(body, transform: transform(center: center, rotation: rotation))
    }

    /// The rupee mark printed on a note: two bars and a leg.
    static func appendRupee(to path: CGMutablePath, center: CGPoint, height: CGFloat, rotation: CGFloat) {
        let half = height * 0.5
        let width = height * 0.34
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: -width * 0.5, y: -half * 0.75))
        mark.addLine(to: CGPoint(x: width * 0.5, y: -half * 0.75))
        mark.move(to: CGPoint(x: -width * 0.5, y: -half * 0.22))
        mark.addLine(to: CGPoint(x: width * 0.4, y: -half * 0.22))
        mark.move(to: CGPoint(x: width * 0.15, y: -half * 0.22))
        mark.addLine(to: CGPoint(x: -width * 0.4, y: half * 0.8))
        path.addPath(mark, transform: transform(center: center, rotation: rotation))
    }

    /// The geometry shared by the main channel and the side branches, so the
    /// two can be stroked at different widths without recomputing (or drifting).
    private static func boltGeometry(center: CGPoint, span: CGFloat) -> (main: [CGPoint], branches: [(CGPoint, CGPoint, CGPoint)]) {
        func hash(_ value: CGFloat, _ salt: Int) -> CGFloat {
            let s = sin(value * 12.9898 + CGFloat(salt) * 78.233)
            return s - floor(s)
        }

        let steps = 14
        let step = span / CGFloat(steps)
        let top = center.y - span / 2

        // Main channel: jagged, with offsets that grow slightly toward the
        // ground, the way a real bolt widens as it descends.
        var points: [CGPoint] = [CGPoint(x: center.x, y: top)]
        var x = center.x
        for index in 1...steps {
            let t = CGFloat(index) / CGFloat(steps)
            let magnitude = span * (0.05 + 0.07 * t)
            let sign: CGFloat = (index % 2 == 0) ? -1 : 1
            let jitter = (hash(center.x, index) - 0.5) * magnitude * 0.6
            x += sign * magnitude + jitter
            points.append(CGPoint(x: x, y: top + step * CGFloat(index)))
        }

        // Side branches: short, jagged forks off the main channel at a few
        // points along its length, alternating sides.
        var branches: [(CGPoint, CGPoint, CGPoint)] = []
        for branch in 0..<4 {
            let index = 3 + branch * 3
            guard index < points.count - 1 else { continue }
            let base = points[index]
            let side: CGFloat = (branch % 2 == 0) ? -1 : 1
            let length = span * (0.10 + 0.06 * hash(center.x, 100 + branch))
            let mid = CGPoint(
                x: base.x + side * length * 0.55 + (hash(center.x, 200 + branch) - 0.5) * length * 0.3,
                y: base.y + step * 0.9
            )
            let tip = CGPoint(
                x: base.x + side * length,
                y: base.y + step * 1.9
            )
            branches.append((base, mid, tip))
        }

        return (points, branches)
    }

    /// Lightning's main channel: a jagged bolt `span` tall, centred on `center`,
    /// dropping from its top to its bottom. Stroke this at the full channel width.
    static func appendBoltMain(to path: CGMutablePath, center: CGPoint, span: CGFloat) {
        let geometry = boltGeometry(center: center, span: span)
        path.move(to: geometry.main[0])
        for point in geometry.main.dropFirst() {
            path.addLine(to: point)
        }
    }

    /// Lightning's side branches: short forks off the main channel. Stroke these
    /// thinner than the main channel so the bolt keeps its hierarchy.
    static func appendBoltBranches(to path: CGMutablePath, center: CGPoint, span: CGFloat) {
        let geometry = boltGeometry(center: center, span: span)
        for (base, mid, tip) in geometry.branches {
            path.move(to: base)
            path.addLine(to: mid)
            path.addLine(to: tip)
        }
    }

    /// How tall a bolt is drawn for a particle of `size`. Both renderers use it, so
    /// the tip lands on the screen edge the simulation says it does.
    static let boltSpan: CGFloat = 1.8

    /// A flame: rounded at the base, tapering to a tip `height` above it, drawn in
    /// the flipped screen orientation both renderers share.
    static func appendFlame(to path: CGMutablePath, center: CGPoint, width: CGFloat, height: CGFloat) {
        let half = width * 0.5
        let base = center.y + height * 0.5
        let tip = center.y - height * 0.5
        path.move(to: CGPoint(x: center.x, y: tip))
        path.addCurve(
            to: CGPoint(x: center.x + half, y: center.y + height * 0.22),
            control1: CGPoint(x: center.x + half * 0.42, y: center.y - height * 0.24),
            control2: CGPoint(x: center.x + half, y: center.y - height * 0.02)
        )
        path.addCurve(
            to: CGPoint(x: center.x + half * 0.62, y: base),
            control1: CGPoint(x: center.x + half, y: center.y + height * 0.40),
            control2: CGPoint(x: center.x + half * 0.86, y: base)
        )
        path.addCurve(
            to: CGPoint(x: center.x - half * 0.62, y: base),
            control1: CGPoint(x: center.x + half * 0.24, y: base + height * 0.10),
            control2: CGPoint(x: center.x - half * 0.24, y: base + height * 0.10)
        )
        path.addCurve(
            to: CGPoint(x: center.x - half, y: center.y + height * 0.22),
            control1: CGPoint(x: center.x - half * 0.86, y: base),
            control2: CGPoint(x: center.x - half, y: center.y + height * 0.40)
        )
        path.addCurve(
            to: CGPoint(x: center.x, y: tip),
            control1: CGPoint(x: center.x - half, y: center.y - height * 0.02),
            control2: CGPoint(x: center.x - half * 0.42, y: center.y - height * 0.24)
        )
        path.closeSubpath()
    }

    /// A flame reads as fire through this ramp: a pale hot core at the base, then
    /// orange, then a deep red rim that all but disappears.
    static let flameTone = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 1.0, green: 0.97, blue: 0.82, alpha: 1.0),
            CGColor(srgbRed: 1.0, green: 0.76, blue: 0.28, alpha: 0.95),
            CGColor(srgbRed: 0.98, green: 0.42, blue: 0.10, alpha: 0.80),
            CGColor(srgbRed: 0.62, green: 0.12, blue: 0.03, alpha: 0.05),
        ] as CFArray,
        locations: [0.0, 0.42, 0.72, 1.0]
    )

    /// The warm halo a flame sits in, so a fire lights its spot instead of floating
    /// on it. It carries the readability on both light and dark wallpapers.
    static let flameGlow = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 1.0, green: 0.58, blue: 0.18, alpha: 0.45),
            CGColor(srgbRed: 1.0, green: 0.38, blue: 0.08, alpha: 0.0),
        ] as CFArray,
        locations: [0.35, 1.0]
    )

    /// Smoke left where a fire stopped: grey, soft and gone at the rim.
    static let smokeTone = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 0.60, green: 0.61, blue: 0.65, alpha: 0.55),
            CGColor(srgbRed: 0.48, green: 0.49, blue: 0.54, alpha: 0.0),
        ] as CFArray,
        locations: [0.30, 1.0]
    )

    /// The overlapping soft lobes of a smoke puff, in the sprite's unit square.
    static let smokeLobes: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [
        (0.42, 0.46, 0.26),
        (0.60, 0.42, 0.22),
        (0.52, 0.58, 0.20),
    ]

    /// A four-point golden spark: four long points with four short diagonal ones.
    static func appendSpark(to path: CGMutablePath, center: CGPoint, size: CGFloat, rotation: CGFloat) {
        let c = cos(rotation)
        let s = sin(rotation)
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4 - .pi / 2
            let radius = index % 2 == 0 ? size : size * 0.24
            let dx = cos(angle) * radius
            let dy = sin(angle) * radius
            let point = CGPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
    }

    /// A marigold petal: a soft fan, wider at the top than the base, with a gently
    /// ruffled crown.
    static func appendPetal(to path: CGMutablePath, center: CGPoint, size: CGFloat, rotation: CGFloat) {
        let c = cos(rotation)
        let s = sin(rotation)
        let w = size * 0.82
        let h = size * 1.08
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * c - y * s, y: center.y + x * s + y * c)
        }

        path.move(to: p(0, h))
        path.addCurve(to: p(w, 0), control1: p(w * 0.72, h * 0.62), control2: p(w, h * 0.28))
        path.addCurve(to: p(w * 0.46, -h), control1: p(w * 0.92, -h * 0.58), control2: p(w * 0.74, -h * 0.9))
        path.addQuadCurve(to: p(0, -h * 0.8), control: p(w * 0.2, -h * 1.06))
        path.addQuadCurve(to: p(-w * 0.46, -h), control: p(-w * 0.2, -h * 1.06))
        path.addCurve(to: p(-w, 0), control1: p(-w * 0.74, -h * 0.9), control2: p(-w * 0.92, -h * 0.58))
        path.addCurve(to: p(0, h), control1: p(-w, h * 0.28), control2: p(-w * 0.72, h * 0.62))
        path.closeSubpath()
    }

    /// Half-extent of a sprite quad for a particle of `size`, per shape.
    static func quadScale(for shape: ParticleShape) -> CGFloat {
        switch shape {
        case .shard: return 1.8
        // The bolt sprite is a zigzag 0.8 of its atlas tall; this makes the drawn
        // span exactly `boltSpan` times the particle size, as on the CPU path.
        case .bolt: return boltSpan / 1.6
        // The flame art fills 0.82 x 0.51 of its atlas; this makes the drawn flame
        // 2.4 x 1.5 times the particle size, as on the CPU path.
        case .flame: return 2.4 / (0.82 * 2)
        case .smoke: return 0.8
        case .spark: return 1.2
        case .petal: return 1.1
        default: return 1
        }
    }

    /// The overlapping lobes that read as one cloud: x, y and radius as fractions
    /// of the sprite, bottom-up.
    static let cloudLobes: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [
        (0.42, 0.52, 0.34),
        (0.66, 0.50, 0.28),
        (0.50, 0.63, 0.24),
        (0.50, 0.72, 0.15),
    ]

    /// A cloud tone: `shade` 0 is the slate base, 1 the pale crest.
    static func cloudTone(_ shade: CGFloat) -> CGColor {
        let base = (r: CGFloat(0.30), g: 0.37, b: 0.50)
        let crest = (r: CGFloat(0.98), g: 0.99, b: 1.0)
        return CGColor(
            srgbRed: base.r + (crest.r - base.r) * shade,
            green: base.g + (crest.g - base.g) * shade,
            blue: base.b + (crest.b - base.b) * shade,
            alpha: 1
        )
    }

    /// The soft falloff every cloud lobe is drawn with.
    static let cloudMask = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
        ] as CFArray,
        locations: [0.25, 1.0]
    )

    /// Crest-to-base shading, drawn over the lobe mask with `.sourceIn`. A cloud
    /// normally passes from a pale crest to a slate base; the slate is what shows
    /// against a light wallpaper, the crest against a dark one, where a flat
    /// near-white puff simply disappeared.
    static let cloudShade = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [cloudTone(1), cloudTone(0.55), cloudTone(0)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )

    private static func transform(center: CGPoint, rotation: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: center.x, y: center.y).rotated(by: rotation)
    }
}

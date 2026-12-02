import CoreGraphics

/// The crystal outlines, in one place, so the Core Graphics fallback and the Metal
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

    /// Half-extent of a sprite quad for a particle of `size`, per kind.
    static func quadScale(for kind: SnowKind) -> CGFloat {
        switch kind {
        case .speck, .flake: return 1
        case .shard: return 1.8
        }
    }
}

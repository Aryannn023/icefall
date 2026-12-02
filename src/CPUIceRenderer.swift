import AppKit
import QuartzCore

/// The Core Graphics path: one batched draw per kind and alpha bucket instead of
/// one per crystal. This is what runs when there is no Metal device (some VMs),
/// when the settings ask for it, and in the offscreen render check.
final class CPUIceRenderer {

    private final class Group {
        let path = CGMutablePath()
        var used = false
    }

    private static let alphaSteps = 5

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

    func draw(particles: [SnowParticle], bounds: CGRect, in ctx: CGContext) {
        ctx.clear(bounds)
        guard bounds.width > 0, !particles.isEmpty else { return }
        ctx.setShouldAntialias(true)

        let specks = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesSmall = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesLarge = (0..<Self.alphaSteps).map { _ in Group() }
        let shards = (0..<Self.alphaSteps).map { _ in Group() }
        var glows: [SnowParticle] = []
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
                let large = p.size > 5.0 * 0.85
                let group = large ? flakesLarge[index] : flakesSmall[index]
                group.used = true
                SnowGlyph.appendFlake(to: group.path, center: CGPoint(x: p.x, y: p.y), size: p.size, rotation: p.rotation)
                if large {
                    glows.append(p)
                }
                dots.used = true
                let node = max(0.5, p.size * 0.15)
                dots.path.addEllipse(in: CGRect(x: p.x - node, y: p.y - node, width: node * 2, height: node * 2))
            case .shard:
                let group = shards[index]
                group.used = true
                SnowGlyph.appendShard(to: group.path, center: CGPoint(x: p.x, y: p.y), size: p.size, rotation: p.rotation)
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

    private func bucket(for alpha: CGFloat) -> Int {
        min(Self.alphaSteps - 1, max(0, Int(alpha * CGFloat(Self.alphaSteps))))
    }

    private func quantisedAlpha(_ bucket: Int) -> CGFloat {
        (CGFloat(bucket) + 0.5) / CGFloat(Self.alphaSteps)
    }
}

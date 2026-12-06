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
    private let rain = CGColor(srgbRed: 0.70, green: 0.84, blue: 1.0, alpha: 1)
    private let stone = CGColor(srgbRed: 0.92, green: 0.97, blue: 1.0, alpha: 1)
    private let noteBody = CGColor(srgbRed: 0.25, green: 0.56, blue: 0.30, alpha: 1)
    private let noteEdge = CGColor(srgbRed: 0.64, green: 0.88, blue: 0.68, alpha: 1)
    private let noteInk = CGColor(srgbRed: 0.93, green: 1.0, blue: 0.95, alpha: 1)
    
    private let lightning = CGColor(srgbRed: 0.88, green: 0.95, blue: 1.0, alpha: 1)
    private let sparkGold = CGColor(srgbRed: 1.0, green: 0.78, blue: 0.25, alpha: 1)
    private let sparkCore = CGColor(srgbRed: 1.0, green: 0.97, blue: 0.82, alpha: 1)
    private let sparkHalo = CGColor(srgbRed: 1.0, green: 0.70, blue: 0.16, alpha: 0.20)
    private let petalWarm = CGColor(srgbRed: 0.96, green: 0.54, blue: 0.12, alpha: 1)
    private let petalEdge = CGColor(srgbRed: 0.80, green: 0.28, blue: 0.06, alpha: 0.85)
    private let petalVein = CGColor(srgbRed: 1.0, green: 0.85, blue: 0.34, alpha: 0.75)

    /// Soft falloff behind the biggest crystals: bright in the middle, gone at the rim.
    private static let glow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 0.16),
            CGColor(srgbRed: 0.88, green: 0.96, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )

    private static let ball = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            CGColor(srgbRed: 0.62, green: 0.74, blue: 0.90, alpha: 0.95),
        ] as CFArray,
        locations: [0.25, 1.0]
    )

    func draw(particles: [SnowParticle], bounds: CGRect, in ctx: CGContext) {
        ctx.clear(bounds)
        guard bounds.width > 0, !particles.isEmpty else { return }
        ctx.setShouldAntialias(true)

        drawCrystals(particles, in: ctx)
        for particle in particles where !particle.shape.isCrystal {
            drawWeather(particle, in: ctx)
        }
        ctx.setAlpha(1)
    }

    // MARK: - Snow

    private func drawCrystals(_ particles: [SnowParticle], in ctx: CGContext) {
        let specks = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesSmall = (0..<Self.alphaSteps).map { _ in Group() }
        let flakesLarge = (0..<Self.alphaSteps).map { _ in Group() }
        let shards = (0..<Self.alphaSteps).map { _ in Group() }
        var glows: [SnowParticle] = []
        let dots = Group()

        for p in particles {
            let index = bucket(for: p.alpha)
            switch p.shape {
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
            default:
                continue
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
    }

    // MARK: - Other weather

    /// Rain, stones, notes, snowballs, clouds and lightning. Far fewer of these are
    /// on screen than crystals, so they are drawn one at a time.
    private func drawWeather(_ p: SnowParticle, in ctx: CGContext) {
        switch p.shape {
        case .streak:
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: p.rotation)
            ctx.setAlpha(p.alpha)
            ctx.setStrokeColor(rain)
            ctx.setLineWidth(max(0.5, p.size * 0.09))
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 0, y: -p.size))
            ctx.addLine(to: CGPoint(x: 0, y: p.size))
            ctx.strokePath()
            ctx.restoreGState()

        case .stone:
            let rect = CGRect(
                x: p.x - p.size,
                y: p.y - p.size,
                width: p.size * 2,
                height: p.size * 2
            )
            ctx.setAlpha(p.alpha)
            ctx.setFillColor(stone)
            ctx.fillEllipse(in: rect)
            ctx.setAlpha(p.alpha * 0.75)
            ctx.setStrokeColor(ice)
            ctx.setLineWidth(0.5)
            ctx.strokeEllipse(in: rect)

        case .bolt:
            // Draw a stylized jagged bolt using SnowGlyph path, scaled/rotated per strike.
            guard let boltPath = SnowGlyph.boltGeometry else { return }
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: p.rotation)
            ctx.setAlpha(p.alpha)
            // Scale the bolt path to the particle's size factor
            let scaleFactor = max(0.5, p.size / SnowGlyph.boltSpan)
            ctx.scaleBy(x: scaleFactor, y: scaleFactor)
            ctx.addPath(boltPath)
            ctx.setStrokeColor(lightning)
            ctx.setLineWidth(max(0.5, p.size * 0.15))
            ctx.setLineCap(.round)
            ctx.strokePath()
            ctx.restoreGState()

        case .note:
            let center = CGPoint(x: p.x, y: p.y)
            let body = CGMutablePath()
            SnowGlyph.appendNote(to: body, center: center, halfWidth: p.size * 0.95, rotation: p.rotation)
            ctx.setAlpha(p.alpha)
            ctx.setFillColor(noteBody)
            ctx.addPath(body)
            ctx.fillPath()
            ctx.setStrokeColor(noteEdge)
            ctx.setLineWidth(max(0.6, p.size * 0.08))
            ctx.addPath(body)
            ctx.strokePath()

            let mark = CGMutablePath()
            SnowGlyph.appendRupee(to: mark, center: center, height: p.size * 0.62, rotation: p.rotation)
            ctx.setStrokeColor(noteInk)
            ctx.setLineWidth(max(0.5, p.size * 0.09))
            ctx.addPath(mark)
            ctx.strokePath()

        case .ball:
            guard let ball = Self.ball else { return }
            ctx.saveGState()
            ctx.setAlpha(p.alpha)
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: CGColor(gray: 0, alpha: 0.35))
            ctx.drawRadialGradient(
                ball,
                startCenter: CGPoint(x: p.x - p.size * 0.3, y: p.y - p.size * 0.3),
                startRadius: 0,
                endCenter: CGPoint(x: p.x, y: p.y),
                endRadius: p.size,
                options: []
            )
            ctx.restoreGState()

        case .puff:
            // The same soft lobes and crest-to-base shading the Metal sprite uses.
            guard let mask = SnowGlyph.cloudMask, let shade = SnowGlyph.cloudShade else { return }
            ctx.saveGState()
            ctx.setAlpha(p.alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            for lobe in SnowGlyph.cloudLobes {
                let center = CGPoint(
                    x: p.x + (lobe.x - 0.5) * p.size,
                    y: p.y + (0.56 - lobe.y) * p.size
                )
                ctx.drawRadialGradient(
                    mask,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: lobe.radius * p.size,
                    options: []
                )
            }
            ctx.setBlendMode(.sourceIn)
            ctx.drawLinearGradient(
                shade,
                start: CGPoint(x: p.x, y: p.y - p.size * 0.16),
                end: CGPoint(x: p.x, y: p.y + p.size * 0.20),
                // Without these the gradient paints only between its endpoints,
                // and `sourceIn` would erase the lobes outside that band.
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
            ctx.setBlendMode(.normal)
            ctx.endTransparencyLayer()
            ctx.restoreGState()

        case .bolt:
            let mainPath = CGMutablePath()
            let branchPath = CGMutablePath()
            SnowGlyph.appendBoltMain(to: mainPath, center: CGPoint(x: p.x, y: p.y), span: p.size * SnowGlyph.boltSpan)
            SnowGlyph.appendBoltBranches(to: branchPath, center: CGPoint(x: p.x, y: p.y), span: p.size * SnowGlyph.boltSpan)
            ctx.saveGState()
            ctx.setAlpha(p.alpha)
            // Two passes: a wide, dim halo of the storm's blue, then the white core.
            // The main channel is stroked at the full width; the branches are
            // stroked thinner so the bolt keeps its hierarchy.
            ctx.setShadow(offset: .zero, blur: max(12, p.size * 0.32), color: lightning)
            ctx.setStrokeColor(lightning)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setLineWidth(max(1.1, p.size * 0.0138))
            ctx.addPath(mainPath)
            ctx.strokePath()
            ctx.setLineWidth(max(0.9, p.size * 0.0107))
            ctx.addPath(branchPath)
            ctx.strokePath()
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.setLineWidth(max(0.7, p.size * 0.0055))
            ctx.addPath(mainPath)
            ctx.strokePath()
            ctx.setLineWidth(max(0.5, p.size * 0.0047))
            ctx.addPath(branchPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .flame:
            guard let tone = SnowGlyph.flameTone, let glow = SnowGlyph.flameGlow else { return }
            ctx.saveGState()
            ctx.setAlpha(p.alpha)
            // The halo first: a fire lights the spot it burns on.
            ctx.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: p.x, y: p.y),
                startRadius: 0,
                endCenter: CGPoint(x: p.x, y: p.y),
                endRadius: p.size * 2.3,
                options: []
            )
            let body = CGMutablePath()
            SnowGlyph.appendFlame(
                to: body,
                center: CGPoint(x: p.x, y: p.y),
                width: p.size * 1.5,
                height: p.size * 2.4
            )
            ctx.addPath(body)
            ctx.clip()
            ctx.drawRadialGradient(
                tone,
                startCenter: CGPoint(x: p.x, y: p.y + p.size * 0.7),
                startRadius: 0,
                endCenter: CGPoint(x: p.x, y: p.y + p.size * 0.25),
                endRadius: p.size * 2.1,
                options: [.drawsAfterEndLocation]
            )
            ctx.restoreGState()

        case .spark:
            let shimmer = 0.82 + 0.18 * (0.5 + 0.5 * sin(p.phase * 2.4))
            ctx.setAlpha(p.alpha * shimmer)
            ctx.setFillColor(sparkHalo)
            ctx.fillEllipse(in: CGRect(
                x: p.x - p.size * 2.2,
                y: p.y - p.size * 2.2,
                width: p.size * 4.4,
                height: p.size * 4.4
            ))
            let star = CGMutablePath()
            SnowGlyph.appendSpark(to: star, center: CGPoint(x: p.x, y: p.y), size: p.size, rotation: p.rotation)
            ctx.setFillColor(sparkGold)
            ctx.addPath(star)
            ctx.fillPath()
            let core = CGMutablePath()
            SnowGlyph.appendSpark(to: core, center: CGPoint(x: p.x, y: p.y), size: p.size * 0.42, rotation: p.rotation)
            ctx.setFillColor(sparkCore)
            ctx.addPath(core)
            ctx.fillPath()

        case .petal:
            let shimmer = 0.82 + 0.18 * (0.5 + 0.5 * sin(p.phase * 2.4))
            ctx.setAlpha(p.alpha * shimmer)
            let body = CGMutablePath()
            SnowGlyph.appendPetal(to: body, center: CGPoint(x: p.x, y: p.y), size: p.size, rotation: p.rotation)
            ctx.setFillColor(petalWarm)
            ctx.addPath(body)
            ctx.fillPath()
            ctx.setStrokeColor(petalEdge)
            ctx.setLineWidth(max(0.5, p.size * 0.08))
            ctx.addPath(body)
            ctx.strokePath()
            ctx.setStrokeColor(petalVein)
            ctx.setLineWidth(max(0.4, p.size * 0.06))
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: p.x, y: p.y + p.size * 0.85))
            ctx.addLine(to: CGPoint(x: p.x, y: p.y - p.size * 0.65))
            ctx.strokePath()

        case .smoke:
            guard let tone = SnowGlyph.smokeTone else { return }
            let span = p.size * 1.6
            ctx.saveGState()
            ctx.setAlpha(p.alpha)
            for lobe in SnowGlyph.smokeLobes {
                let center = CGPoint(
                    x: p.x + (lobe.x - 0.5) * span,
                    y: p.y + (0.5 - lobe.y) * span
                )
                ctx.drawRadialGradient(
                    tone,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: lobe.radius * span,
                    options: []
                )
            }
            ctx.restoreGState()

        default:
            return
        }
    }

    private func bucket(for alpha: CGFloat) -> Int {
        min(Self.alphaSteps - 1, max(0, Int(alpha * CGFloat(Self.alphaSteps))))
    }

    private func quantisedAlpha(_ bucket: Int) -> CGFloat {
        (CGFloat(bucket) + 0.5) / CGFloat(Self.alphaSteps)
    }
}

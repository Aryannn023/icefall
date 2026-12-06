import AppKit
import Metal
import QuartzCore

/// Draws the falling crystals as instanced, textured quads.
///
/// Why Metal rather than `CAEmitterLayer`: a CAEmitterLayer owns its particles, so
/// the simulation could no longer decide per flake when it lands on a window, how
/// far it has fallen, or which depth layer it belongs to. Instanced sprites keep
/// the existing particle model while collapsing a few hundred crystals into six
/// draw calls. The Core Graphics path in `CPUIceRenderer` stays as the fallback.
///
/// The shaders are compiled at runtime with `makeLibrary(source:)` on purpose: the
/// repository has no Xcode project, and a `.metallib` would need the `metal`
/// command-line tool, which a plain Command Line Tools install does not ship.
final class MetalIceRenderer {

    private struct Uniforms {
        var viewport: SIMD2<Float> = .zero
        var padding: SIMD2<Float> = .zero
    }

    /// 32 bytes, matching the MSL struct exactly (float2 + 6 x float).
    private struct Instance {
        var center: SIMD2<Float> = .zero
        var size: Float = 0
        var alpha: Float = 0
        var rotation: Float = 0
        var pad0: Float = 0
        var pad1: Float = 0
        var pad2: Float = 0
    }

    private struct Sprite {
        let sharp: MTLTexture
        let soft: MTLTexture
    }

    let device: MTLDevice
    let pixelFormat: MTLPixelFormat = .bgra8Unorm

    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var sprites: [Sprite] = []
    private let instanceBuffer: MTLBuffer
    private let bucketCapacity = 512
    private var buckets: [[Instance]] = Array(
        repeating: [],
        count: ParticleShape.allCases.count * 2
    )
    private var lastDrawableSize = CGSize.zero

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 viewport;
        float2 padding;
    };

    struct Instance {
        float2 center;
        float size;
        float alpha;
        float rotation;
        float pad0;
        float pad1;
        float pad2;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
        float alpha;
    };

    vertex VertexOut iceVertex(uint vertexID [[vertex_id]],
                               uint instanceID [[instance_id]],
                               constant Uniforms &uniforms [[buffer(0)]],
                               constant Instance *instances [[buffer(1)]]) {
        const float2 corners[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };
        const float2 uvs[4] = { float2(0.0, 1.0), float2(1.0, 1.0), float2(0.0, 0.0), float2(1.0, 0.0) };
        Instance inst = instances[instanceID];
        float2 corner = corners[vertexID];
        float s = sin(inst.rotation);
        float c = cos(inst.rotation);
        float2 rotated = float2(corner.x * c - corner.y * s, corner.x * s + corner.y * c);
        float2 point = inst.center + rotated * inst.size;
        float2 clip = float2(point.x / uniforms.viewport.x * 2.0 - 1.0,
                             1.0 - point.y / uniforms.viewport.y * 2.0);
        VertexOut out;
        out.position = float4(clip, 0.0, 1.0);
        out.uv = uvs[vertexID];
        out.alpha = inst.alpha;
        return out;
    }

    fragment float4 iceFragment(VertexOut in [[stage_in]],
                                texture2d<float> sprite [[texture(0)]]) {
        constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
        float4 sample = sprite.sample(linearSampler, in.uv);
        float alpha = sample.a * in.alpha;
        return float4(sample.rgb * in.alpha, alpha);
    }
    """

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue()
        else { return nil }

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            NSLog("Icefall: Metal shaders did not compile, using Core Graphics instead: %@", "\(error)")
            return nil
        }

        guard let vertexFunction = library.makeFunction(name: "iceVertex"),
              let fragmentFunction = library.makeFunction(name: "iceFragment")
        else { return nil }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        // The fragment shader emits premultiplied colour, so RGB is added as-is.
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }

        let stride = MemoryLayout<Instance>.stride
        guard let buffer = device.makeBuffer(
            length: stride * bucketCapacity * ParticleShape.allCases.count * 2,
            options: .storageModeShared
        ) else { return nil }

        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.instanceBuffer = buffer

        // One sprite per shape, in `ParticleShape.allCases` order. The weather
        // sprites get larger atlases because their art has fine detail (the note's
        // rupee, the bolt's zigzag) that a 32 px square would smear away.
        let atlases: [(Int, (CGContext, Int) -> Void)] = [
            (32, Self.drawSpeck),
            (96, Self.drawFlake),
            (48, Self.drawShard),
            (64, Self.drawStreak),
            (48, Self.drawStone),
            (128, Self.drawNote),
            (64, Self.drawBall),
            (192, Self.drawPuff),
            (256, Self.drawBolt),
            (128, Self.drawFlame),
            (96, Self.drawSmoke),
            (64, Self.drawSpark),
            (96, Self.drawPetal),
        ]
        var built: [Sprite] = []
        for (size, draw) in atlases {
            guard let sprite = Self.makeSprite(device: device, size: size, draw: draw) else { return nil }
            built.append(sprite)
        }
        sprites = built
    }

    // MARK: - Layers

    func attach(layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = pixelFormat
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.presentsWithTransaction = false
        layer.backgroundColor = NSColor.clear.cgColor
    }

    func render(particles: [SnowParticle], pointSize: CGSize, scale: CGFloat, layer: CAMetalLayer) {
        guard pointSize.width >= 1, pointSize.height >= 1 else { return }

        let drawableSize = CGSize(
            width: (pointSize.width * scale).rounded(),
            height: (pointSize.height * scale).rounded()
        )
        if drawableSize != lastDrawableSize {
            layer.drawableSize = drawableSize
            lastDrawableSize = drawableSize
        }

        guard let drawable = layer.nextDrawable(),
              let command = queue.makeCommandBuffer()
        else { return }

        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = drawable.texture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encode(encoder: encoder, particles: particles, pointSize: pointSize)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    /// Renders one frame into an offscreen texture and hands back the pixels, so the
    /// render check can prove the GPU path actually paints something.
    func renderOffscreen(particles: [SnowParticle], size: CGSize) -> [UInt8]? {
        let width = Int(size.width)
        let height = Int(size.height)
        guard width > 0, height > 0 else { return nil }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed

        guard let target = device.makeTexture(descriptor: descriptor),
              let command = queue.makeCommandBuffer()
        else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(encoder: encoder, particles: particles, pointSize: size)
        encoder.endEncoding()

        if let blit = command.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        command.commit()
        command.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            target.getBytes(
                base,
                bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }
        return bytes
    }

    // MARK: - Encoding

    private func encode(encoder: MTLRenderCommandEncoder, particles: [SnowParticle], pointSize: CGSize) {
        for index in buckets.indices {
            buckets[index].removeAll(keepingCapacity: true)
        }

        for particle in particles {
            let bucket = particle.shape.rawValue * 2 + (particle.isBackLayer ? 0 : 1)
            guard buckets[bucket].count < bucketCapacity else { continue }
            var alpha = particle.alpha
            if particle.shape == .spark || particle.shape == .petal {
                // A shimmer tied to the particle's own phase: no clock, no allocation.
                alpha *= 0.82 + 0.18 * (0.5 + 0.5 * sin(particle.phase * 2.4))
            }
            buckets[bucket].append(Instance(
                center: SIMD2<Float>(Float(particle.x), Float(particle.y)),
                size: Float(particle.size * SnowGlyph.quadScale(for: particle.shape)),
                alpha: Float(alpha),
                rotation: Float(particle.rotation)
            ))
        }

        var uniforms = Uniforms(
            viewport: SIMD2<Float>(Float(pointSize.width), Float(pointSize.height)),
            padding: .zero
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)

        let stride = MemoryLayout<Instance>.stride
        for bucket in buckets.indices where !buckets[bucket].isEmpty {
            let instances = buckets[bucket]
            let offset = bucket * bucketCapacity * stride
            let destination = instanceBuffer.contents().advanced(by: offset)
            instances.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                destination.copyMemory(from: base, byteCount: raw.count)
            }
            encoder.setVertexBuffer(instanceBuffer, offset: offset, index: 1)
            guard let shape = ParticleShape(rawValue: bucket / 2) else { continue }
            let sprite = sprites[shape.rawValue]
            encoder.setFragmentTexture(bucket % 2 == 0 ? sprite.soft : sprite.sharp, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: instances.count
            )
        }
    }

    // MARK: - Sprites

    /// Sprite atlases, generated once from the same paths the CPU renderer uses.
    private static func makeSprite(
        device: MTLDevice,
        size: Int,
        draw: (CGContext, Int) -> Void
    ) -> Sprite? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: size * size * 4)

        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: size,
                    height: size,
                    bitsPerComponent: 8,
                    bytesPerRow: size * 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
            ctx.setShouldAntialias(true)
            draw(ctx, size)
            return true
        }
        guard drawn,
              let sharp = texture(device: device, pixels: pixels, size: size),
              let soft = texture(device: device, pixels: boxBlur(pixels, size: size, radius: 2), size: size)
        else { return nil }

        return Sprite(sharp: sharp, soft: soft)
    }

    private static func texture(device: MTLDevice, pixels: [UInt8], size: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: size,
            height: size,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        pixels.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, size, size),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: size * 4
            )
        }
        return texture
    }

    /// Two box-blur passes over premultiplied white RGBA. Cheap, deterministic and
    /// enough to read as out-of-focus snow.
    private static func boxBlur(_ pixels: [UInt8], size: Int, radius: Int) -> [UInt8] {
        guard radius > 0, size > radius * 2 else { return pixels }
        var source = pixels
        var destination = pixels

        for _ in 0..<2 {
            // horizontal
            for y in 0..<size {
                for x in 0..<size {
                    var sum = [Int](repeating: 0, count: 4)
                    var count = 0
                    for dx in -radius...radius {
                        let sx = x + dx
                        guard sx >= 0, sx < size else { continue }
                        let index = (y * size + sx) * 4
                        for channel in 0..<4 { sum[channel] += Int(source[index + channel]) }
                        count += 1
                    }
                    let out = (y * size + x) * 4
                    for channel in 0..<4 {
                        destination[out + channel] = UInt8(sum[channel] / max(1, count))
                    }
                }
            }
            source = destination
            // vertical
            for y in 0..<size {
                for x in 0..<size {
                    var sum = [Int](repeating: 0, count: 4)
                    var count = 0
                    for dy in -radius...radius {
                        let sy = y + dy
                        guard sy >= 0, sy < size else { continue }
                        let index = (sy * size + x) * 4
                        for channel in 0..<4 { sum[channel] += Int(source[index + channel]) }
                        count += 1
                    }
                    let out = (y * size + x) * 4
                    for channel in 0..<4 {
                        destination[out + channel] = UInt8(sum[channel] / max(1, count))
                    }
                }
            }
            source = destination
        }
        return destination
    }

    private static func drawSpeck(_ ctx: CGContext, size: Int) {
        let half = CGFloat(size) / 2
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
            ] as CFArray,
            locations: [0.25, 1]
        ) else { return }
        ctx.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: half, y: half),
            startRadius: 0,
            endCenter: CGPoint(x: half, y: half),
            endRadius: half,
            options: []
        )
    }

    private static func drawFlake(_ ctx: CGContext, size: Int) {
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let radius = CGFloat(size) * 0.46
        let path = CGMutablePath()
        SnowGlyph.appendFlake(to: path, center: center, size: radius, rotation: 0)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(max(1, CGFloat(size) * 0.018))
        ctx.setLineCap(.round)
        ctx.addPath(path)
        ctx.strokePath()

        let node = max(1, CGFloat(size) * 0.045)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center.x - node, y: center.y - node, width: node * 2, height: node * 2))
    }

    private static func drawShard(_ ctx: CGContext, size: Int) {
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let path = CGMutablePath()
        SnowGlyph.appendShard(to: path, center: center, size: CGFloat(size) * 0.25, rotation: 0)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        ctx.setFillColor(white.copy(alpha: 0.45) ?? white)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(white)
        ctx.setLineWidth(max(1, CGFloat(size) * 0.02))
        ctx.addPath(path)
        ctx.strokePath()
    }

    // MARK: - Weather sprites

    /// A flame: the same warm core and orange rim as the CPU path, with a halo so
    /// a fire lights its spot instead of floating on it.
    private static func drawFlame(_ ctx: CGContext, size: Int) {
        let span = CGFloat(size)
        guard let tone = SnowGlyph.flameTone, let glow = SnowGlyph.flameGlow else { return }
        let center = CGPoint(x: span / 2, y: span / 2)
        ctx.drawRadialGradient(
            glow,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: span * 0.45,
            options: []
        )
        // Atlases are drawn bottom-up; flip so the shared flipped-space helper puts
        // the tip at the top of the sprite, as on screen.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: span)
        ctx.scaleBy(x: 1, y: -1)
        let body = CGMutablePath()
        SnowGlyph.appendFlame(
            to: body,
            center: center,
            width: span * 0.51,
            height: span * 0.82
        )
        ctx.addPath(body)
        ctx.clip()
        ctx.drawRadialGradient(
            tone,
            startCenter: CGPoint(x: center.x, y: center.y + span * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: center.x, y: center.y + span * 0.08),
            endRadius: span * 0.52,
            options: [.drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    private static func drawSpark(_ ctx: CGContext, size: Int) {
        let span = CGFloat(size)
        let center = CGPoint(x: span / 2, y: span / 2)
        let gold = CGColor(srgbRed: 1.0, green: 0.78, blue: 0.25, alpha: 1)
        if let glow = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [
                CGColor(srgbRed: 1.0, green: 0.72, blue: 0.18, alpha: 0.55),
                CGColor(srgbRed: 1.0, green: 0.62, blue: 0.10, alpha: 0),
            ] as CFArray,
            locations: [0.2, 1.0]
        ) {
            ctx.drawRadialGradient(
                glow,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: span * 0.5,
                options: []
            )
        }
        let star = CGMutablePath()
        SnowGlyph.appendSpark(to: star, center: center, size: span * 0.40, rotation: 0)
        ctx.setFillColor(gold)
        ctx.addPath(star)
        ctx.fillPath()
        let core = CGMutablePath()
        SnowGlyph.appendSpark(to: core, center: center, size: span * 0.21, rotation: 0)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.82, alpha: 1))
        ctx.addPath(core)
        ctx.fillPath()
    }

    private static func drawPetal(_ ctx: CGContext, size: Int) {
        let span = CGFloat(size)
        let center = CGPoint(x: span / 2, y: span / 2)
        let body = CGMutablePath()
        SnowGlyph.appendPetal(to: body, center: center, size: span * 0.42, rotation: 0)
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.54, blue: 0.12, alpha: 1))
        ctx.addPath(body)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.80, green: 0.28, blue: 0.06, alpha: 0.85))
        ctx.setLineWidth(max(1, span * 0.012))
        ctx.addPath(body)
        ctx.strokePath()

        // A warm centre vein, the same on both renderers.
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.85, blue: 0.34, alpha: 0.75))
        ctx.setLineWidth(max(1, span * 0.014))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: center.x, y: center.y + span * 0.38))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y - span * 0.30))
        ctx.strokePath()
    }

    private static func drawSmoke(_ ctx: CGContext, size: Int) {
        let span = CGFloat(size)
        guard let tone = SnowGlyph.smokeTone else { return }
        for lobe in SnowGlyph.smokeLobes {
            let center = CGPoint(x: lobe.x * span, y: lobe.y * span)
            ctx.drawRadialGradient(
                tone,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: lobe.radius * span,
                options: []
            )
        }
    }

    private static func white(_ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
    }

    private static func drawStreak(_ ctx: CGContext, size: Int) {
        let center = CGFloat(size) / 2
        let half = CGFloat(size) * 0.42
        ctx.setStrokeColor(white(1))
        ctx.setLineWidth(max(1, CGFloat(size) * 0.06))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: center, y: center - half))
        ctx.addLine(to: CGPoint(x: center, y: center + half))
        ctx.strokePath()
    }

    private static func drawStone(_ ctx: CGContext, size: Int) {
        let center = CGFloat(size) / 2
        let radius = CGFloat(size) * 0.30
        let rect = CGRect(x: center - radius, y: center - radius, width: radius * 2, height: radius * 2)
        ctx.setFillColor(white(0.92))
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(white(1))
        ctx.setLineWidth(max(1, CGFloat(size) * 0.035))
        ctx.strokeEllipse(in: rect)
    }

    private static func drawNote(_ ctx: CGContext, size: Int) {
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let body = CGMutablePath()
        SnowGlyph.appendNote(to: body, center: center, halfWidth: CGFloat(size) * 0.45, rotation: 0)
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.56, blue: 0.30, alpha: 1))
        ctx.addPath(body)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.64, green: 0.88, blue: 0.68, alpha: 1))
        ctx.setLineWidth(max(1, CGFloat(size) * 0.02))
        ctx.addPath(body)
        ctx.strokePath()

        let mark = CGMutablePath()
        SnowGlyph.appendRupee(to: mark, center: center, height: CGFloat(size) * 0.30, rotation: 0)
        ctx.setStrokeColor(CGColor(srgbRed: 0.93, green: 1.0, blue: 0.95, alpha: 1))
        ctx.setLineWidth(max(1, CGFloat(size) * 0.022))
        ctx.addPath(mark)
        ctx.strokePath()
    }

    private static func drawBall(_ ctx: CGContext, size: Int) {
        let center = CGFloat(size) / 2
        let radius = CGFloat(size) * 0.36
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                CGColor(srgbRed: 0.62, green: 0.74, blue: 0.90, alpha: 0.95),
            ] as CFArray,
            locations: [0.25, 1]
        ) else { return }
        ctx.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: center - radius * 0.3, y: center - radius * 0.3),
            startRadius: 0,
            endCenter: CGPoint(x: center, y: center),
            endRadius: radius,
            options: []
        )
    }

    /// The same shaded lobes as `CPUIceRenderer`, so the cloud reads on a light
    /// wallpaper and a dark one alike.
    private static func drawPuff(_ ctx: CGContext, size: Int) {
        let span = CGFloat(size)
        guard let mask = SnowGlyph.cloudMask, let shade = SnowGlyph.cloudShade else { return }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for lobe in SnowGlyph.cloudLobes {
            let center = CGPoint(x: lobe.x * span, y: lobe.y * span)
            ctx.drawRadialGradient(
                mask,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: lobe.radius * span,
                options: []
            )
        }
        // The atlas is drawn bottom-up: crest at the top of the sprite, slate base
        // at the bottom.
        ctx.setBlendMode(.sourceIn)
        ctx.drawLinearGradient(
            shade,
            start: CGPoint(x: 0, y: span * 0.72),
            end: CGPoint(x: 0, y: span * 0.36),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.setBlendMode(.normal)
        ctx.endTransparencyLayer()
    }

    private static func drawBolt(_ ctx: CGContext, size: Int) {
        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        let span = CGFloat(size) * 0.8
        let mainPath = CGMutablePath()
        let branchPath = CGMutablePath()
        SnowGlyph.appendBoltMain(to: mainPath, center: center, span: span)
        SnowGlyph.appendBoltBranches(to: branchPath, center: center, span: span)
        ctx.saveGState()
        let halo = CGColor(srgbRed: 0.88, green: 0.95, blue: 1.0, alpha: 1)
        ctx.setShadow(offset: .zero, blur: CGFloat(size) * 0.14, color: halo)
        ctx.setStrokeColor(halo)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setLineWidth(max(1.2, CGFloat(size) * 0.0075))
        ctx.addPath(mainPath)
        ctx.strokePath()
        ctx.setLineWidth(max(0.8, CGFloat(size) * 0.006))
        ctx.addPath(branchPath)
        ctx.strokePath()
        ctx.setStrokeColor(white(1))
        ctx.setLineWidth(max(0.6, CGFloat(size) * 0.00325))
        ctx.addPath(mainPath)
        ctx.strokePath()
        ctx.setLineWidth(max(0.5, CGFloat(size) * 0.003))
        ctx.addPath(branchPath)
        ctx.strokePath()
        ctx.restoreGState()
    }
}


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
    private var buckets: [[Instance]] = Array(repeating: [], count: 6)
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
            length: stride * bucketCapacity * 6,
            options: .storageModeShared
        ) else { return nil }

        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.instanceBuffer = buffer

        guard let speck = Self.makeSprite(device: device, size: 32, draw: Self.drawSpeck),
              let flake = Self.makeSprite(device: device, size: 96, draw: Self.drawFlake),
              let shard = Self.makeSprite(device: device, size: 48, draw: Self.drawShard)
        else { return nil }

        sprites = [speck, flake, shard]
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
            let kindIndex = Self.index(of: particle.kind)
            let bucket = kindIndex * 2 + (particle.isBackLayer ? 0 : 1)
            guard buckets[bucket].count < bucketCapacity else { continue }
            buckets[bucket].append(Instance(
                center: SIMD2<Float>(Float(particle.x), Float(particle.y)),
                size: Float(particle.size * SnowGlyph.quadScale(for: particle.kind)),
                alpha: Float(particle.alpha),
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
            let sprite = sprites[Self.index(of: Self.kind(for: bucket))]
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

    // MARK: - Helpers

    private static func index(of kind: SnowKind) -> Int {
        switch kind {
        case .speck: return 0
        case .flake: return 1
        case .shard: return 2
        }
    }

    private static func kind(for bucket: Int) -> SnowKind {
        switch bucket / 2 {
        case 0: return .speck
        case 1: return .flake
        default: return .shard
        }
    }
}

import CoreGraphics
import Foundation
import Metal
import simd

/// Draws one moment of a `GlassScene`. It keeps nothing between the frames, so a frame that a busy Mac has no time for is just not there.
final class GlassRenderer: @unchecked Sendable {
    /// What of the scene is drawn around the app, in points.
    static let room = CGSize(width: 1180, height: 640)
    /// How far the eye is from the screen.
    static let eye = 900.0
    private static let samples = 4, format = MTLPixelFormat.rgba16Float, levels = 6

    let device: MTLDevice, queue: MTLCommandQueue
    private let shard, dust, add, bright, down, up, last: MTLRenderPipelineState
    private let nearest: MTLDepthStencilState, looking: MTLDepthStencilState, sampler: MTLSamplerState

    /// `output` is the format of the picture that goes to the screen.
    init(device: MTLDevice, output: MTLPixelFormat) throws {
        guard let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        (self.device, self.queue) = (device, queue)
        let library = try device.makeLibrary(source: GlassShader.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat, samples: Int = 1, isDeep: Bool = false, blend: (source: MTLBlendFactor, rest: MTLBlendFactor)? = nil) throws -> MTLRenderPipelineState {
            let about = MTLRenderPipelineDescriptor()
            about.vertexFunction = library.makeFunction(name: vertex)
            about.fragmentFunction = library.makeFunction(name: fragment)
            about.rasterSampleCount = samples
            if isDeep { about.depthAttachmentPixelFormat = .depth32Float }
            let colour = about.colorAttachments[0]!
            colour.pixelFormat = format
            if let blend {
                colour.isBlendingEnabled = true
                (colour.sourceRGBBlendFactor, colour.sourceAlphaBlendFactor, colour.destinationRGBBlendFactor, colour.destinationAlphaBlendFactor) = (blend.source, blend.source, blend.rest, blend.rest)
            }
            return try device.makeRenderPipelineState(descriptor: about)
        }
        shard = try pipeline("shardVertex", "shardFragment", Self.format, samples: Self.samples, isDeep: true, blend: (.one, .oneMinusSourceAlpha))
        dust = try pipeline("dustVertex", "dustFragment", Self.format, samples: Self.samples, isDeep: true, blend: (.one, .oneMinusSourceAlpha))
        add = try pipeline("wholeVertex", "addFragment", Self.format, blend: (.one, .one))
        bright = try pipeline("wholeVertex", "brightFragment", Self.format)
        down = try pipeline("wholeVertex", "downFragment", Self.format)
        up = try pipeline("wholeVertex", "upFragment", Self.format, blend: (.one, .one))
        last = try pipeline("wholeVertex", "lastFragment", output)
        func depth(writes: Bool) -> MTLDepthStencilState {
            let about = MTLDepthStencilDescriptor()
            (about.depthCompareFunction, about.isDepthWriteEnabled) = (.greaterEqual, writes)
            return device.makeDepthStencilState(descriptor: about)!
        }
        (nearest, looking) = (depth(writes: true), depth(writes: false))
        let about = MTLSamplerDescriptor()
        (about.minFilter, about.magFilter, about.mipFilter, about.maxAnisotropy) = (.linear, .linear, .linear, 8)
        (about.sAddressMode, about.tAddressMode) = (.clampToZero, .clampToZero)
        sampler = device.makeSamplerState(descriptor: about)!
    }

    /// The icon of an app, ready to be painted under glass.
    struct Paint {
        fileprivate let texture: MTLTexture, colour: SIMD3<Float>

        init?(_ renderer: GlassRenderer, _ picture: CGImage) {
            guard let (texture, colour) = Self.load(picture, renderer.device, renderer.queue) else { return nil }
            (self.texture, self.colour) = (texture, colour)
        }

        private static func load(_ picture: CGImage, _ device: MTLDevice, _ queue: MTLCommandQueue) -> (MTLTexture, SIMD3<Float>)? {
            let size = 512, about = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: size, height: size, mipmapped: true)
            about.mipmapLevelCount = 6
            var bytes = [UInt8](repeating: 0, count: size * size * 4)
            bytes.withUnsafeMutableBytes {
                let context = CGContext(data: $0.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.interpolationQuality = .high
                context?.draw(picture, in: CGRect(x: 0, y: 0, width: size, height: size))
            }
            guard let texture = device.makeTexture(descriptor: about), let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeBlitCommandEncoder() else { return nil }
            texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: bytes, bytesPerRow: size * 4)
            encoder.generateMipmaps(for: texture)
            encoder.endEncoding()
            buffer.commit()
            return (texture, main(bytes, size))
        }

        /// The colour that an icon is remembered by: the bright ones count more than white and grey.
        private static func main(_ bytes: [UInt8], _ size: Int) -> SIMD3<Float> {
            var sum = SIMD3<Float>.zero, whole: Float = 0
            for y in stride(from: 0, to: size, by: 8) { for x in stride(from: 0, to: size, by: 8) {
                let at = (y * size + x) * 4, c = SIMD3(Float(bytes[at]), Float(bytes[at + 1]), Float(bytes[at + 2])) / 255
                guard bytes[at + 3] > 200 else { continue }
                let weight = 0.02 + (c.max() - c.min()) * (c.max() - c.min())
                (sum, whole) = (sum + c * c * weight, whole + weight)
            } }
            return whole > 0 ? sum / whole : SIMD3(repeating: 0.8)
        }
    }

    /// Everything for one app that has been let go.
    final class Stage {
        let scene: GlassScene, scale: Double
        fileprivate let whole: MTLBuffer, broken: MTLBuffer, paint: MTLTexture, colour: SIMD3<Float>, seed = Float.random(in: 1...60)
        fileprivate let deep: MTLTexture, many: MTLTexture, one: MTLTexture, sum: MTLTexture, glow: [MTLTexture]

        /// `scale` is pixels in a point.
        init?(_ renderer: GlassRenderer, _ scene: GlassScene, _ paint: Paint, scale: Double) {
            let device = renderer.device
            (self.scene, self.scale) = (scene, scale)
            func load(_ corners: [GlassScene.Corner]) -> MTLBuffer? { device.makeBuffer(bytes: corners, length: corners.count * MemoryLayout<GlassScene.Corner>.stride) }
            guard let whole = load(scene.whole.corners), let broken = load(scene.broken.corners) else { return nil }
            (self.whole, self.broken, self.paint, self.colour) = (whole, broken, paint.texture, paint.colour)
            let width = Int(GlassRenderer.room.width * scale), height = Int(GlassRenderer.room.height * scale)
            func texture(_ format: MTLPixelFormat, _ divide: Int = 1, samples: Int = 1) -> MTLTexture? {
                let about = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, width / divide), height: max(1, height / divide), mipmapped: false)
                about.usage = samples > 1 || format == .depth32Float ? .renderTarget : [.renderTarget, .shaderRead]
                about.storageMode = samples > 1 && device.supportsFamily(.apple1) ? .memoryless : .private
                if samples > 1 { (about.textureType, about.sampleCount) = (.type2DMultisample, samples) }
                return device.makeTexture(descriptor: about)
            }
            guard let deep = texture(.depth32Float, samples: GlassRenderer.samples), let many = texture(GlassRenderer.format, samples: GlassRenderer.samples),
                  let one = texture(GlassRenderer.format), let sum = texture(GlassRenderer.format) else { return nil }
            (self.deep, self.many, self.one, self.sum) = (deep, many, one, sum)
            glow = (1...GlassRenderer.levels).compactMap { texture(GlassRenderer.format, 1 << $0) }
            guard glow.count == GlassRenderer.levels else { return nil }
        }
    }

    private struct Frame {
        var eye, room, time, slab, colour, hit, more: SIMD4<Float>
    }

    private struct Last {
        var room, light, more, wave: SIMD4<Float>
    }

    /// The corner of what is drawn, in the space of the screen.
    func corner(of stage: Stage, at time: Double) -> CGPoint {
        let fall = stage.scene.fall, icon = fall.icon(at: time), size = Self.room
        // It follows the icon down, and at the end stands on the edge of the screen.
        let x = icon.place.x + (fall.place.x - icon.place.x) * min(1, time / max(0.001, fall.hit))
        return CGPoint(x: ((x - size.width / 2) * stage.scale).rounded() / stage.scale, y: (max(0, icon.place.y - size.height / 2) * stage.scale).rounded() / stage.scale)
    }

    /// `time` is seconds from letting go, `most` how many times light may be brighter than white, `frame` how long the frame stays on the screen,
    /// and `effort` how much of the blur there is time for, from 0 to 1. In the picture `at` is the lower left pixel of the room.
    func draw(_ stage: Stage, at time: Double, frame duration: Double, most: Double, effort: Double = 1, into target: MTLTexture, at pixel: CGPoint, buffer: MTLCommandBuffer) {
        let scene = stage.scene, fall = scene.fall, room = Self.room, corner = corner(of: stage, at: time), since = time - scene.hit
        // Subframes make the blur. What moves far while a frame is seen needs more of them, and cracks and lying pieces need few.
        let isQuick = since < 0 ? time > scene.hit * 0.4 : since > scene.clock.snap && since < scene.clock.over + 0.6
        let steps = max(4, min(16, Int((isQuick ? 14 : 6) * min(1.2, duration * 60) * effort + 1.5)))
        let left = corner.x - fall.place.x, area = SIMD4(Float(left), Float(corner.y), Float(room.width), Float(room.height))
        // The crack is followed by the light, and the light gets softer while the pieces lie.
        let shine = since < 0 ? 1.0 : 1 + 0.5 * exp(-since * 5)
        // While the pieces hang in the air, the eye goes around them.
        let around = scene.aside(at: time)
        func frame(_ step: Int) -> Frame {
            let part = (Double(step) + 0.5) / Double(steps) - 0.5, time = time + part * duration * 0.6, since = max(0, time - scene.hit), hung = scene.clock.hung(since)
            // The eye wanders over a small lens: what is far from the plane of the icon gets soft.
            let turn = Double(step) * 2.39996, radius = 7 * (Double(step) + 0.5).squareRoot() / Double(steps).squareRoot()
            // Every subframe is moved by a part of a pixel, or the thin bright edges would be dotted lines.
            let moved = SIMD2(Double(step) * 0.7549, Double(step) * 0.5698), aside = (moved - moved.rounded(.down) - 0.5) / stage.scale
            return Frame(eye: SIMD4(Float(around + cos(turn) * radius), Float(180 + sin(turn) * radius), Float(Self.eye), Float(shine)), room: SIMD4(Float(left + aside.x), Float(corner.y + aside.y), area.z, area.w),
                         time: SIMD4(Float(since), Float(scene.clock.slowed(since)), Float(scene.cracks(at: time)), Float(since - (scene.rest - GlassScene.ending))),
                         slab: SIMD4(Float(fall.thickness), Float(fall.thickness * -0.42), Float(fall.side), Float(most)),
                         colour: SIMD4(stage.colour, Float(step)), hit: SIMD4(Float(fall.touch.x), Float(fall.touch.y), Float(scene.force), stage.seed),
                         more: SIMD4(Float(fall.glass(at: time)), Float(scene.clock.slowed(since + duration * 0.6 / Double(steps)) - scene.clock.slowed(since)), Float(fall.lamp), hung > 0 && hung < 1 ? Float(-1.4 + 2.8 * hung) : 9))
        }
        let isWhole = scene.isWhole(at: time), order = scene.order(at: time, eye: SIMD3(Float(around), 180, Float(Self.eye)))
        guard let order = device.makeBuffer(bytes: order, length: order.count * 4) else { return }
        clear(stage.sum, buffer)
        for step in 0..<steps {
            var frame = frame(step)
            let part = (Double(step) + 0.5) / Double(steps) - 0.5, poses = scene.poses(at: time + part * duration * 0.6, isWhole: isWhole)
            let pass = MTLRenderPassDescriptor()
            (pass.colorAttachments[0].texture, pass.colorAttachments[0].resolveTexture) = (stage.many, stage.one)
            (pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (.clear, .multisampleResolve)
            pass.colorAttachments[0].clearColor = MTLClearColor()
            (pass.depthAttachment.texture, pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (stage.deep, .clear, .dontCare, 0)
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass), let places = device.makeBuffer(bytes: poses, length: poses.count * MemoryLayout<GlassScene.Pose>.stride) else { return }
            encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 2)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 2)
            encoder.setFragmentTexture(stage.paint, index: 0)
            encoder.setVertexTexture(stage.paint, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setVertexSamplerState(sampler, index: 0)
            encoder.setRenderPipelineState(shard)
            encoder.setDepthStencilState(nearest)
            encoder.setVertexBuffer(isWhole ? stage.whole : stage.broken, offset: 0, index: 0)
            encoder.setVertexBuffer(places, offset: 0, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: order.length / 4, indexType: .uint32, indexBuffer: order, indexBufferOffset: 0)
            if frame.time.y > 0 {
                encoder.setDepthStencilState(looking)
                encoder.setRenderPipelineState(dust)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3, instanceCount: scene.dust)
            }
            encoder.endEncoding()
            var share = 1 / Float(steps)
            fill(from: [stage.one], to: stage.sum, add, .load, buffer) { $0.setFragmentBytes(&share, length: 4, index: 0) }
        }
        // The light spreads: down to small pictures and back up, every one softer than the one before.
        fill(from: [stage.sum], to: stage.glow[0], bright, .dontCare, buffer)
        for (from, to) in zip(stage.glow, stage.glow.dropFirst()) { fill(from: [from], to: to, down, .dontCare, buffer) }
        for level in stride(from: stage.glow.count - 1, to: 0, by: -1) where level != 3 { fill(from: [stage.glow[level]], to: stage.glow[level - 1], up, .load, buffer) }

        // The hit is seen on the screen for a moment: a light under it, and one that runs along the edge both ways. The same light comes back for the pieces.
        let lit = since < 0 ? 0 : exp(-since / 0.07) * (0.25 + 0.55 * scene.weight), far = 90 + 130 * scene.weight, last = since - (scene.rest - GlassScene.ending)
        let run = max(0, min(1, since / 0.17)), wave = last < 0 ? (far * (1 - (1 - run) * (1 - run)), far * 0.3, since < 0 ? 0 : max(0, 1 - max(0, since - 0.08) / 0.18))
            : (last / GlassScene.sweep * GlassScene.reach, 40, 0.55 * max(0, 1 - max(0, last / GlassScene.sweep - 0.7) / 0.5))
        var about = Last(room: area, light: SIMD4(stage.colour * 0.7 + 0.3, Float(lit)), more: SIMD4(Float(most), Float(0.115 + 0.205 * min(1, time / max(0.001, scene.hit))), since < 0 ? 1 : 0.8, 0), wave: SIMD4(Float(wave.0), Float(wave.1), Float(wave.2), 0))
        let final = MTLRenderPassDescriptor()
        (final.colorAttachments[0].texture, final.colorAttachments[0].loadAction, final.colorAttachments[0].storeAction) = (target, .clear, .store)
        final.colorAttachments[0].clearColor = MTLClearColor()
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: final) else { return }
        encoder.setRenderPipelineState(self.last)
        encoder.setViewport(MTLViewport(originX: pixel.x, originY: Double(target.height) - pixel.y - Double(stage.sum.height), width: Double(stage.sum.width), height: Double(stage.sum.height), znear: 0, zfar: 1))
        encoder.setFragmentBytes(&about, length: MemoryLayout<Last>.stride, index: 0)
        for (index, texture) in [stage.sum, stage.glow[0], stage.glow[3]].enumerated() { encoder.setFragmentTexture(texture, index: index) }
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func clear(_ texture: MTLTexture, _ buffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (texture, .clear, .store)
        pass.colorAttachments[0].clearColor = MTLClearColor()
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
    }

    private func fill(from textures: [MTLTexture], to target: MTLTexture, _ pipeline: MTLRenderPipelineState, _ load: MTLLoadAction, _ buffer: MTLCommandBuffer, _ prepare: (MTLRenderCommandEncoder) -> Void = { _ in }) {
        let pass = MTLRenderPassDescriptor()
        (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (target, load, .store)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        encoder.setFragmentSamplerState(sampler, index: 0)
        prepare(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

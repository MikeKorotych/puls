// Films one fall with its sound: this is how to look at the glass, and listen to it, after a change. Usage:
//   swiftc -O -swift-version 5 -target arm64-apple-macos26 -o /tmp/glass Sources/Puls/Glass/*.swift Tools/glass.swift
//   /tmp/glass <film.mov> [GB of memory] [speed to the side] [speed up] [app]
import AppKit
import AVFoundation
import CoreImage
import Metal
import simd

@main
enum Film {
    static let size = CGSize(width: 1200, height: 750), scale = 2.0, rate = 60.0

    static func main() async throws {
        let words = CommandLine.arguments
        func number(_ index: Int, _ usual: Double) -> Double { words.count > index ? Double(words[index]) ?? usual : usual }
        guard words.count > 1, let device = MTLCreateSystemDefaultDevice() else { return print("glass <film.mov> [GB of memory] [speed to the side] [speed up] [app]") }

        var frame = NSRect(x: 0, y: 0, width: 512, height: 512)
        let picture = NSWorkspace.shared.icon(forFile: words.count > 5 ? words[5] : "/Applications/Safari.app").cgImage(forProposedRect: &frame, context: nil, hints: nil)!
        let fall = GlassFall(outline: GlassScene.outline(of: picture), side: 80, from: CGPoint(x: size.width / 2, y: size.height * 0.62), speed: CGVector(dx: number(3, 0), dy: number(4, 0)), tilt: 0, memory: number(2, 2), room: size)
        let scene = GlassScene(fall), renderer = try GlassRenderer(device: device, output: .rgba16Float), stage = GlassRenderer.Stage(renderer, scene, GlassRenderer.Paint(renderer, picture)!, scale: scale)!
        print(String(format: "weight %.2f, the hit at %.2f s, %d pieces, %d landings", scene.weight, scene.hit, scene.pieces.count, scene.hits.count))

        let file = URL(filePath: words[1]), wide = Int(size.width * scale), high = Int(size.height * scale)
        try? FileManager.default.removeItem(at: file)
        let film = try AVAssetWriter(url: file, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: wide, AVVideoHeightKey: high])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide,
                                                                                                                 kCVPixelBufferHeightKey as String: high, kCVPixelBufferMetalCompatibilityKey as String: true])
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
        film.add(video)
        film.add(sound)
        film.startWriting()
        film.startSession(atSourceTime: .zero)
        sound.append(try heard(scene))
        sound.markAsFinished()

        let about = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: wide, height: high, mipmapped: false)
        about.usage = [.renderTarget, .shaderRead]
        // Blended as on the screen, without any conversion.
        let target = device.makeTexture(descriptor: about)!, painter = CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let back = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: Double(wide), y: Double(high)), "inputColor0": CIColor(red: 0.11, green: 0.12, blue: 0.19),
                                                                   "inputColor1": CIColor(red: 0.20, green: 0.21, blue: 0.33)])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: wide, height: high))
        for index in 0..<Int((scene.hit + scene.rest + 0.2) * rate) {
            let time = Double(index) / rate, corner = renderer.corner(of: stage, at: time), buffer = renderer.queue.makeCommandBuffer()!
            renderer.draw(stage, at: time, frame: 1 / rate, most: 1, into: target, at: CGPoint(x: corner.x * scale, y: corner.y * scale), buffer: buffer)
            buffer.commit()
            await buffer.completed()
            var pixels: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, frames.pixelBufferPool!, &pixels)
            painter.render(CIImage(mtlTexture: target, options: [.colorSpace: NSNull()])!.oriented(.downMirrored).composited(over: back), to: pixels!)
            while !video.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            frames.append(pixels!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(rate)))
        }
        video.markAsFinished()
        await film.finishWriting()
        if let error = film.error { throw error }
    }

    /// The sound from the first frame on.
    static func heard(_ scene: GlassScene) throws -> CMSampleBuffer {
        let samples = GlassSound(scene).samples, silent = Int((scene.hit - GlassSound.lead) * 44100) * 2
        let all = silent > 0 ? [Int16](repeating: 0, count: silent) + samples : Array(samples.dropFirst(-silent)), bytes = all.count * 2
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        let kind = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true)!
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: kind.streamDescription, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let format, let block else { throw CocoaError(.featureUnsupported) }
        _ = all.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: all.count / 2, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
        guard let sample else { throw CocoaError(.featureUnsupported) }
        return sample
    }
}

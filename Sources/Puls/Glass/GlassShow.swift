import AppKit
import Metal
import QuartzCore

/// Plays a `GlassScene` over the screen.
///
/// The frames are made on a thread of their own, ahead of everything else: an app is thrown out exactly when the Mac is too busy, and
/// the main thread is just then changing the panel. Every frame knows its own moment, so a late one is left out and nothing slows down.
final class GlassShow: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Made when an app is taken for the first time, and there long before it is let go. Nil where Metal does not work.
    static let renderer = Task.detached(priority: .userInitiated) { () -> GlassRenderer? in
        MTLCreateSystemDefaultDevice().flatMap { try? GlassRenderer(device: $0, output: .rgba16Float) }
    }

    let layer = CAMetalLayer()
    private let renderer: GlassRenderer, stage: GlassRenderer.Stage, origin: CGPoint, released: CFTimeInterval
    private let begun: @Sendable () -> Void, over: @Sendable () -> Void
    private var last: CFTimeInterval?, pace = 1.0 / 60, effort = 1.0, isMoved = false, isOver = false
    private let lock = NSLock(), isShown = DispatchSemaphore(value: 0)
    private var start: CFTimeInterval?, light = 1.0, took = 0.0

    /// How many times brighter than white the screen can be now. Only the main thread may ask the screen.
    var brightest: Double {
        get { lock.withLock { light } }
        set { lock.withLock { light = min(2.4, max(1, newValue)) } }
    }

    /// The app was let go at `released`, and `scale` is pixels in a point. `begun` comes when the first frame is on the screen, `over`
    /// after the last one, both on any thread.
    init?(_ renderer: GlassRenderer, _ scene: GlassScene, _ paint: GlassRenderer.Paint, scale: Double, isBright: Bool, in room: CGSize, released: CFTimeInterval, begun: @escaping @Sendable () -> Void, over: @escaping @Sendable () -> Void) {
        guard let stage = GlassRenderer.Stage(renderer, scene, paint, scale: scale) else { return nil }
        (self.renderer, self.stage, self.released, self.begun, self.over) = (renderer, stage, released, begun, over)
        let size = GlassRenderer.room, fall = scene.fall, from = fall.icon(at: 0).place
        // From above the place where it was let go down to the edge of the screen.
        let height = min(room.height, max(size.height, from.y + 200)), middle = (from.x + fall.place.x) / 2, width = size.width + abs(from.x - fall.place.x)
        origin = CGPoint(x: ((middle - width / 2) * scale).rounded() / scale, y: 0)
        super.init()
        layer.device = renderer.device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.contentsScale = scale
        layer.frame = CGRect(x: origin.x, y: 0, width: width, height: height)
        layer.drawableSize = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        if isBright { layer.preferredDynamicRange = .high }
    }

    func play() {
        let thread = Thread { [self] in
            Self.hurry()
            var link = link(), since = CACurrentMediaTime(), patience = 0.2
            while !isOver {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
                let now = CACurrentMediaTime()
                // When another desktop is chosen, the link falls silent for good, and the pieces would hang in the air. A new link goes on.
                if now - max(last ?? 0, since) > patience {
                    link.invalidate()
                    nudge()
                    (link, since, patience, isMoved) = (self.link(), now, patience * 1.2, true)
                }
                // Whatever happens to the screen, nothing stays on it.
                if !isOver, now > (start ?? released) + stage.scene.hit + stage.scene.rest + 0.5 { end() }
            }
            link.invalidate()
        }
        thread.name = "Glass"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func link() -> CAMetalDisplayLink {
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        link.add(to: .current, forMode: .default)
        return link
    }

    /// After another desktop was chosen, new frames are seen only when something changes in the layers as well.
    private func nudge() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = layer.opacity == 1 ? 0.999 : 1
        CATransaction.commit()
        CATransaction.flush()
    }

    private func end() {
        isOver = true
        over()
    }

    /// Waits for the first frame: only then it is known when the hit will be.
    func hit() -> CFTimeInterval? {
        guard isShown.wait(timeout: .now() + 3) == .success else { return nil }
        return lock.withLock { start }.map { $0 + stage.scene.hit }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard !isOver else { return }
        // The app has been falling since it was let go. Only on a Mac that is very late it waits for its hit.
        let scene = stage.scene, now = update.targetPresentationTimestamp, isFirst = last == nil, begin = start ?? max(released, now - scene.hit), time = now - begin
        guard time < scene.hit + scene.rest, let buffer = renderer.queue.makeCommandBuffer() else { return end() }
        // As long as a frame is seen, so long is its blur.
        let step = max(1.0 / 240, min(1.0 / 30, last.map { now - $0 } ?? 1.0 / 60)), place = renderer.corner(of: stage, at: time), scale = stage.scale
        (last, pace) = (now, min(pace, step))
        effort = Self.effort(effort, took: lock.withLock { took }, of: pace)
        renderer.draw(stage, at: time, frame: step, most: brightest, effort: effort, into: update.drawable.texture, at: CGPoint(x: (place.x - origin.x) * scale, y: place.y * scale), buffer: buffer)
        if isFirst {
            lock.withLock { start = begin }
            isShown.signal()
            let begun = begun
            update.drawable.addPresentedHandler { _ in begun() }
        }
        buffer.present(update.drawable)
        buffer.addCompletedHandler { [self] buffer in lock.withLock { took = buffer.gpuEndTime - buffer.gpuStartTime } }
        buffer.commit()
        if isMoved { nudge() }
    }

    /// When the graphics are busy as well, the blur gets simpler, so that the frames still come in time. `took` is what the last one has
    /// needed, `frame` how often they have to come.
    static func effort(_ now: Double, took: Double, of frame: Double) -> Double {
        took > frame * 0.7 ? max(0.2, now * frame * 0.6 / took) : min(1, now * 1.1)
    }

    /// Asks the system to run this thread in time, like the ones that play music: a little work, but often.
    private static func hurry() {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let moment = Double(base.denom) / Double(base.numer) * 1_000_000
        var policy = thread_time_constraint_policy_data_t(period: 0, computation: UInt32(2 * moment), constraint: UInt32(6 * moment), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { _ = thread_policy_set(mach_thread_self(), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count) }
        }
    }
}

import AppKit
import PulsCore
import simd
import SwiftUI

/// An app is taken by its row or by its part of a bar, carried over the edge of the panel and let go there. That quits it.
@MainActor
final class Hand: ObservableObject {
    struct Load: Equatable {
        let part: WhoView.Part
        /// Over the edge: letting go now throws it out.
        var isOut = false
    }

    nonisolated static let space = "panel"

    @Published private(set) var load: Load?
    var onThrow: (Owner, Use) -> Void = { _, _ in }

    private var flight: Flight?
    /// Lives until the button of the mouse is up. After Escape it keeps the same press from taking the app again.
    private var monitor: Any?
    private var keys: Timer?
    private weak var panel: NSWindow?
    /// The last few places of the pointer: they give the speed of the throw.
    private var trail: [(time: TimeInterval, point: NSPoint)] = []

    /// `picture` is where the app is drawn now and `location` is the pointer, both in the panel.
    func take(_ part: WhoView.Part, at location: CGPoint, from picture: CGRect, color: NSColor?) {
        guard load == nil, monitor == nil, let event = NSApp.currentEvent, let window = event.window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let source = NSRect(x: point.x + picture.minX - location.x, y: point.y + location.y - picture.maxY, width: picture.width, height: picture.height)
        load = Load(part: part)
        panel = window
        trail = [(event.timestamp, point)]
        flight = Flight(part: part, at: point, from: source, color: color)
        // SwiftUI forgets a gesture together with the view it has begun on, and the parts of a bar come and go.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.follow(event) }
            return event
        }
        // While the button is down, nobody takes the keys out of the queue.
        let keys = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                while let key = NSApp.nextEvent(matching: .keyDown, until: nil, inMode: .eventTracking, dequeue: true) {
                    if key.keyCode == 53 { self?.finish(isThrown: false) }
                }
            }
        }
        RunLoop.main.add(keys, forMode: .common)
        self.keys = keys
    }

    /// The panel is gone, and nobody will tell about the mouse any more.
    func cancel() {
        forget()
        finish(isThrown: false)
    }

    private func follow(_ event: NSEvent) {
        guard let window = event.window ?? panel else { return }
        carry(to: window.convertPoint(toScreen: event.locationInWindow), at: event.timestamp)
        if event.type == .leftMouseUp {
            forget()
            finish(isThrown: load?.isOut == true)
        }
    }

    private func carry(to point: NSPoint, at time: TimeInterval) {
        guard var load, let panel else { return }
        trail = trail.filter { time - $0.time < 0.08 } + [(time, point)]
        // A step further out than back in, so that it does not flicker on the edge.
        let isOut = load.part.canQuit && !panel.frame.insetBy(dx: load.isOut ? 0 : -14, dy: load.isOut ? 0 : -14).contains(point)
        if isOut != load.isOut {
            load.isOut = isOut
            self.load = load
            flight?.label(load)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        flight?.move(to: point)
    }

    private var speed: CGVector {
        guard let first = trail.first, let last = trail.last, last.time > first.time else { return .zero }
        return CGVector(dx: (last.point.x - first.point.x) / (last.time - first.time), dy: (last.point.y - first.point.y) / (last.time - first.time))
    }

    private func forget() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        keys?.invalidate()
        keys = nil
    }

    private func finish(isThrown: Bool) {
        guard let load, let flight else { return }
        self.flight = nil
        if isThrown, let owner = load.part.owner {
            flight.fall(speed: speed, beside: panel)
            // In this order: for a moment without both, the app would be back in the bars.
            onThrow(owner, load.part.use)
            self.load = nil
        } else {
            flight.comeBack { [weak self] in self?.load = nil }
        }
    }
}

/// Makes a view something to be taken. `picture` finds the picture of the app inside the frame of the view.
struct Grip: ViewModifier {
    @ObservedObject var hand: Hand
    let part: WhoView.Part
    var color: NSColor?
    var picture: (CGRect) -> CGRect = { $0 }
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Hand.space)) } action: { frame = $0 }
            .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(Hand.space)).onChanged {
                hand.take(part, at: $0.location, from: picture(frame), color: color)
            })
            .pointerStyle(hand.load == nil ? .grabIdle : .grabActive)
    }
}

/// The app in the air: over everything on the screen, and every click goes through.
@MainActor
private final class Flight: NSObject {
    /// From the hand to the edge of the screen the icon stays as large as this.
    private static let side: CGFloat = 80

    /// What breaking needs. It is made while the app is still carried.
    private struct Glass: @unchecked Sendable {
        let renderer: GlassRenderer, paint: GlassRenderer.Paint, outline: [SIMD2<Double>]
    }

    private let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let carrier = CALayer(), swing = CALayer(), icon = CALayer(), shade = CAGradientLayer(), stage = CALayer()
    private let tag = NSHostingView(rootView: Tag(load: nil))
    private let source: NSRect, memory: Double
    private let isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private let glass: Task<Glass?, Never>
    private var ready: Glass?
    private var fear = Fear(), isOut = false
    private var link: CADisplayLink?, last: CFTimeInterval?
    private var show: GlassShow?

    init(part: WhoView.Part, at point: NSPoint, from source: NSRect, color: NSColor?) {
        (self.source, memory) = (source, part.use.memory / 1_000_000_000)
        let side = Self.side, picture = Self.picture(of: part.owner)
        icon.contents = picture
        glass = Task.detached(priority: .userInitiated) {
            guard let picture, let renderer = await GlassShow.renderer.value, let paint = GlassRenderer.Paint(renderer, picture) else { return nil }
            return Glass(renderer: renderer, paint: paint, outline: GlassScene.outline(of: picture))
        }
        super.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.level = NSWindow.Level(NSWindow.Level.popUpMenu.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let root = NSView()
        root.wantsLayer = true
        window.contentView = root
        root.addSubview(tag)

        swing.bounds.size = CGSize(width: side, height: side)
        // Held by its upper edge, so it hangs and swings.
        swing.anchorPoint = CGPoint(x: 0.5, y: 0.9)
        swing.position = CGPoint(x: 0, y: side * 0.4)
        icon.frame = swing.bounds
        icon.shadowOpacity = 0.35
        icon.shadowRadius = 9
        icon.shadowOffset = CGSize(width: 0, height: -5)
        swing.addSublayer(icon)
        // Leaning over, it gets out of the light.
        shade.frame = swing.bounds
        shade.colors = [0.06, 0.52].map { CGColor(gray: 0, alpha: $0) }
        (shade.startPoint, shade.endPoint, shade.opacity) = (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0), 0)
        let shape = CALayer()
        (shape.frame, shape.contents) = (shade.bounds, picture)
        shade.mask = shape
        icon.addSublayer(shade)
        carrier.addSublayer(swing)
        // In the hand it is looked at from close by, so that one sees how it leans.
        carrier.sublayerTransform.m34 = -1 / 420
        root.layer?.addSublayer(carrier)
        root.layer?.addSublayer(stage)

        label(Hand.Load(part: part))
        move(to: point)
        let away = CGSize(width: source.midX - point.x, height: source.midY - point.y)
        if let color, !isCalm { release(color, from: away) }
        icon.add(Self.spring("transform", from: CATransform3DScale(CATransform3DMakeTranslation(away.width, away.height, 0), min(1, source.height / side), min(1, source.height / side), 1), to: CATransform3DIdentity), forKey: nil)
        window.orderFrontRegardless()
        guard !isCalm else { return }
        link = root.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        Task { ready = await glass.value }
        // The very first sound takes a fifth of a second to get ready, and headphones may be asleep. So for a start there is silence.
        DispatchQueue.global(qos: .userInitiated).async { GlassSound(trembling: 0).play(at: 0, sparing: 0) }
    }

    func label(_ load: Hand.Load) {
        isOut = load.isOut
        tag.rootView = Tag(load: load)
        tag.setFrameSize(tag.fittingSize)
        place()
    }

    func move(to point: NSPoint) {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }), window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
        still { carrier.position = CGPoint(x: point.x - window.frame.minX, y: point.y - window.frame.minY) }
        place()
    }

    /// The name stays on the screen even when the app is carried to its edge.
    private func place() {
        let size = tag.frame.size, at = carrier.position, limit = window.frame.width - size.width - 6
        tag.setFrameOrigin(CGPoint(x: max(6, min(limit, at.x - size.width / 2)), y: max(6, at.y - Self.side / 2 - 6 - size.height)))
    }

    /// Hanging and trembling.
    @objc private func tick(_ link: CADisplayLink) {
        let step = min(1 / 30, link.targetTimestamp - (last ?? link.targetTimestamp - link.duration))
        last = link.targetTimestamp
        let at = carrier.position, corner = window.frame.origin
        fear.step(step, at: SIMD2(corner.x + at.x, corner.y + at.y), height: at.y, isOut: isOut)
        still {
            let turn = simd_quatd(angle: fear.tilt + fear.shake.y, axis: SIMD3(0, 0, 1)) * simd_quatd(angle: fear.nod, axis: SIMD3(1, 0, 0))
            swing.transform = CATransform3DConcat(Self.turned(turn), CATransform3DMakeTranslation(fear.shake.x, fear.lift, 0))
            shade.opacity = Float(max(0, fear.nod))
        }
        if let (wait, long) = fear.rattle {
            let time = link.targetTimestamp + wait
            DispatchQueue.global(qos: .userInitiated).async { GlassSound(trembling: long).play(at: time, sparing: long / 2) }
        }
    }

    /// The piece of the bar lets the icon go.
    private func release(_ color: NSColor, from away: CGSize) {
        let plate = CALayer()
        plate.backgroundColor = color.cgColor
        plate.opacity = 0
        let motion = CAAnimationGroup()
        motion.animations = [Self.change("bounds.size", from: source.size, to: CGSize(width: Self.side, height: Self.side)), Self.change("cornerRadius", from: 7, to: 20),
                             Self.change("position", from: CGPoint(x: away.width, y: away.height), to: CGPoint.zero), Self.change("opacity", from: 1, to: 0)]
        motion.duration = 0.3
        motion.timingFunction = CAMediaTimingFunction(name: .easeOut)
        plate.add(motion, forKey: nil)
        carrier.insertSublayer(plate, below: swing)
    }

    func comeBack(then done: @escaping @MainActor () -> Void) {
        tag.isHidden = true
        link?.invalidate()
        let home = CGPoint(x: source.midX - window.frame.minX, y: source.midY - window.frame.minY), scale = min(1, source.height / Self.side)
        carrier.add(Self.spring("position", from: carrier.position, to: home), forKey: nil)
        swing.add(Self.spring("transform", from: swing.transform, to: CATransform3DIdentity), forKey: nil)
        shade.add(Self.change("opacity", from: shade.opacity, to: 0, duration: 0.2), forKey: nil)
        icon.add(Self.spring("transform", from: CATransform3DIdentity, to: CATransform3DMakeScale(scale, scale, 1)), forKey: nil)
        still {
            carrier.position = home
            swing.transform = CATransform3DIdentity
            icon.transform = CATransform3DMakeScale(scale, scale, 1)
            (icon.shadowOpacity, shade.opacity) = (0, 0)
        }
        close(after: isCalm ? 0 : 0.36, then: done)
    }

    /// Falls to the bottom edge of the screen and breaks there. What is heavy shakes the panel.
    func fall(speed: CGVector, beside panel: NSWindow?) {
        tag.isHidden = true
        guard !isCalm else { return fade() }
        if let ready { return fall(ready, speed: speed, beside: panel) }
        // Only the very first time it may not be ready. So long the app hangs in the air and trembles.
        Task { if let glass = await glass.value { fall(glass, speed: speed, beside: panel) } else { fade() } }
    }

    private func fall(_ glass: Glass, speed: CGVector, beside panel: NSWindow?) {
        link?.invalidate()
        // It goes on from where the hand has left it.
        let side = Double(Self.side), tilt = fear.tilt + fear.shake.y, room = window.frame.size, released = CACurrentMediaTime()
        let start = CGPoint(x: carrier.position.x + fear.shake.x + side * 0.4 * sin(tilt) * cos(fear.nod), y: carrier.position.y + fear.lift + side * 0.4 * (1 - cos(tilt) * cos(fear.nod)))
        let way = GlassFall(outline: glass.outline, side: side, from: start, speed: speed, tilt: tilt, nod: fear.nod, memory: memory, room: room)
        still {
            swing.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            swing.position = .zero
            carrier.sublayerTransform.m34 = -1 / GlassRenderer.eye
            shade.opacity = 0
        }
        if fear.nod > 0.05 { shade.add(Self.change("opacity", from: fear.nod, to: 0, duration: 0.08), forKey: nil) }
        let moments = stride(from: 0, through: way.hit + 1 / 60, by: 1 / 60).map(way.icon)
        carrier.add(Self.film("position", moments.map { NSValue(point: CGPoint(x: $0.place.x, y: $0.place.y)) }, since: released), forKey: nil)
        swing.add(Self.film("transform", moments.map { NSValue(caTransform3D: Self.turned($0.turn)) }, since: released), forKey: nil)
        // From here on nothing waits for this thread. It has a panel to change now.
        CATransaction.flush()

        let pixels = Double(window.backingScaleFactor), isBright = (window.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1.05
        let old = Layer(carrier), place = Layer(stage), done: @Sendable () -> Void = { DispatchQueue.main.async { MainActor.assumeIsolated { self.close() } } }
        Self.queue.async {
            let scene = GlassScene(way)
            // The glass is over the icon in the air now, exactly there.
            let show = GlassShow(glass.renderer, scene, glass.paint, scale: pixels, isBright: isBright, in: room, released: released, begun: { old.change { $0.isHidden = true } }, over: done)
            guard let show else { return DispatchQueue.main.async { MainActor.assumeIsolated { self.fade() } } }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.follow(show) } }
            place.change { $0.addSublayer(show.layer) }
            show.play()
            let sound = GlassSound(scene)
            guard let hit = show.hit() else { return }
            sound.play(at: hit - GlassSound.lead, sparing: GlassSound.lead - 0.02)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.shake(panel, since: hit, weight: way.weight) } }
            // Whoever has let it go on a trackpad feels it as well.
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, hit - CACurrentMediaTime())) { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
    }

    private static let queue = DispatchQueue(label: "Glass", qos: .userInteractive)

    /// The panel jumps like everything on a table when something heavy lands on it.
    private func shake(_ panel: NSWindow?, since time: CFTimeInterval, weight: Double) {
        guard let panel, panel.isVisible, panel.screen == window.screen, let layer = (panel.contentView?.superview ?? panel.contentView)?.layer else { return }
        let jolt = CAKeyframeAnimation(keyPath: "transform.translation.y"), frames = 24
        jolt.values = (0...frames).map { index in
            let time = Double(index) / 60
            return -6 * weight * exp(-time / 0.08) * sin(time * 2 * .pi * 10)
        }
        (jolt.duration, jolt.beginTime, jolt.isAdditive) = (Double(frames) / 60, layer.convertTime(time, from: nil), true)
        layer.add(jolt, forKey: nil)
    }

    /// A screen that can be brighter than white takes its time to get there, and only this thread may ask it.
    private func follow(_ show: GlassShow) {
        self.show = show
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let show = self.show else { return timer.invalidate() }
                if let screen = self.window.screen { show.brightest = screen.maximumExtendedDynamicRangeColorComponentValue }
            }
        }
    }

    private func close() {
        window.orderOut(nil)
        show = nil
        stage.sublayers = nil
    }

    private func fade() {
        link?.invalidate()
        icon.add(Self.change("opacity", from: 1, to: 0, duration: 0.2), forKey: nil)
        still { icon.opacity = 0 }
        close(after: 0.25)
    }

    private func close(after delay: Double, then done: @escaping @MainActor () -> Void = {}) {
        // The block keeps the window alive until then.
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                done()
                self.window.orderOut(nil)
            }
        }
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func turned(_ turn: simd_quatd) -> CATransform3D {
        let (x, y, z) = simd_matrix3x3(turn).columns
        return CATransform3D(m11: x.x, m12: x.y, m13: x.z, m14: 0, m21: y.x, m22: y.y, m23: y.z, m24: 0, m31: z.x, m32: z.y, m33: z.z, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
    }

    /// 60 values a second. The last one stays.
    private static func film(_ key: String, _ values: [Any], since start: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        (animation.values, animation.duration, animation.fillMode, animation.isRemovedOnCompletion) = (values, Double(values.count - 1) / 60, .forwards, false)
        animation.beginTime = start
        return animation
    }

    private static func change(_ key: String, from: Any, to: Any, duration: Double = 0) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        (animation.fromValue, animation.toValue, animation.duration) = (from, to, duration)
        return animation
    }

    private static func spring(_ key: String, from: Any, to: Any) -> CASpringAnimation {
        let animation = CASpringAnimation(perceptualDuration: 0.32, bounce: 0.18)
        (animation.keyPath, animation.fromValue, animation.toValue, animation.duration) = (key, from, to, animation.settlingDuration)
        return animation
    }

    /// Large enough for the pieces that come at the viewer. What has no icon is carried as a plate with its sign.
    private static func picture(of owner: Owner?) -> CGImage? {
        if let icon = owner?.icon {
            let size = Int(side * 4), context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            var frame = NSRect(x: 0, y: 0, width: size, height: size)
            guard let context, let image = icon.cgImage(forProposedRect: &frame, context: nil, hints: nil) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: frame)
            return context.makeImage()
        }
        let renderer = ImageRenderer(content: OwnerIcon(owner: owner, size: side * 0.6).environment(\.colorScheme, .dark)
            .frame(width: side, height: side).background(Color(white: 0.24), in: .rect(cornerRadius: 19)).padding(5))
        renderer.scale = 4
        return renderer.cgImage
    }
}

/// Changes a layer at once from any thread.
private struct Layer: @unchecked Sendable {
    private let layer: CALayer

    init(_ layer: CALayer) { self.layer = layer }

    func change(_ what: (CALayer) -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        what(layer)
        CATransaction.commit()
        CATransaction.flush()
    }
}

/// Under the app in the air: its name, and over the edge what letting go will do.
private struct Tag: View {
    let load: Hand.Load?

    var body: some View {
        let isOut = load?.isOut == true
        HStack(spacing: 6) {
            Text(text).fontWeight(.semibold)
            if isOut, let memory = load?.part.use.memory { Text("−\(Format.size(memory))").opacity(0.72) }
        }
        .font(.system(size: 13)).monospacedDigit().lineLimit(1).fixedSize()
        .foregroundStyle(isOut ? .black : .white)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(isOut ? Color(red: 0.96, green: 0.73, blue: 0.32) : Color(white: 0.13).opacity(0.94), in: .capsule)
        .padding(4)
    }

    private var text: String {
        switch load?.part.id {
        case nil: ""
        case .rest: t("Тут багато різних програм", "Many different programs")
        case .owner(.macOS): t("Це сама macOS, її не викинути", "This is macOS itself, it stays")
        case .owner where load?.part.isOpening == true: t("Ще відкривається", "Still opening")
        case .owner where load?.part.canQuit != true: t("Це запустила система, звідси не закрити", "The system runs it, it stays")
        case .owner(let owner):
            if load?.isOut != true { owner.name } else if owner.isSimulated { t("Відпустіть, щоб вимкнути", "Let go to shut down") } else { t("Відпустіть, щоб закрити", "Let go to quit") }
        }
    }
}

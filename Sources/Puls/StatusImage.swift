import AppKit
import PulsCore

/// What the menu bar shows.
enum BarStyle: String, CaseIterable, Identifiable {
    case row, numbers, cores, line, level

    var id: Self { self }
    var title: String {
        switch self {
        case .row: t("Числа в ряд", "Numbers in a row")
        case .numbers: t("Числа одне над одним", "Numbers stacked")
        case .cores: t("Ядра й пам’ять", "Cores, memory")
        case .line: t("Крива за 40 с", "Curve, 40 s")
        case .level: t("Лише рівень", "Only the level")
        }
    }
}

/// The picture in the menu bar. It has the colour of the bar and turns amber when the Mac cannot keep up.
@MainActor
enum StatusImage {
    static let height: CGFloat = 22
    /// Drawn again only when something in it has changed.
    private static var ready: [BarStyle: (key: [Int], image: NSImage)] = [:]

    /// With a new version to install, a dot stands after the picture.
    static func marked(_ image: NSImage, hasNews: Bool) -> NSImage {
        guard hasNews else { return image }
        if let last, last.of === image { return last.image }
        let dot: CGFloat = 5, size = image.size, isTemplate = image.isTemplate
        let news = NSImage(size: NSSize(width: size.width + 3 + dot, height: size.height), flipped: true) { _ in
            image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            (isTemplate ? NSColor.black : Theme.amber).setFill()
            NSBezierPath(ovalIn: NSRect(x: size.width + 3, y: 2, width: dot, height: dot)).fill()
            return true
        }
        news.isTemplate = isTemplate
        news.accessibilityDescription = [image.accessibilityDescription, t("є нова версія", "a new version is out")].compactMap { $0 }.joined(separator: "; ")
        last = (image, news)
        return news
    }

    private static var last: (of: NSImage, image: NSImage)?

    /// Without `isExact` one percent more or less is not worth a new picture.
    static func make(_ history: History, style: BarStyle, isExact: Bool = true) -> NSImage {
        let isBad = history.verdict != .calm, busy = history.busy, last = history.last
        let memory = last.asked / max(1, history.machine.memory)
        // Whole pixels and whole percents: anything finer is not seen.
        let key: [Int] = [isBad ? 1 : 0, Language.current == .ukrainian ? 1 : 0] + {
            switch style {
            case .row, .numbers: [percent(busy), percent(memory)]
            case .cores: last.cores.map { Int(($0.total * 22).rounded()) } + [Int((min(1, memory) * 60).rounded())]
            case .line: history.seconds.suffix(40).map { Int(($0.busy * 26).rounded()) }
            case .level: [Int((busy * 16).rounded())]
            }
        }()
        if let ready = ready[style], ready.key == key || !isExact && isNear(ready.key, key, style) { return ready.image }
        let ink = isBad ? Theme.amber : .black
        let image = switch style {
        case .row: row(percent(busy), percent(memory), ink)
        case .numbers: numbers(percent(busy), percent(memory), ink)
        case .cores: cores(history, min(1, memory), ink)
        case .line: line(history.seconds.suffix(40).map(\.busy), ink)
        case .level: level(busy, ink)
        }
        image.isTemplate = !isBad
        image.accessibilityDescription = t("Пульс: процесор \(Format.percent(busy)), пам’ять \(Format.percent(memory))", "Puls: CPU \(Format.percent(busy)), memory \(Format.percent(memory))") + (isBad ? t(", Mac перевантажений", ", the Mac is overloaded") : "")
        ready[style] = (key, image)
        return image
    }

    /// Only numbers can wait. The other styles are drawings, and they live from small steps.
    private static func isNear(_ old: [Int], _ new: [Int], _ style: BarStyle) -> Bool {
        (style == .row || style == .numbers) && old.prefix(2) == new.prefix(2) && zip(old, new).allSatisfy { abs($0 - $1) <= 1 }
    }

    private static func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }

    private static func picture(_ width: CGFloat, _ draw: @escaping () -> Void) -> NSImage {
        NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            draw()
            return true
        }
    }

    private static func fill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat = 0) {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius).fill()
    }

    private static func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, _ line: CGFloat) {
        let path = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
        path.lineWidth = line
        path.stroke()
    }

    private static func numbers(_ busy: Int, _ memory: Int, _ ink: NSColor) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        func text(_ value: Int) -> NSAttributedString { NSAttributedString(string: "\(value)", attributes: [.font: font, .foregroundColor: ink]) }
        // As wide as three digits, so that 99 → 100 does not push the neighbours.
        let width = 13 + ceil(NSAttributedString(string: "100", attributes: [.font: font]).size().width)
        return picture(width) {
            ink.set()
            chip(0, 1.4, 1)
            module(0, 12.95, 1)
            let shift = (11 - text(0).size().height) / 2
            text(busy).draw(at: NSPoint(x: 13, y: 0.5 + shift))
            text(memory).draw(at: NSPoint(x: 13, y: 10.8 + shift))
        }
    }

    /// The sign of the processor, 9.2 wide and high, and of the memory, 9.4 by 7.
    private static func chip(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) {
        frame(x + 1.6 * scale, y + 1.6 * scale, 6 * scale, 6 * scale, 1.4 * scale, 1.3)
        for at in [3.15, 5.15] {
            fill(x, y + at * scale, 1.2 * scale, 0.9 * scale)
            fill(x + 8 * scale, y + at * scale, 1.2 * scale, 0.9 * scale)
        }
    }

    private static func module(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) {
        frame(x + 0.7 * scale, y + 0.65 * scale, 8 * scale, 4.4 * scale, scale, 1.3)
        for at in [2.1, 4.3, 6.5] { fill(x + at * scale, y + 5.75 * scale, 0.9 * scale, 1.2 * scale) }
    }

    /// Both numbers on one line, as large as the clock.
    private static func row(_ busy: Int, _ memory: Int, _ ink: NSColor) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        func text(_ value: Int) -> NSAttributedString { NSAttributedString(string: "\(value)", attributes: [.font: font, .foregroundColor: ink]) }
        let scale: CGFloat = 1.25, sign: CGFloat = 12, gap: CGFloat = 3.5, between: CGFloat = 8
        // The processor jumps all the time, and 9 → 10 must not push the neighbours; past 99 it takes the room it needs.
        let first = ceil(text(max(10, busy)).size().width), second = ceil(text(max(10, memory)).size().width)
        return picture(sign + gap + first + between + sign + gap + second) {
            ink.set()
            let middle = height / 2, top = (height - text(0).size().height) / 2, start = sign + gap + first + between
            chip(0, middle - 4.6 * scale, scale)
            text(busy).draw(at: NSPoint(x: sign + gap + first - text(busy).size().width, y: top))
            ink.set()
            module(start, middle - 3.4 * scale, scale)
            text(memory).draw(at: NSPoint(x: start + sign + gap, y: top))
        }
    }

    private static func cores(_ history: History, _ memory: Double, _ ink: NSColor) -> NSImage {
        let machine = history.machine, loads = history.last.cores
        let groups = [machine.efficient, machine.fast].filter { !$0.isEmpty }
        // Many cores stand closer.
        let bar: CGFloat = loads.count > 12 ? 2 : 3
        let width = max(12, groups.reduce(0) { $0 + CGFloat($1.count) * (bar + 1) } + CGFloat(groups.count - 1) * 2 - 1)
        return picture(width) {
            var x: CGFloat = 0
            for group in groups {
                for core in group {
                    let load = loads.indices.contains(core) ? loads[core].total : 0, filled = max(1.5, 11 * load)
                    ink.withAlphaComponent(0.26).setFill(); fill(x, 4, bar, 11, 0.8)
                    ink.setFill(); fill(x, 15 - filled, bar, filled, 0.8)
                    x += bar + 1
                }
                x += 2
            }
            ink.withAlphaComponent(0.26).setFill(); fill(0, 16.8, width, 2, 1)
            ink.setFill(); fill(0, 16.8, width * memory, 2, 1)
        }
    }

    private static func line(_ values: [Double], _ ink: NSColor) -> NSImage {
        let width: CGFloat = 37
        return picture(width) {
            guard values.count > 1 else { ink.withAlphaComponent(0.4).setFill(); return fill(0, 17, width, 1) }
            let step = width / 39, start = width - step * CGFloat(values.count - 1)
            let curve = NSBezierPath()
            for (index, value) in values.enumerated() {
                let point = NSPoint(x: start + step * CGFloat(index), y: 17.5 - 13 * value)
                index == 0 ? curve.move(to: point) : curve.line(to: point)
            }
            let area = curve.copy() as! NSBezierPath
            area.line(to: NSPoint(x: width, y: 18)); area.line(to: NSPoint(x: start, y: 18)); area.close()
            ink.withAlphaComponent(0.25).setFill(); area.fill()
            ink.setStroke(); curve.lineWidth = 1.5; curve.lineJoinStyle = .round; curve.stroke()
        }
    }

    private static func level(_ busy: Double, _ ink: NSColor) -> NSImage {
        picture(16) {
            ink.set()
            frame(2.6, 5.6, 10.8, 10.8, 2.4, 1.4)
            let filled = max(1, 7.6 * busy)
            fill(4.2, 14.8 - filled, 7.6, filled, 0.8)
            for at in [6.0, 10.0] {
                fill(at - 0.6, 3, 1.2, 1.6); fill(at - 0.6, 17.4, 1.2, 1.6)
                fill(0, at + 2.4, 1.6, 1.2); fill(14.4, at + 2.4, 1.6, 1.2)
            }
        }
    }
}

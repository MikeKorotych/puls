import AppKit
import PulsCore

/// What the menu bar shows.
enum BarStyle: String, CaseIterable, Identifiable {
    case numbers, cores, line, level

    var id: Self { self }
    var title: String {
        switch self {
        case .numbers: t("Процесор і пам’ять числами", "CPU and memory in numbers")
        case .cores: t("Ядра й пам’ять", "Cores and memory")
        case .line: t("Крива за 40 секунд", "Curve of the last 40 seconds")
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

    static func make(_ history: History, style: BarStyle) -> NSImage {
        let isBad = history.verdict != .calm, busy = history.busy, last = history.last
        let memory = last.asked / max(1, history.machine.memory)
        // Whole pixels and whole percents: anything finer is not seen.
        let key: [Int] = [isBad ? 1 : 0, Language.current == .ukrainian ? 1 : 0] + {
            switch style {
            case .numbers: [percent(busy), percent(memory)]
            case .cores: last.cores.map { Int(($0.total * 22).rounded()) } + [Int((min(1, memory) * 60).rounded())]
            case .line: history.seconds.suffix(40).map { Int(($0.busy * 26).rounded()) }
            case .level: [Int((busy * 16).rounded())]
            }
        }()
        if let ready = ready[style], ready.key == key { return ready.image }
        let ink = isBad ? Theme.amber : .black
        let image = switch style {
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
            frame(1.6, 3, 6, 6, 1.4, 1.3)
            for y in [5.0, 7.0] { fill(0, y - 0.45, 1.2, 0.9); fill(8, y - 0.45, 1.2, 0.9) }
            frame(0.7, 13.6, 8, 4.4, 1, 1.3)
            for x in [2.1, 4.3, 6.5] { fill(x, 18.7, 0.9, 1.2) }
            let shift = (11 - text(0).size().height) / 2
            text(busy).draw(at: NSPoint(x: 13, y: 0.5 + shift))
            text(memory).draw(at: NSPoint(x: 13, y: 10.8 + shift))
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

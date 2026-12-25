import PulsCore
import SwiftUI

/// The last minute on one axis of time: what jumped together is seen together.
struct TapeView: View {
    let history: History
    /// How many seconds ago the numbers are from.
    @State private var back = 0
    @FocusState private var isFocused: Bool

    private var seconds: [Second] { history.seconds }
    private var shown: Second { seconds[max(0, seconds.count - 1 - back)] }

    var body: some View {
        let second = shown, machine = history.machine
        VStack(alignment: .leading, spacing: 9) {
            Text(when).foregroundStyle(Theme.quiet).lineLimit(1)
            VStack(alignment: .leading, spacing: 9) {
                lane(t("Процесор", "CPU"), note: kinds(second, machine), value: Format.percent(second.busy)) { Curve(values: seconds.map(\.busy)) }
                if let gpu = second.gpu {
                    lane(t("Графіка", "Graphics"), value: Format.percent(gpu)) { Curve(values: seconds.map { $0.gpu ?? 0 }) }
                }
                memory(second, machine)
                flow(t("Диск", "Disk"), (t("читання", "read"), second.read, seconds.map(\.read)), (t("запис", "written"), second.written, seconds.map(\.written)))
                flow(t("Мережа", "Network"), (t("отримано", "received"), second.received, seconds.map(\.received)), (t("надіслано", "sent"), second.sent, seconds.map(\.sent)))
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("Хто вантажив найбільше", "Who was the busiest")).fontWeight(.semibold)
                    Ribbon(runs: history.runs)
                }
            }
            .overlay { Cursor(back: back) }
            .overlay {
                GeometryReader { space in
                    Color.clear.contentShape(.rect).onContinuousHover { phase in
                        if case .active(let point) = phase { seek(Self.last - Int((point.x / space.size.width * CGFloat(Self.last)).rounded())) } else { back = 0 }
                    }
                }
            }
            .focusable().focused($isFocused).focusEffectDisabled()
            .onKeyPress(.leftArrow) { seek(back + 1); return .handled }
            .onKeyPress(.rightArrow) { seek(back - 1); return .handled }
            .accessibilityElement(children: .contain).accessibilityLabel(t("Остання хвилина", "The last minute"))
            HStack {
                Text(t("хвилину тому", "a minute ago")); Spacer(); Text(t("30 с", "30 s")); Spacer(); Text(t("зараз", "now"))
            }
            .font(.system(size: 11)).foregroundStyle(Theme.quiet).padding(.top, -5).accessibilityHidden(true)
        }
        .onAppear { isFocused = true }
    }

    static let last = History.length - 1

    private func seek(_ seconds: Int) { back = min(max(0, seconds), max(0, self.seconds.count - 1)) }

    private var when: String {
        back == 0 ? t("Остання хвилина", "The last minute") : t("\(back) с тому, найбільше: \(History.leader(of: shown).name)", "\(back) s ago, the busiest: \(History.leader(of: shown).name)")
    }

    private func kinds(_ second: Second, _ machine: Machine) -> Text? {
        guard !machine.efficient.isEmpty, second.cores.count == machine.fast.count + machine.efficient.count else { return nil }
        func average(_ cores: [Int]) -> String { Format.percent(cores.reduce(0) { $0 + second.cores[$1].total } / Double(max(1, cores.count))) }
        return Text(t("швидкі ядра \(average(machine.fast)), ощадні \(average(machine.efficient))", "performance \(average(machine.fast)), efficiency \(average(machine.efficient))"))
    }

    private func memory(_ second: Second, _ machine: Machine) -> some View {
        let asked = seconds.map(\.asked), top = max(machine.memory, asked.max() ?? 0) * 1.02, isShort = second.memory.isShort
        let note = if isShort { Text(second.memory.swap > 50_000_000 ? t("бракує, \(Format.size(second.memory.swap)) на диску", "short, \(Format.size(second.memory.swap)) on the disk") : t("бракує", "short")).foregroundStyle(Theme.warning) } else { Text(t("вистачає", "enough")) }
        return lane(t("Пам’ять", "Memory"), note: note, value: t("\(Format.number(Format.gigabytes(second.asked))) з \(Format.size(machine.memory))", "\(Format.number(Format.gigabytes(second.asked))) of \(Format.size(machine.memory))")) {
            Curve(values: asked.map { $0 / top }, color: isShort ? Theme.warningFill : Theme.accent)
        }
    }

    private func lane(_ title: String, note: Text? = nil, value: String, @ViewBuilder plot: () -> some View) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(title).fontWeight(.semibold)
                note?.font(.system(size: 12)).foregroundStyle(Theme.quiet)
                Spacer(minLength: 0)
                Text(value).font(.system(size: 14, weight: .semibold))
            }
            .lineLimit(1)
            plot().frame(height: 34).accessibilityHidden(true)
        }
    }

    private func flow(_ title: String, _ up: (name: String, now: Double, values: [Double]), _ down: (name: String, now: Double, values: [Double])) -> some View {
        // Quiet lines stay quiet: a scale of a few kilobytes would turn noise into mountains.
        let top = max(1_000_000, up.values.max() ?? 0, down.values.max() ?? 0)
        func small(_ text: String) -> Text { Text(text).font(.system(size: 12)).foregroundStyle(Theme.quiet) }
        return VStack(spacing: 2) {
            Caption(title: title) {
                Text("\(small(up.name)) \(Text(Format.speed(up.now)).fontWeight(.semibold))\(small(", \(down.name)")) \(Text(Format.speed(down.now)).fontWeight(.semibold))")
            }
            VStack(spacing: 0) {
                Curve(values: up.values.map { $0 / top })
                Curve(values: down.values.map { $0 / top }).scaleEffect(y: -1)
            }
            .frame(height: 34).accessibilityHidden(true)
        }
    }
}

/// A line over its area, the newest second at the right edge.
private struct Curve: View {
    let values: [Double]
    var color = Theme.accent

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(TapeView.last)
            for mark in 0..<6 {
                let x = size.width * CGFloat(mark) / 6
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Theme.hair))
            }
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Theme.hair))
            guard values.count > 1 else { return }
            let start = size.width - step * CGFloat(values.count - 1), room = size.height - 2
            var line = Path()
            line.addLines(values.enumerated().map { CGPoint(x: start + step * CGFloat($0), y: size.height - 1 - room * min(1, max(0, $1))) })
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: start, y: size.height))
            context.fill(area, with: .color(color.opacity(0.16)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
    }
}

private struct Cursor: View {
    let back: Int

    var body: some View {
        GeometryReader { space in
            Color.primary.opacity(0.75).frame(width: 1)
                .offset(x: space.size.width * CGFloat(TapeView.last - back) / CGFloat(TapeView.last))
                .opacity(back > 0 ? 1 : 0)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct Ribbon: View {
    let runs: [History.Run]

    var body: some View {
        GeometryReader { space in
            let step = space.size.width / CGFloat(History.length)
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                    let width = max(1, step * CGFloat(run.seconds) - 2)
                    HStack(spacing: 5) {
                        if width > 16 { OwnerIcon(owner: run.owner, size: 16) }
                        if run.seconds >= 12 { Text(run.owner.name).font(.system(size: 12)).lineLimit(1) }
                    }
                    .padding(.horizontal, min(4, max(0, (width - 16) / 2)))
                    .frame(width: width, height: 24, alignment: .leading)
                    .background(Theme.faint).clipShape(.rect(cornerRadius: 6))
                    .accessibilityElement(children: .ignore).accessibilityLabel(t("\(run.owner.name), \(run.seconds) с", "\(run.owner.name), \(run.seconds) s"))
                }
            }
        }
        .frame(height: 24)
    }
}

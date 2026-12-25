import PulsCore
import SwiftUI

/// The chip itself: every core, the graphics, the memory and what spills out of it onto the disk.
struct ChipView: View {
    let history: History
    let leaders: [Owner]

    var body: some View {
        let second = history.last, uses = history.uses
        VStack(alignment: .leading, spacing: 11) {
            Text(about(second)).foregroundStyle(Theme.quiet)
            VStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .top, spacing: 14) {
                        cores(second)
                        graphics(second).frame(width: 118)
                    }
                    MemoryStrip(memory: second.memory, size: history.machine.memory)
                }
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
                .background(Theme.faint, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.hair) }
                .background { Pins() }
                .padding(.horizontal, 6)
                Spill(swap: second.memory.swap, size: history.machine.memory).padding(.horizontal, 19)
            }
            VStack(spacing: 0) {
                Theme.hair.frame(height: 1).padding(.bottom, 7)
                ForEach(leaders.prefix(3).filter { uses[$0] != nil }, id: \.self) { owner in
                    let use = uses[owner]!
                    HStack(spacing: 9) {
                        OwnerIcon(owner: owner)
                        Text(owner.name).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Format.percent(use.cpu)).frame(width: 56, alignment: .trailing)
                        Text(Format.size(use.memory)).frame(width: 66, alignment: .trailing)
                    }
                    .padding(.vertical, 4).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func about(_ second: Second) -> String {
        [history.machine.chip, second.temperature.map { Format.number($0) + "\u{00A0}°C" }, second.watts.map { Format.number($0) + t("\u{00A0}Вт", "\u{00A0}W") }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func cores(_ second: Second) -> some View {
        let machine = history.machine
        return VStack(alignment: .leading, spacing: 9) {
            CoreGroup(title: machine.efficient.isEmpty ? t("Ядра", "Cores") : t("Швидкі ядра", "Performance cores"), loads: loads(machine.fast, second), height: 66)
            if !machine.efficient.isEmpty { CoreGroup(title: t("Ощадні ядра", "Efficiency cores"), loads: loads(machine.efficient, second), height: 32) }
        }
    }

    private func loads(_ cores: [Int], _ second: Second) -> [CoreLoad] {
        cores.map { second.cores.indices.contains($0) ? second.cores[$0] : CoreLoad(programs: 0, system: 0) }
    }

    @ViewBuilder private func graphics(_ second: Second) -> some View {
        let gpu = second.gpu ?? 0, count = history.machine.gpuCores > 0 ? history.machine.gpuCores : 1, columns = count == 1 ? 1 : count > 10 ? 4 : 2
        VStack(alignment: .leading, spacing: 4) {
            Caption(title: t("Графіка", "Graphics")) { Text(Format.percent(gpu)).foregroundStyle(Theme.quiet) }.font(.system(size: 12))
            // macOS knows only the load of all of it, so the cells fill up one after another.
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<((count + columns - 1) / columns), id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            let cell = row * columns + column
                            if cell < count { Cell(filled: min(1, max(0, gpu * Double(count) - Double(cell)))) } else { Color.clear }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Cell: View {
    let filled: Double

    var body: some View {
        GeometryReader { space in Theme.accent.frame(width: space.size.width * filled).modifier(Glide(value: filled)) }
            .background(Theme.faint).clipShape(.rect(cornerRadius: 4))
    }
}

private struct CoreGroup: View {
    let title: String
    let loads: [CoreLoad]
    let height: CGFloat

    var body: some View {
        let average = loads.reduce(0) { $0 + $1.total } / Double(max(1, loads.count))
        // More than six do not fit in a row and still look like cores.
        let rows = loads.count > 6 ? 2 : 1, columns = max(1, (loads.count + rows - 1) / rows)
        VStack(alignment: .leading, spacing: 4) {
            Caption(title: title) { Text(Format.percent(average)).foregroundStyle(Theme.quiet) }.font(.system(size: 12))
            VStack(spacing: 5) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 5) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < loads.count { core(loads[index], (height - CGFloat(rows - 1) * 5) / CGFloat(rows)) } else { Color.clear }
                        }
                    }
                }
            }
            .frame(height: height)
        }
        .accessibilityElement(children: .combine)
    }

    private func core(_ load: CoreLoad, _ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Theme.accent.frame(height: height * min(1, load.programs))
            Theme.deep.frame(height: height * min(1, load.system))
        }
        .modifier(Glide(value: load))
        .frame(maxWidth: .infinity).frame(height: height)
        .background(Theme.faint).clipShape(.rect(cornerRadius: 5))
        .help(t("Програми \(Format.percent(load.programs)), система \(Format.percent(load.system))", "Programs \(Format.percent(load.programs)), system \(Format.percent(load.system))"))
    }
}

private struct MemoryStrip: View {
    let memory: Memory
    let size: Double

    var body: some View {
        let parts: [(name: String, bytes: Double, color: Color)] = [
            (t("система", "system"), memory.system, Theme.grey), (t("програми", "programs"), memory.programs, Theme.accent),
            (t("стиснуте", "compressed"), memory.compressed, Theme.deep), (t("кеш", "cache"), memory.cache, Theme.greyest),
        ]
        VStack(alignment: .leading, spacing: 4) {
            Caption(title: t("Пам’ять", "Memory")) { Text(Format.size(size)).foregroundStyle(Theme.quiet) }.font(.system(size: 12))
            GeometryReader { space in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.name) { $0.color.frame(width: max(0, space.size.width * $0.bytes / size - 2)) }
                }
                .modifier(Glide(value: memory))
            }
            .frame(height: 26).background(Theme.faint).clipShape(.rect(cornerRadius: 6))
            HStack(spacing: 0) {
                ForEach(parts, id: \.name) { part in
                    HStack(spacing: 4) {
                        part.color.frame(width: 7, height: 7).clipShape(.rect(cornerRadius: 2))
                        Text("\(part.name) \(Format.number(Format.gigabytes(part.bytes), digits: 1))")
                    }
                    .fixedSize()
                    if part.name != t("кеш", "cache") { Spacer(minLength: 2) }
                }
            }
            .font(.system(size: 10.5)).foregroundStyle(Theme.quiet).padding(.top, 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What did not fit on the chip. Both strips have the same scale.
private struct Spill: View {
    let swap: Double
    let size: Double

    var body: some View {
        let isDry = swap < 50_000_000
        VStack(spacing: 4) {
            GeometryReader { space in
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Theme.warningFill.frame(width: isDry ? 0 : space.size.width * min(1, swap / size))
                }
                .modifier(Glide(value: swap))
            }
            .frame(height: 26).background(Theme.faint).clipShape(.rect(cornerRadius: 6))
            Caption(title: t("Диск", "Disk")) {
                Text(isDry ? t("пам’ять уся на чипі", "all the memory is on the chip") : t("\(Format.size(swap)) пам’яті не вмістилося", "\(Format.size(swap)) of memory did not fit")).foregroundStyle(isDry ? Theme.quiet : Theme.warning)
            }
            .font(.system(size: 12))
        }
        .accessibilityElement(children: .combine)
    }
}

/// The legs of the chip.
private struct Pins: View {
    var body: some View {
        Canvas { context, size in
            for y in stride(from: 16.0, to: size.height - 18, by: 10) {
                for x in [0, size.width - 5] { context.fill(Path(CGRect(x: x, y: y, width: 5, height: 4)), with: .color(Theme.greyest)) }
            }
        }
        .padding(.horizontal, -5)
    }
}

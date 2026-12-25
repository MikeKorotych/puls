import PulsCore
import SwiftUI

/// A verdict first, then who takes how much of the Mac.
struct WhoView: View {
    /// A line of the table and a part of each bar.
    struct Part: Identifiable, Equatable {
        enum Kind: Hashable { case owner(Owner), rest }
        var id: Kind
        var use: Use

        var owner: Owner? { if case .owner(let owner) = id { owner } else { nil } }
        @MainActor var name: String { owner?.name ?? t("Решта програм", "Other programs") }
    }

    @ObservedObject var store: Store
    @State private var pointed: Part.Kind?
    @State private var opened: Part.Kind?

    var body: some View {
        let history = store.history, uses = history.uses, parts = parts(uses)
        let culprit = history.culprit.map(Part.Kind.owner), asked = history.last.asked
        VStack(alignment: .leading, spacing: 0) {
            VerdictView(history: history).padding(.bottom, 14)
            Caption(title: t("Процесор", "CPU")) { Text(Format.percent(history.busy)).foregroundStyle(Theme.quiet) }.padding(.bottom, 4)
            ShareBar(parts: parts, value: \.cpu, scale: 1, culprit: culprit, pointed: pointed).padding(.bottom, 11)
            MemoryBar(history: history, asked: asked, parts: parts, culprit: culprit, pointed: pointed).padding(.bottom, 9)
            table(parts, culprit).padding(.horizontal, -8)
            Vitals(second: history.last)
        }
    }

    private func parts(_ uses: [Owner: Use]) -> [Part] {
        let top = store.leaders.filter { uses[$0] != nil }
        var rest = Use()
        for (owner, use) in uses where owner != .macOS && !top.contains(owner) {
            rest.cpu += use.cpu
            rest.memory += use.memory
            rest.count += use.count
        }
        return top.map { Part(id: .owner($0), use: uses[$0]!) } + [Part(id: .owner(.macOS), use: uses[.macOS] ?? Use()), Part(id: .rest, use: rest)]
    }

    private func table(_ parts: [Part], _ culprit: Part.Kind?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Spacer()
                Text(t("процесор", "CPU")).frame(width: 56, alignment: .trailing)
                Text(t("пам’ять", "memory")).frame(width: 66, alignment: .trailing)
            }
            .font(.system(size: 11)).foregroundStyle(Theme.quiet).padding(.horizontal, 8).padding(.bottom, 2).accessibilityHidden(true)
            ForEach(parts) { part in
                PartRow(store: store, part: part, isCulprit: part.id == culprit, isPointed: pointed == part.id, isOpen: opened == part.id) {
                    opened = opened == part.id ? nil : part.id
                }
                .onHover { isOver in
                    if isOver { pointed = part.id } else if pointed == part.id { pointed = nil }
                }
            }
        }
        .onHover { store.isPointed = $0 }
    }
}

private struct VerdictView: View {
    let history: History

    var body: some View {
        let isCalm = history.verdict == .calm
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isCalm ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 18)).foregroundStyle(isCalm ? Theme.accent : Theme.warningFill).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(text).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch history.verdict {
        case .calm: t("Усе спокійно", "All calm")
        case .memory: t("Пам’яті бракує", "Short of memory")
        case .processor: t("Процесор зайнятий повністю", "The CPU is fully busy")
        case .both: t("Mac перевантажений", "The Mac is overloaded")
        }
    }

    private var text: String {
        let has = history.machine.memory, asked = history.last.asked
        switch history.verdict {
        case .calm: return t("Процесор зайнятий на \(Format.percent(history.busy)), пам’яті вистачає.", "The CPU is \(Format.percent(history.busy)) busy, and there is enough memory.")
        case .processor: return t("Найбільше бере \(history.culprit?.name ?? "macOS").", "\(history.culprit?.name ?? "macOS") takes the most.")
        case .memory, .both:
            // macOS can run short even when the sum fits: its own files and the graphics also need a place.
            guard asked > has else { return t("macOS стискає пам’ять і виносить її на диск, тому Mac гальмує.", "macOS compresses memory and moves it to the disk, so the Mac is slow.") }
            return t("Програми просять \(Format.size(asked)), а є \(Format.number(Format.gigabytes(has))). Решту macOS стискає й виносить на диск, тому Mac гальмує.", "Programs ask for \(Format.size(asked)), but the Mac has \(Format.number(Format.gigabytes(has))). macOS compresses the rest and moves it to the disk, so the Mac is slow.")
        }
    }
}

/// How the whole is divided. The parts stand in the order of the rows below.
private struct ShareBar: View {
    let parts: [WhoView.Part]
    let value: KeyPath<Use, Double>
    let scale: Double
    let culprit: WhoView.Part.Kind?
    let pointed: WhoView.Part.Kind?
    static let height: CGFloat = 34

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 2) {
                ForEach(parts.filter { $0.use[keyPath: value] / scale > 0.004 }) { part in
                    let width = max(1, space.size.width * part.use[keyPath: value] / scale - 2)
                    paint(part).frame(width: width)
                        .overlay { if width > 26, let owner = part.owner, owner.icon != nil { OwnerIcon(owner: owner) } }
                        .opacity(pointed == nil || pointed == part.id ? 1 : 0.32)
                }
            }
            .frame(width: space.size.width, alignment: .leading)
            .modifier(Glide(value: parts))
        }
        .frame(height: Self.height).background(Theme.faint).clipShape(.rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func paint(_ part: WhoView.Part) -> some View {
        if part.id == culprit { Theme.accent } else if part.owner == .macOS { Hatch() } else { part.owner == nil ? Theme.greyest : Theme.greyer }
    }
}

/// The system is not a program, so it does not look like one.
private struct Hatch: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.greyest))
            var lines = Path()
            for x in stride(from: -size.height, to: size.width + size.height, by: 8.5) {
                lines.move(to: CGPoint(x: x, y: size.height))
                lines.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.stroke(lines, with: .color(Theme.greyer), lineWidth: 3)
        }
    }
}

private struct MemoryBar: View {
    let history: History
    let asked: Double
    let parts: [WhoView.Part]
    let culprit: WhoView.Part.Kind?
    let pointed: WhoView.Part.Kind?

    var body: some View {
        let has = history.machine.memory, swap = history.last.memory.swap
        let scale = max(has, asked), isOver = asked > has, edge = has / scale
        VStack(alignment: .leading, spacing: 3) {
            Caption(title: t("Пам’ять", "Memory")) {
                Text(isOver ? t("просять \(Format.size(asked))", "\(Format.size(asked)) asked for") : t("\(Format.size(asked)) з \(Format.number(Format.gigabytes(has)))", "\(Format.size(asked)) of \(Format.number(Format.gigabytes(has)))")).foregroundStyle(Theme.quiet)
            }
            ShareBar(parts: parts, value: \.memory, scale: scale, culprit: culprit, pointed: pointed)
                .overlay {
                    if isOver {
                        GeometryReader { space in
                            Theme.warningFill.frame(width: 2.5).offset(x: space.size.width * edge - 1).modifier(Glide(value: edge))
                        }
                    }
                }
            if isOver {
                HStack(spacing: 4) {
                    Text(t("є \(Format.size(has)),", "\(Format.size(has)) in the Mac,")).foregroundStyle(Theme.quiet)
                    Text(swap > 50_000_000 ? t("\(Format.size(swap)) на диску", "\(Format.size(swap)) on the disk") : t("решту стиснуто", "the rest compressed")).foregroundStyle(Theme.warning)
                }
                .font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PartRow: View {
    @ObservedObject var store: Store
    let part: WhoView.Part
    let isCulprit: Bool
    let isPointed: Bool
    let isOpen: Bool
    let toggle: () -> Void

    private enum Quitting { case no, asked, sent }
    @State private var quitting = Quitting.no

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 9) {
                    OwnerIcon(owner: part.owner)
                    Text(part.name).fontWeight(isCulprit ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(Format.percent(part.use.cpu)).frame(width: 56, alignment: .trailing)
                    Text(Format.size(part.use.memory)).frame(width: 66, alignment: .trailing)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .accessibilityLabel(t("\(part.name): процесор \(Format.percent(part.use.cpu)), пам’ять \(Format.size(part.use.memory))", "\(part.name): CPU \(Format.percent(part.use.cpu)), memory \(Format.size(part.use.memory))"))
            .accessibilityHint(isOpen ? t("Згорнути", "Collapse") : t("Показати, з чого складається", "Show what it consists of"))
            if isOpen { details.font(.system(size: 12)).padding(.leading, 37).padding(.trailing, 8).padding(.bottom, 8).padding(.top, 1) }
        }
        .background(isPointed || isOpen ? Theme.faint : .clear, in: .rect(cornerRadius: 8))
        .onChange(of: isOpen) { quitting = .no }
    }

    @ViewBuilder private var details: some View {
        switch quitting {
        case .no:
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(about).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if let owner = part.owner, !store.running(owner).isEmpty || store.isDemo && owner != .macOS {
                    Button(t("Завершити…", "Quit…")) { quitting = .asked }.controlSize(.small)
                }
            }
        case .asked:
            // Asked here and not in an alert: an alert would close the panel.
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Завершити «\(part.name)»? Якщо є незбережене, програма спитає про нього сама.", "Quit “\(part.name)”? If there is unsaved work, the app itself will ask about it.")).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(t("Завершити", "Quit"), role: .destructive) {
                        part.owner.map(store.quit)
                        quitting = .sent
                    }
                    Button(t("Скасувати", "Cancel")) { quitting = .no }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .sent:
            Text(t("Попросив завершитися. Якщо рядок не зникає, програма чекає на вашу відповідь.", "Asked it to quit. If the row stays, the app is waiting for your answer."))
                .foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var about: String {
        let count = Format.processes(part.use.count)
        if part.owner == .macOS { return t("\(count) системи, саме ядро й те, що вже встигло закритися. Коли пам’яті бракує, ядро стискає її й переносить на диск.", "\(count) of the system, the kernel itself and whatever has already quit. When memory is short, the kernel compresses it and moves it to the disk.") }
        return count + (part.use.busiest.isEmpty ? "" : t(", найбільше \(part.use.busiest.joined(separator: " і "))", ", the busiest: \(part.use.busiest.joined(separator: " and "))"))
    }
}

private struct Vitals: View {
    let second: Second

    var body: some View {
        VStack(spacing: 10) {
            Theme.hair.frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                let items = items
                ForEach(items, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.value).fontWeight(.semibold)
                        Text(item.title).font(.system(size: 11)).foregroundStyle(Theme.quiet)
                    }
                    .fixedSize().accessibilityElement(children: .combine)
                    if item.title != items.last?.title { Spacer(minLength: 4) }
                }
            }
        }
        .padding(.top, 10)
    }

    private var items: [(title: String, value: String)] {
        [(t("графіка", "graphics"), second.gpu.map(Format.percent)), (t("диск", "disk"), Format.speed(second.read + second.written)), (t("мережа", "network"), Format.speed(second.received + second.sent)),
         (t("чип", "chip"), second.temperature.map { Format.number($0) + "\u{00A0}°C" }), (t("живлення", "power"), second.watts.map { Format.number($0) + t("\u{00A0}Вт", "\u{00A0}W") })]
            .compactMap { item in item.1.map { (item.0, $0) } }
    }
}

import PulsCore
import SwiftUI

/// A verdict first, then who takes how much of the Mac.
struct WhoView: View {
    /// A line of the table and a part of each bar.
    struct Part: Identifiable, Equatable {
        enum Kind: Hashable { case owner(Owner), rest }
        var id: Kind
        var use: Use
        /// Brought back a moment ago, so there are no numbers yet.
        var isOpening = false

        var owner: Owner? { if case .owner(let owner) = id { owner } else { nil } }
        @MainActor var name: String { owner?.name ?? t("Решта програм", "Other programs") }
        /// Services that the system itself runs do not listen to the user, and an app that is still opening cannot be asked yet.
        var canQuit: Bool { owner != nil && owner != .macOS && !use.isForeign && !isOpening }
    }

    @ObservedObject var store: Store
    @ObservedObject var hand: Hand
    @State private var pointed: Part.Kind?
    @State private var opened: Part.Kind?

    var body: some View {
        let history = store.history, parts = parts(history.uses(without: store.leaving))
        let culprit = history.culprit.map(Part.Kind.owner)
        // Over the edge an app is already out of the bars: this is how the Mac will be without it.
        let away = hand.load.flatMap { $0.isOut ? $0.part.owner : nil }
        let gone = away.map { store.leaving.union([$0]) } ?? store.leaving, stay = away == nil ? parts : self.parts(history.uses(without: gone))
        let busy = history.busy(without: gone), asked = history.asked(without: gone)
        VStack(alignment: .leading, spacing: 0) {
            VerdictView(history: history).padding(.bottom, 14)
            Caption(title: t("Процесор", "CPU")) { Text(Format.percent(busy)).foregroundStyle(Theme.quiet) }.padding(.bottom, 4)
            ShareBar(parts: stay, value: \.cpu, scale: 1, culprit: culprit, hand: hand, pointed: $pointed)
                .onHover { store.isPointed = $0 }.padding(.bottom, 11)
            MemoryBar(history: history, asked: asked, parts: stay, culprit: culprit, hand: hand, pointed: $pointed)
                .onHover { store.isPointed = $0 }.padding(.bottom, 9)
            table(parts, culprit).padding(.horizontal, -8)
            Unfold(store.farewell, gap: 8) { note in
                FarewellNote(farewell: note) { note.state == .stays ? store.show(note.owner) : store.bringBack(note.owner) }
            }
            Vitals(second: history.last)
        }
        .coordinateSpace(.named(Hand.space))
        // Brought back, its row is folded like any new one.
        .onChange(of: store.leaving) { if case .owner(let owner) = opened, store.leaving.contains(owner) { opened = nil } }
        .onDisappear { hand.cancel() }
    }

    private func parts(_ uses: [Owner: Use]) -> [Part] {
        let top = store.leaders.filter { uses[$0] != nil || store.opening.contains($0) }
        var rest = Use()
        for (owner, use) in uses where owner != .macOS && !top.contains(owner) {
            rest.cpu += use.cpu
            rest.memory += use.memory
            rest.count += use.count
        }
        return top.map { Part(id: .owner($0), use: uses[$0] ?? Use(), isOpening: store.opening.contains($0)) } + [Part(id: .owner(.macOS), use: uses[.macOS] ?? Use()), Part(id: .rest, use: rest)]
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
                PartRow(store: store, hand: hand, part: part, isCulprit: part.id == culprit, isPointed: pointed == part.id, isOpen: opened == part.id) {
                    opened = opened == part.id ? nil : part.id
                }
                .onHover { isOver in
                    if isOver { pointed = part.id } else if pointed == part.id { pointed = nil }
                }
            }
        }
        .onHover { store.isPointed = $0 }
        .modifier(Rows(shown: CGFloat(parts.count), count: parts.count))
        .modifier(Glide(value: parts.map(\.id)))
    }
}

/// A row that comes or goes changes the height at once, and the window would jump. Here the difference melts away together with the motion of the rows.
private struct Rows: ViewModifier, Animatable {
    var shown: CGFloat
    let count: Int
    nonisolated var animatableData: CGFloat {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View { content.padding(.bottom, (shown - CGFloat(count)) * PartRow.height) }
}

/// What has become of the app that was thrown out.
private struct FarewellNote: View {
    let farewell: Store.Farewell
    let show: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Group {
                switch farewell.state {
                case .asked: ProgressView().controlSize(.mini)
                case .gone: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                case .stays, .lost: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warningFill)
                }
            }
            .frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(text).foregroundStyle(Theme.quiet).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            if case .app = farewell.owner, farewell.state != .asked {
                Button(button, action: show).buttonStyle(CardButton())
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.plate, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }

    private var button: String {
        switch farewell.state {
        case .stays: t("Показати", "Show")
        case .lost: t("Ще раз", "Try again")
        default: t("Повернути", "Bring back")
        }
    }

    private var title: String {
        let name = t("«\(farewell.owner.name)»", farewell.owner.name), isMany = farewell.owner == .simulators
        if case .simulator = farewell.owner {
            return switch farewell.state {
            case .asked: t("Симулятор \(name) вимикається…", "The simulator with \(name) is shutting down…")
            case .gone: t("Симулятор \(name) вимкнено", "The simulator with \(name) is off")
            // Only an app can be brought back, so a simulator is never lost.
            case .stays, .lost: t("Симулятор \(name) ще вимикається", "The simulator with \(name) is still shutting down")
            }
        }
        return switch farewell.state {
        case .asked: isMany ? t("Симулятори вимикаються…", "The simulators are shutting down…") : t("\(name) закривається…", "\(name) is quitting…")
        case .gone: isMany ? t("Симулятори вимкнено", "The simulators are off") : t("\(name) закрито", "\(name) has quit")
        case .stays: isMany ? t("Симулятори ще вимикаються", "The simulators are still shutting down") : t("\(name) ще працює", "\(name) is still open")
        case .lost: t("\(name) не відкривається", "\(name) did not open")
        }
    }

    private var text: String {
        let size = Format.size(farewell.memory)
        return switch farewell.state {
        case .asked: t("займає \(size)", "it holds \(size)")
        case .gone: t("звільнилося \(size)", "\(size) freed")
        case .lost: t("можливо, її перенесли або видалили", "it may have been moved or deleted")
        case .stays: farewell.owner == .simulators ? t("займають \(size)", "they hold \(size)") : farewell.owner.isSimulated ? t("займає \(size)", "it holds \(size)") : t("можливо, питає про незбережене", "it may be asking about unsaved work")
        }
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
    @ObservedObject var hand: Hand
    @Binding var pointed: WhoView.Part.Kind?
    static let height: CGFloat = 34

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 2) {
                ForEach(parts.filter { $0.use[keyPath: value] / scale > 0.004 }) { part in
                    let width = max(1, space.size.width * part.use[keyPath: value] / scale - 2)
                    paint(part).frame(width: width)
                        .overlay { if width > 26, let owner = part.owner, owner.icon != nil { OwnerIcon(owner: owner) } }
                        .opacity(hand.load?.part.id == part.id ? 0.15 : pointed == nil || pointed == part.id ? 1 : 0.32)
                        .contentShape(.rect)
                        .onHover { isOver in
                            if isOver { pointed = part.id } else if pointed == part.id { pointed = nil }
                        }
                        .modifier(Grip(hand: hand, part: part, color: NSColor(color(part))))
                }
            }
            .frame(width: space.size.width, alignment: .leading)
            .modifier(Glide(value: parts))
        }
        .frame(height: Self.height).background(Theme.faint).clipShape(.rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func paint(_ part: WhoView.Part) -> some View {
        if part.id != culprit && part.owner == .macOS { Hatch() } else { color(part) }
    }

    private func color(_ part: WhoView.Part) -> Color {
        part.id == culprit ? Theme.warningFill : part.owner == nil || part.owner == .macOS ? Theme.greyest : Theme.greyer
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
    let hand: Hand
    @Binding var pointed: WhoView.Part.Kind?

    var body: some View {
        let has = history.machine.memory, swap = history.last.memory.swap
        let scale = max(has, asked), isOver = asked > has, edge = has / scale, wasOver = history.last.asked > has
        VStack(alignment: .leading, spacing: 3) {
            Caption(title: t("Пам’ять", "Memory")) {
                Text(isOver ? t("просять \(Format.size(asked))", "\(Format.size(asked)) asked for") : t("\(Format.size(asked)) з \(Format.number(Format.gigabytes(has)))", "\(Format.size(asked)) of \(Format.number(Format.gigabytes(has)))")).foregroundStyle(Theme.quiet)
            }
            ShareBar(parts: parts, value: \.memory, scale: scale, culprit: culprit, hand: hand, pointed: $pointed)
                .overlay {
                    if isOver {
                        GeometryReader { space in
                            Theme.tick.frame(width: 2).offset(x: space.size.width * edge - 1).modifier(Glide(value: edge))
                        }
                    }
                }
            // The line stays while an app is held outside, so that nothing under it moves.
            if isOver || wasOver {
                HStack(spacing: 4) {
                    if isOver {
                        Text(t("є \(Format.size(has)),", "\(Format.size(has)) in the Mac,")).foregroundStyle(Theme.quiet)
                        Text(swap > 50_000_000 ? t("\(Format.size(swap)) на диску", "\(Format.size(swap)) on the disk") : t("решту стиснуто", "the rest compressed")).foregroundStyle(Theme.warning)
                    } else {
                        Text(t("усе вміщується", "it all fits")).foregroundStyle(Theme.accent)
                    }
                }
                .font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PartRow: View {
    @ObservedObject var store: Store
    @ObservedObject var hand: Hand
    let part: WhoView.Part
    let isCulprit: Bool
    let isPointed: Bool
    let isOpen: Bool
    let toggle: () -> Void
    static let height: CGFloat = 28

    @State private var isAsking = false

    var body: some View {
        // Thrown out, it goes from the list as faint as it was in the hand.
        let isTaken = hand.load?.part.id == part.id || part.owner.map(store.leaving.contains) == true
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 9) {
                    OwnerIcon(owner: part.owner).opacity(isTaken ? 0 : part.isOpening ? 0.5 : 1)
                    Text(part.name).fontWeight(isCulprit ? .semibold : .regular).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if part.owner == .simulators, !isOpen, let idle = store.longestIdle { ForgottenMark(idle: idle) }
                    Spacer(minLength: 0)
                    if part.isOpening {
                        Text(t("відкривається…", "opening…")).foregroundStyle(Theme.quiet)
                    } else {
                        Text(Format.percent(part.use.cpu)).frame(width: 56, alignment: .trailing)
                        Text(Format.size(part.use.memory)).frame(width: 66, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 8).frame(height: Self.height)
                .contentShape(.rect).opacity(isTaken ? 0.4 : 1)
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .modifier(Grip(hand: hand, part: part) { CGRect(x: $0.minX + 8, y: $0.midY - 10, width: 20, height: 20) })
            .accessibilityLabel(part.isOpening ? t("\(part.name) відкривається", "\(part.name) is opening") : t("\(part.name): процесор \(Format.percent(part.use.cpu)), пам’ять \(Format.size(part.use.memory))", "\(part.name): CPU \(Format.percent(part.use.cpu)), memory \(Format.size(part.use.memory))"))
            .accessibilityHint(isOpen ? t("Згорнути", "Collapse") : t("Показати, з чого складається", "Show what it consists of"))
            Unfold(isOpen ? part.id : nil, gap: 0) { _ in
                VStack(spacing: 0) {
                    if part.owner == .simulators { SimulatorList(store: store, hand: hand) }
                    details.font(.system(size: 12)).padding(.leading, 37).padding(.trailing, 8).padding(.bottom, 8).padding(.top, 1)
                }
            }
        }
        .background(isPointed || isOpen ? Theme.faint : .clear, in: .rect(cornerRadius: 8))
        .onChange(of: isOpen) { isAsking = false }
    }

    @ViewBuilder private var details: some View {
        if isAsking, let owner = part.owner {
            // Asked here and not in an alert: an alert would close the panel.
            VStack(alignment: .leading, spacing: 6) {
                Text(question(owner)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(owner == .simulators ? t("Вимкнути", "Shut down") : t("Завершити", "Quit"), role: .destructive) { store.throwOut(owner, use: part.use) }
                    Button(t("Скасувати", "Cancel")) { isAsking = false }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(about).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    if part.canQuit { Button(part.owner != .simulators ? t("Завершити…", "Quit…") : isOnlyOne ? t("Вимкнути…", "Shut down…") : t("Вимкнути всі…", "Shut down all…")) { isAsking = true }.controlSize(.small) }
                }
                if part.canQuit, part.owner != .simulators { Text(t("Або витягніть за край панелі й відпустіть.", "Or drag it off the panel and let go.")).foregroundStyle(Theme.quiet) }
            }
        }
    }

    private var isOnlyOne: Bool { store.simulatorsOn.count == 1 }

    private func question(_ owner: Owner) -> String {
        switch owner {
        case .simulators: isOnlyOne ? t("Вимкнути цей симулятор?", "Shut down this simulator?") : t("Вимкнути всі симулятори?", "Shut down all the simulators?")
        case .tool: t("Завершити «\(part.name)»? Це команда без вікна, про незбережене вона не спитає.", "Quit “\(part.name)”? It is a command without a window, so it will not ask about unsaved work.")
        default: t("Завершити «\(part.name)»? Якщо є незбережене, програма спитає про нього сама.", "Quit “\(part.name)”? If there is unsaved work, the app itself will ask about it.")
        }
    }

    private var about: String {
        let count = Format.processes(part.use.count)
        if part.isOpening { return t("Ще відкривається, тому чисел поки немає.", "Still opening, so there are no numbers yet.") }
        if part.owner == .simulators {
            return isOnlyOne ? t("Або витягніть його за край панелі.", "Or drag it off the panel.") : t("Витягніть один за край панелі, і вимкнеться лише він.", "Drag one off the panel, and only that one shuts down.")
        }
        if part.owner == .macOS { return t("\(count) системи, саме ядро й те, що вже встигло закритися. Коли пам’яті бракує, ядро стискає її й переносить на диск.", "\(count) of the system, the kernel itself and whatever has already quit. When memory is short, the kernel compresses it and moves it to the disk.") }
        if part.owner != nil, part.use.isForeign { return t("\(count), їх запустила система, тож звідси їх не закрити.", "\(count), run by the system, so they cannot be quit from here.") }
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

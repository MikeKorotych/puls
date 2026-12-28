import PulsCore
import SwiftUI

/// Under the row of the simulators, each of them: whose app is in it and how long nobody has needed it.
struct SimulatorList: View {
    @ObservedObject var store: Store
    let hand: Hand

    var body: some View {
        VStack(spacing: 0) {
            ForEach(store.simulatorsOn) { simulator in
                if let use = store.history.use(ofSimulator: simulator.id) { SimulatorRow(store: store, hand: hand, simulator: simulator, use: use) }
            }
        }
        .padding(.bottom, 4)
    }
}

private struct SimulatorRow: View {
    @ObservedObject var store: Store
    @ObservedObject var hand: Hand
    let simulator: Simulator
    let use: Use
    @State private var isPointed = false
    @State private var isAsking = false

    var body: some View {
        let owner = Owner.simulator(id: simulator.id), part = WhoView.Part(id: .owner(owner), use: use), isTaken = hand.load?.part.id == part.id || store.leaving.contains(owner)
        VStack(alignment: .leading, spacing: 0) {
            Button { isAsking.toggle() } label: {
                HStack(alignment: .top, spacing: 9) {
                    OwnerIcon(owner: owner).opacity(isTaken ? 0 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 9) {
                            Text(part.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(Format.percent(use.cpu)).frame(width: 56, alignment: .trailing)
                            Text(Format.size(use.memory)).frame(width: 66, alignment: .trailing)
                        }
                        Text(about).font(.system(size: 11)).foregroundStyle(isForgotten ? Theme.warning : Theme.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 37).padding(.trailing, 8).padding(.vertical, 5)
                .contentShape(.rect).opacity(isTaken ? 0.4 : 1)
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .modifier(Grip(hand: hand, part: part) { CGRect(x: $0.minX + 37, y: $0.minY + 5, width: 20, height: 20) })
            .accessibilityElement(children: .combine)
            .accessibilityHint(t("Вимкнути", "Shut down"))
            if isAsking {
                HStack {
                    Text(t("Вимкнути цей симулятор?", "Shut down this simulator?")).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("Вимкнути", "Shut down"), role: .destructive) { store.throwOut(owner, use: use) }
                    Button(t("Скасувати", "Cancel")) { isAsking = false }
                }
                .font(.system(size: 12)).controlSize(.small).padding(.leading, 66).padding(.trailing, 8).padding(.bottom, 7)
            }
        }
        .background(isPointed || isAsking ? Theme.faint : .clear, in: .rect(cornerRadius: 8))
        .onHover { isPointed = $0 }
    }

    private var idle: TimeInterval { simulator.idle(at: .now) }
    private var isForgotten: Bool { idle >= Simulator.patience }

    private var about: String {
        let device = simulator.app == nil ? t("без програм", "no apps") : simulator.isAppOpen ? simulator.device : t("\(simulator.device), програму закрито", "\(simulator.device), the app is closed")
        if isForgotten { return t("\(device), без команд уже \(Format.duration(idle))", "\(device), no commands for \(Format.duration(idle))") }
        return idle < 60 ? t("\(device), команда щойно", "\(device), a command just now") : t("\(device), остання команда \(Format.duration(idle)) тому", "\(device), last command \(Format.duration(idle)) ago")
    }
}

/// On the closed row: one of the simulators was probably forgotten.
struct ForgottenMark: View {
    let idle: TimeInterval

    var body: some View {
        let time = Format.duration(idle, parts: 1)
        Label(time, systemImage: "moon.zzz.fill").labelStyle(.titleAndIcon)
            .font(.system(size: 11)).imageScale(.small).foregroundStyle(Theme.warning).lineLimit(1).fixedSize()
            .help(t("Один із симуляторів уже \(time) без команд", "One of the simulators has had no commands for \(time)"))
            .accessibilityLabel(t("один без команд уже \(time)", "one without commands for \(time)"))
    }
}

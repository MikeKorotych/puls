import PulsCore
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 384

    @ObservedObject var store: Store

    var body: some View {
        // No spacing here: the card of an update brings its own, and it has to fold together with it.
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(store: store)
            UpdateCard(updater: store.updater)
            Group {
                if store.history.seconds.isEmpty {
                    ProgressView(t("Рахую першу секунду…", "Counting the first second…")).controlSize(.small).frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    switch store.look {
                    case .who: WhoView(store: store, hand: store.hand)
                    case .tape: TapeView(history: store.history)
                    case .chip: ChipView(history: store.history, leaders: store.leaders)
                    }
                }
            }
            .padding(.top, 13)
        }
        .font(.system(size: 13)).monospacedDigit()
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: Self.width)
        .onAppear {
            store.appeared()
            // Whoever opens the panel sees a new version now and not within the hour.
            store.updater.lookIfDue(after: 60)
        }
        .onDisappear { store.disappeared() }
    }
}

private struct PanelHeader: View {
    @ObservedObject var store: Store
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            Segments(t("Вигляд", "View"), selection: $store.look, of: Look.allCases) { $0.title }
            Spacer(minLength: 0)
            Button { openURL(Project.url) } label: {
                Image(systemName: "gearshape").hidden().overlay { Image(nsImage: Project.mark).resizable().scaledToFit() }
            }
            .buttonStyle(.glass).buttonBorderShape(.circle).help(t("Код на GitHub. Сподобалося – поставте зірочку", "Code on GitHub. If you like the app, leave a star"))
            .accessibilityElement(children: .ignore).accessibilityLabel(t("Пульс на GitHub", "Puls on GitHub")).accessibilityAddTraits(.isButton)
            .accessibilityAction { openURL(Project.url) }
            Menu(t("Меню", "Menu"), systemImage: "gearshape") { menu }
                .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.glass).buttonBorderShape(.circle).menuIndicator(.hidden).fixedSize()
                // A menu with only a picture for a label is missing from the accessibility tree.
                .accessibilityRepresentation { Menu(t("Меню", "Menu")) { menu } }
        }
        .focusEffectDisabled()
    }

    @ViewBuilder private var menu: some View {
        Button(t("Налаштування…", "Settings…")) { openSettings() }.keyboardShortcut(",")
        Button(t("Відкрити «Моніторинг системи»", "Open Activity Monitor")) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { NSWorkspace.shared.open(url) }
        }
        Divider()
        Button(t("Вийти", "Quit")) { NSApp.terminate(nil) }
    }
}

/// Widths and heights glide to the next second instead of jumping.
struct Glide<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var isStill

    func body(content: Content) -> some View { content.animation(isStill ? nil : .easeOut(duration: 0.35), value: value) }
}

/// A title on the left, a number on the right.
struct Caption<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 0)
            trailing
        }
        .lineLimit(1)
    }
}

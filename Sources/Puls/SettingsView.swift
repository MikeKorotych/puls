import PulsCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store

    var body: some View {
        Form {
            Section {
                BarStyles(store: store)
            } header: { Text(t("Значок у рядку меню", "Menu bar icon")) } footer: {
                Text(t("""
                Коли Mac бракує пам’яті або процесора, значок жовтіє. Пам’ять понад 100 означає, що програми просять більше, ніж є. \
                Якщо macOS сховала значок під «≪», перетягніть його ближче до годинника, тримаючи ⌘, або виберіть вужчий.
                """, """
                When the Mac is short of memory or CPU, the icon turns amber. Memory above 100 means that programs ask for more than there is. \
                If macOS hid the icon under “≪”, drag it closer to the clock while holding ⌘, or choose a narrower one.
                """))
            }
            Section {
                Picker(t("Мова", "Language"), selection: $store.language) {
                    Text(t("Як у системі", "Same as the system") + " (\(Language.ofSystem.name))").tag(Language?.none)
                    Divider()
                    ForEach(Language.allCases) { Text($0.name).tag(Optional($0)) }
                }
                Toggle(t("Запускати при вході в систему", "Open at login"), isOn: Binding(get: { store.launchAtLogin }, set: { _ in store.toggleLaunchAtLogin() }))
            }
            Section {
                UpdateSettings(updater: store.updater)
                LabeledContent(t("Код", "Code")) { Link("github.com/MikeKorotych/puls", destination: Project.url).foregroundStyle(Theme.accent) }
            }
        }
        .formStyle(.grouped).toggleStyle(.green(.switch)).controlSize(.regular)
        // Everything fits, so there is nothing to scroll.
        .scrollIndicators(.never).frame(width: 500).fixedSize(horizontal: false, vertical: true)
        .modifier(OutlineAfterTab())
        // The pictures are live, like the panel.
        .onAppear { store.appeared() }.onDisappear { store.disappeared() }
    }
}

/// Every look of the icon as it is right now, on a piece of a menu bar.
private struct BarStyles: View {
    @ObservedObject var store: Store
    /// What macOS leaves on the sides of every icon.
    private static let sides: CGFloat = 16

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) { ForEach([BarStyle.row, .numbers]) { tile($0) } }
            HStack(spacing: 10) { ForEach([BarStyle.cores, .line, .level]) { tile($0) } }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityLabel(t("Значок", "Icon"))
    }

    private func tile(_ style: BarStyle) -> some View {
        let image = store.sample(style), isChosen = store.barStyle == style
        return Button { store.barStyle = style } label: {
            VStack(spacing: 7) {
                Image(nsImage: image).frame(maxWidth: .infinity).frame(height: 40)
                    .background(isChosen ? Theme.accent.opacity(0.24) : Theme.plate, in: .rect(cornerRadius: 9))
                HStack(spacing: 4) {
                    if isChosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).imageScale(.small) }
                    Text(style.title).fontWeight(isChosen ? .semibold : .regular)
                    Text(t("\(Int(image.size.width + Self.sides)) пт", "\(Int(image.size.width + Self.sides)) pt")).monospacedDigit().foregroundStyle(Theme.quiet)
                }
                .font(.callout).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// With the keyboard navigation of macOS on, the first control is outlined as soon as the window opens, as if it stood
/// out for a reason. So the outline waits for Tab, as in browsers.
private struct OutlineAfterTab: ViewModifier {
    @State private var isOutlined = false
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content.focusEffectDisabled(!isOutlined)
            .onAppear {
                isOutlined = false
                monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.specialKey == .tab || event.specialKey == .backTab { isOutlined = true }
                    return event
                }
            }
            .onDisappear {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
            }
    }
}

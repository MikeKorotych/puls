import PulsCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store
    /// What macOS leaves on the sides of every icon.
    private static let sides: CGFloat = 16

    var body: some View {
        Form {
            Section {
                Picker(t("Значок", "Icon"), selection: $store.barStyle) {
                    ForEach(BarStyle.allCases) { style in
                        let image = store.sample(style)
                        HStack(spacing: 10) {
                            Text(style.title)
                            Spacer()
                            Image(nsImage: image)
                            Text(t("\(Int(image.size.width + Self.sides)) пт", "\(Int(image.size.width + Self.sides)) pt")).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                        .tag(style)
                    }
                }
                .pickerStyle(.inline).labelsHidden()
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
                LabeledContent(t("Версія", "Version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                LabeledContent(t("Код", "Code")) { Link("github.com/MikeKorotych/puls", destination: Project.url) }
            }
        }
        .formStyle(.grouped).toggleStyle(.checkbox)
        .frame(width: 480, height: 520)
        // The pictures are live, like the panel.
        .onAppear { store.appeared() }.onDisappear { store.disappeared() }
    }
}

import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store
    /// What macOS leaves on the sides of every icon.
    private static let sides: CGFloat = 16

    var body: some View {
        Form {
            Section {
                Picker("Значок", selection: $store.barStyle) {
                    ForEach(BarStyle.allCases) { style in
                        let image = store.sample(style)
                        HStack(spacing: 10) {
                            Text(style.title)
                            Spacer()
                            Image(nsImage: image)
                            Text("\(Int(image.size.width + Self.sides)) пт").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                        .tag(style)
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Значок у рядку меню") } footer: {
                Text("""
                Коли Mac бракує пам’яті або процесора, значок жовтіє. Пам’ять понад 100 означає, що програми просять більше, ніж є. \
                Якщо macOS сховала значок під «≪», перетягніть його ближче до годинника, тримаючи ⌘, або виберіть вужчий.
                """)
            }
            Section {
                Toggle("Запускати при вході в систему", isOn: Binding(get: { store.launchAtLogin }, set: { _ in store.toggleLaunchAtLogin() }))
            }
            Section {
                LabeledContent("Версія", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                LabeledContent("Код") { Link("github.com/MikeKorotych/puls", destination: Project.url) }
            }
        }
        .formStyle(.grouped).toggleStyle(.checkbox)
        .frame(width: 480, height: 480)
        // The pictures are live, like the panel.
        .onAppear { store.appeared() }.onDisappear { store.disappeared() }
    }
}

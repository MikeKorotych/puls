import PulsCore
import SwiftUI

struct PulsApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store).id(store.language)
        } label: {
            MenuBarLabel(store: store, updater: store.updater)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store).id(store.language).modifier(InTheDock()).preferredColorScheme(Self.scheme)
        }

        // SwiftUI cannot open the panel of the menu bar item, so this is the same one in a window, for screenshots:
        // `--panel [--demo [calm|work|peak]] [--still] [--light]`.
        Window(t("Пульс", "Puls"), id: "panel") {
            PanelView(store: store).id(store.language).modifier(InTheDock()).preferredColorScheme(Self.scheme)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
    }

    private static let scheme: ColorScheme? = CommandLine.arguments.contains("--light") ? .light : nil
}

private struct MenuBarLabel: View {
    @ObservedObject var store: Store
    @ObservedObject var updater: Updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let image = StatusImage.marked(store.barImage, hasNews: updater.isOffered)
        Image(nsImage: image)
            .accessibilityLabel(image.accessibilityDescription ?? t("Пульс", "Puls"))
            .onAppear {
                store.notifier.openPanel = {
                    updater.offer()
                    openWindow(id: "panel")
                }
                if CommandLine.arguments.contains("--panel") { openWindow(id: "panel") }
                if CommandLine.arguments.contains("--settings") { openSettings() }
            }
    }
}

/// While a real window is open the app is in the Dock and in ⌘Tab, so that the window can be found again.
private struct InTheDock: ViewModifier {
    func body(content: Content) -> some View {
        content.onAppear { Dock.enter() }.onDisappear { Dock.leave() }
    }
}

@MainActor
private enum Dock {
    private static var windows = 0

    static func enter() {
        windows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    static func leave() {
        windows = max(0, windows - 1)
        if windows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}

import AppKit
import PulsCore
import UserNotifications

/// The only message of the app: a new version is out. macOS asks for the permission when there is something to tell.
@MainActor
final class Notifier: NSObject {
    /// What a click on the message does. A click may also start the app, and then it waits until there is something to do.
    var openPanel: (() -> Void)? {
        didSet {
            if isClicked { openPanel?() }
            isClicked = false
        }
    }
    private var isClicked = false

    /// Started from the build folder without its bundle, the app has no notifications, and asking for them crashes it.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    override init() {
        super.init()
        center?.delegate = self
    }

    func deliver(_ release: Release) async {
        guard let center else { return }
        if await center.notificationSettings().authorizationStatus == .notDetermined { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
        let content = UNMutableNotificationContent()
        content.title = t("Вийшов «Пульс» \(release.version)", "Puls \(release.version) is out")
        content.body = release.news.first ?? t("Натисніть, щоб оновити.", "Click to update.")
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
    }
}

extension Notifier: @preconcurrency UNUserNotificationCenterDelegate {
    /// Without this nothing is shown while the settings are open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if let openPanel { openPanel() } else { isClicked = true }
    }
}

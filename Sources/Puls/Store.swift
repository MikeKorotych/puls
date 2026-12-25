import AppKit
import PulsCore
import ServiceManagement
import SwiftUI

/// Three ways to look at the same second.
enum Look: String, CaseIterable, Identifiable {
    case who, tape, chip

    var id: Self { self }
    var title: String {
        switch self {
        case .who: t("Хто", "Who")
        case .tape: t("Стрічка", "Timeline")
        case .chip: t("Чип", "Chip")
        }
    }
}

@MainActor
final class Store: ObservableObject {
    /// What the open panel shows. While it is closed nothing changes here, so nothing is drawn.
    @Published private(set) var history: History
    /// Rows that change places every second can be neither read nor clicked, so the order lives for ten.
    @Published private(set) var leaders: [Owner] = []
    @Published private(set) var barImage = NSImage()
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var look: Look { didSet { defaults.set(look.rawValue, forKey: "look") } }
    @Published var barStyle: BarStyle {
        didSet {
            defaults.set(barStyle.rawValue, forKey: "barStyle")
            drawBar()
        }
    }
    /// `nil` follows the Mac.
    @Published var language = Language.choice {
        didSet {
            Language.choice = language
            drawBar()
        }
    }
    /// The pointer is over the rows: they must not run away from it.
    var isPointed = false

    let isDemo: Bool
    private let defaults = UserDefaults.standard
    private let sampler = Sampler()
    private var demo: Demo?
    private var demoTimer: Timer?
    private var newest: History
    private var windows = 0
    private var age = 0

    init() {
        demo = Demo(arguments: CommandLine.arguments)
        isDemo = demo != nil
        look = UserDefaults.standard.string(forKey: "look").flatMap(Look.init) ?? .who
        barStyle = UserDefaults.standard.string(forKey: "barStyle").flatMap(BarStyle.init) ?? .numbers
        newest = History(machine: demo == nil ? Sampler.machine : Demo.machine)
        history = newest
        if let demo {
            for _ in 0..<History.length { newest.add(demo.next()) }
            history = newest
            leaders = newest.leaders(5)
            drawBar()
            guard !CommandLine.arguments.contains("--still") else { return }
            demoTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.nextOfDemo() }
            }
        } else {
            drawBar()
            sampler.start { [weak self] second, isFresh in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(second, isFresh: isFresh) } }
            }
            launchAtLoginOnce()
        }
    }

    private func nextOfDemo() { demo.map { take($0.next(), isFresh: true) } }

    private func take(_ second: Second, isFresh: Bool) {
        if !isFresh { newest.forget() }
        newest.add(second)
        age += 1
        // An average of ten seconds does not need a new picture every second, and macOS spends more on it than all the counting takes.
        if age % 3 == 0 { drawBar() }
        guard windows > 0 else { return }
        if age % 10 == 0 && !isPointed || leaders.isEmpty { leaders = newest.leaders(5) }
        history = newest
    }

    func appeared() {
        windows += 1
        guard windows == 1 else { return }
        sampler.setWatched(true)
        isPointed = false
        // The panel still has the picture from the last time: nothing may glide from there to now.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            leaders = newest.leaders(5)
            history = newest
        }
    }

    func disappeared() {
        windows = max(0, windows - 1)
        if windows == 0 { sampler.setWatched(false) }
    }

    private func drawBar() {
        let image = StatusImage.make(newest, style: barStyle)
        if image !== barImage { barImage = image }
    }

    /// The same picture in another style, for the settings.
    func sample(_ style: BarStyle) -> NSImage { StatusImage.make(history, style: style) }

    // MARK: Quitting an app

    func running(_ owner: Owner) -> [NSRunningApplication] {
        guard case .app = owner else { return [] }
        // By the process and not by the bundle: for Safari the two paths differ. Helpers quit along with their app.
        return NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy != .prohibited && app.processIdentifier != getpid() && Owner(pid: app.processIdentifier) == owner
        }
    }

    /// The same as ⌘Q: the app may still ask what to do with unsaved work.
    func quit(_ owner: Owner) {
        guard !isDemo else { return }
        running(owner).forEach { $0.terminate() }
    }

    // MARK: Starting with the Mac

    func toggleLaunchAtLogin() {
        guard !isDemo else { return launchAtLogin.toggle() }
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Only the installed copy, and only the first time.
    private func launchAtLoginOnce() {
        let key = "didSetLaunchAtLogin"
        guard Bundle.main.bundlePath.contains("/Applications/"), !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        try? SMAppService.mainApp.register()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

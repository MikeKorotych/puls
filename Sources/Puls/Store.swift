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
    /// Asked to quit and out of sight until it is known how that has ended.
    @Published private(set) var leaving: Set<Owner> = []
    @Published private(set) var farewell: Farewell?
    /// Brought back and not counted yet.
    @Published private(set) var opening: Set<Owner> = []
    /// The last ones brought back. An app that has just been opened takes little, and without this it would be lost among the others.
    private var returned: [Owner] = []
    @Published private var simulators: [Simulator] = []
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
    let hand = Hand()
    let notifier = Notifier()
    let updater: Updater
    private let defaults = UserDefaults.standard
    private let sampler = Sampler()
    private var demo: Demo?
    private var demoTimer: Timer?
    private var newest: History
    private var windows = 0
    private var age = 0
    /// Everyone that has been asked to quit. Asked once more, the wait begins anew.
    private var waits: [Owner: Task<Void, Never>] = [:]
    private let reader = Simulators()
    private var isReading = false

    init() {
        demo = Demo(arguments: CommandLine.arguments)
        isDemo = demo != nil
        updater = Updater(notifier: notifier)
        look = UserDefaults.standard.string(forKey: "look").flatMap(Look.init) ?? .who
        barStyle = Self.firstBarStyle()
        newest = History(machine: demo == nil ? Sampler.machine : Demo.machine)
        history = newest
        hand.onThrow = { [weak self] in self?.throwOut($0, use: $1) }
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

    /// A row for whoever installs the app now. Those who had it before keep the narrow icon: macOS hides a wide one when the bar is full.
    private static func firstBarStyle() -> BarStyle {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: "barStyle").flatMap(BarStyle.init) { return saved }
        let style: BarStyle = defaults.bool(forKey: "didSetLaunchAtLogin") ? .numbers : .row
        defaults.set(style.rawValue, forKey: "barStyle")
        return style
    }

    private func nextOfDemo() { demo.map { take($0.next(), isFresh: true) } }

    private func take(_ second: Second, isFresh: Bool) {
        if !isFresh { newest.forget() }
        newest.add(second)
        age += 1
        // An average of ten seconds does not need a new picture every second, and macOS spends more on it than all the counting takes.
        // While the panel is closed and there is nothing to compare it with, one percent more or less can wait longer.
        if age % 3 == 0 { drawBar(isExact: windows > 0 || age % 15 == 0) }
        guard windows > 0 else { return }
        if age % 10 == 0 && !isPointed && hand.load == nil || leaders.isEmpty { leaders = listed }
        history = newest
        if age % 10 == 0 || Set(simulators.map(\.id)) != Set(newest.last.simulators.keys) { lookAtSimulators() }
    }

    // MARK: The simulators

    /// The oldest first, without those that are being shut down.
    var simulatorsOn: [Simulator] { simulators.filter { !leaving.contains(.simulator(id: $0.id)) } }

    /// For how long the most forgotten of them has not been needed.
    var longestIdle: TimeInterval? { simulatorsOn.map { $0.idle(at: .now) }.max().flatMap { $0 >= Simulator.patience ? $0 : nil } }

    private func lookAtSimulators() {
        guard !isReading, !simulators.isEmpty || !newest.last.simulators.isEmpty else { return }
        isReading = true
        Task {
            let found = if let demo { demo.simulators } else { await reader.read() }
            isReading = false
            for simulator in found { Owner.simulators[simulator.id] = simulator }
            if simulators != found { simulators = found }
        }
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
            leaders = listed
            history = newest
        }
        lookAtSimulators()
    }

    func disappeared() {
        windows = max(0, windows - 1)
        guard windows == 0 else { return }
        sampler.setWatched(false)
        if farewell?.state != .asked { farewell = nil }
    }

    /// Who has a row of its own now.
    private var listed: [Owner] { newest.leaders(5, without: leaving, keeping: returned) }

    private func drawBar(isExact: Bool = true) {
        let image = StatusImage.make(newest, style: barStyle, isExact: isExact)
        if image !== barImage { barImage = image }
    }

    /// The same picture in another style, for the settings.
    func sample(_ style: BarStyle) -> NSImage { StatusImage.make(history, style: style) }

    // MARK: Quitting an app

    /// How it goes with the app that was asked to quit last. `lost` could not be brought back.
    struct Farewell: Equatable {
        enum State { case asked, gone, stays, lost }
        let owner: Owner
        /// What it held when it was asked.
        let memory: Double
        var state = State.asked
    }

    /// Its row goes at once and comes back if the app has not quit.
    func throwOut(_ owner: Owner, use: Use) {
        guard owner != .macOS, !leaving.contains(owner) else { return }
        guard isDemo || Owner(pid: getpid()) != owner else {
            // This very app: let it fall and break first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { NSApp.terminate(nil) }
            return
        }
        change {
            leaving.insert(owner)
            opening.remove(owner)
            returned.removeAll { $0 == owner }
            farewell = Farewell(owner: owner, memory: use.memory)
        }
        waits[owner]?.cancel()
        waits[owner] = Task {
            let processes = isDemo ? await demoQuit(owner) : await Quitting.ask(owner)
            let start = ContinuousClock.now, patience = Duration.seconds(owner.isSimulated ? 45 : 10)
            while processes.contains(where: Owner.isRunning) {
                let passed = ContinuousClock.now - start
                if passed > patience, leaving.contains(owner) {
                    change {
                        leaving.remove(owner)
                        say(.stays, of: owner)
                    }
                }
                guard passed < .seconds(180), await Self.pause(.milliseconds(300)) else { return }
            }
            guard !Task.isCancelled else { return }
            change { say(.gone, of: owner) }
            // The averages have to forget it first.
            guard await Self.pause(.seconds(History.span)) else { return }
            leaving.remove(owner)
            if farewell?.owner == owner, farewell?.state == .gone { farewell = nil }
        }
    }

    /// False when it is not waited for any more.
    private static func pause(_ time: Duration) async -> Bool { (try? await Task.sleep(for: time)) != nil }

    /// Waiting for an answer about unsaved work: it has to be seen.
    func show(_ owner: Owner) {
        waits[owner]?.cancel()
        change {
            leaving.remove(owner)
            farewell = nil
        }
        guard !isDemo else { return }
        Task { await Quitting.show(owner, inFront: true) }
    }

    /// Thrown out by mistake. Its row is back at once, and the app opens behind the others so that the panel stays.
    func bringBack(_ owner: Owner) {
        waits[owner]?.cancel()
        change {
            leaving.remove(owner)
            opening.insert(owner)
            returned = (returned.filter { $0 != owner } + [owner]).suffix(3)
            farewell = nil
        }
        waits[owner] = Task {
            let isOpen = isDemo ? demoOpen(owner) : await Quitting.show(owner, inFront: false), start = ContinuousClock.now
            var isCounted = false
            // The apps are counted every two seconds. What is known right now may still be from before it has quit.
            while isOpen, !isCounted, ContinuousClock.now - start < .seconds(15) {
                guard await Self.pause(.seconds(2.5)) else { return }
                isCounted = newest.last.apps[owner] != nil
            }
            guard !Task.isCancelled else { return }
            change {
                opening.remove(owner)
                if !isCounted, farewell == nil { farewell = Farewell(owner: owner, memory: 0, state: .lost) }
            }
        }
    }

    private func say(_ state: Farewell.State, of owner: Owner) {
        if farewell?.owner == owner { farewell?.state = state }
    }

    /// The rows close up and the next app takes the free place.
    private func change(_ body: () -> Void) {
        withAnimation(Theme.unfolding) {
            body()
            leaders = listed
        }
    }

    /// Nothing real is quit on the invented Mac. One of its apps does not want to go.
    private func demoQuit(_ owner: Owner) async -> [pid_t] {
        try? await Task.sleep(for: .seconds(1.4))
        if case .app(let path) = owner, path.hasSuffix("Mail.app") { return [getpid()] }
        demo?.quit(owner)
        return []
    }

    private func demoOpen(_ owner: Owner) -> Bool {
        demo?.bringBack(owner)
        return true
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

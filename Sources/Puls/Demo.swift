import Foundation
import PulsCore

/// An invented Mac for screenshots: nobody has to see what really runs on yours. `--demo [calm|work|peak]`
final class Demo {
    enum Scene: String { case calm, work, peak }

    static let machine = Machine(chip: "M2", memory: 16 * 1_073_741_824, fast: [4, 5, 6, 7], efficient: [0, 1, 2, 3], gpuCores: 10)

    private let scene: Scene
    private var time = 0
    private var seed: UInt64 = 7
    private var gone: Set<Owner> = [], back: Set<Owner> = []
    private let start = Date.now

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--demo") else { return nil }
        scene = arguments.dropFirst(flag + 1).first.flatMap(Scene.init) ?? .work
    }

    /// One is at work, the other was forgotten.
    var simulators: [Simulator] {
        guard scene == .peak else { return [] }
        return [Simulator(id: "1", device: "iPad Air", app: "/System/Applications/Books.app", isAppOpen: true, asked: start.addingTimeInterval(-7860)),
                Simulator(id: "2", device: "iPhone 17 Pro", app: "/System/Applications/Weather.app", isAppOpen: true, asked: start.addingTimeInterval(-130))]
            .filter { !gone.contains(.simulator(id: $0.id)) && !gone.contains(.simulators) }
    }

    func quit(_ owner: Owner) { gone.insert(owner) }
    func bringBack(_ owner: Owner) {
        gone.remove(owner)
        back.insert(owner)
    }

    private func random() -> Double {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(seed >> 33) / Double(UInt64(1) << 31)
    }

    private func wave(_ period: Double, _ shift: Double = 0) -> Double { 0.5 + 0.5 * sin((Double(time) + shift) * 2 * .pi / period) }

    func next() -> Second {
        time += 1
        let giga = 1_073_741_824.0
        let level = switch scene { case .calm: 0.10; case .work: 0.42; case .peak: 0.95 }
        // Now and then something is compiled.
        let burst = scene == .work && time % 34 > 20 ? 0.35 : 0
        var second = Second()
        second.cores = (0..<8).map { core in
            let share = min(1, max(0.02, (level + burst) * (core < 4 ? 1.1 : 0.85) + (random() - 0.5) * (scene == .peak ? 0.08 : 0.22)))
            return CoreLoad(programs: share * 0.76, system: share * 0.24)
        }
        second.gpu = scene == .calm ? 0.04 + random() * 0.05 : 0.22 + wave(19) * 0.25 + random() * 0.05
        let busy = second.busy
        func app(_ name: String, _ cpu: Double, _ memory: Double, _ count: Int, _ busiest: [String]) {
            second.apps[.app(path: name)] = Use(cpu: busy * cpu, memory: memory * giga, count: count, busiest: busiest)
        }
        let size = switch scene { case .calm: 0.55; case .work: 0.95; case .peak: 1.6 }
        let isCompiling = burst > 0 || scene == .peak
        app("/Applications/Xcode.app", isCompiling ? 0.46 : 0.12, 3.9 * size, 41, ["swift-frontend", "SourceKitService"])
        app("/Applications/Safari.app", isCompiling ? 0.16 : 0.52, 4.6 * size, 38, ["Safari Web Content", "Safari Graphics"])
        if scene == .peak {
            second.simulators = ["1": Use(cpu: busy * 0.02, memory: 1.6 * giga, count: 96), "2": Use(cpu: busy * 0.11, memory: 2.3 * giga, count: 104)]
            second.apps[.simulators] = Use(cpu: busy * 0.14, memory: 4.1 * giga, count: 209, busiest: ["backboardd", "SpringBoard"])
        } else {
            app("/System/Applications/Photos.app", 0.09, 1.7 * size, 6, ["Photos", "photolibraryd"])
        }
        app("/System/Applications/Music.app", 0.06, 0.6 * size, 3, ["Music"])
        app("/System/Applications/Mail.app", 0.03, 0.9 * size, 5, ["Mail"])
        app("/System/Applications/Notes.app", 0.02, 0.4 * size, 2, ["Notes"])
        app("/System/Applications/Messages.app", 0.01, 0.3 * size, 2, ["Messages"])
        second.apps[.macOS] = Use(cpu: busy * 0.12, memory: 2.1 * giga, count: 512)
        // Whoever has quit gives back what it took.
        var lost = second.apps.filter { gone.contains($0.key) }.values.reduce(0) { $0 + $1.cpu } / busy
        for case .simulator(let id) in gone {
            guard let use = second.simulators.removeValue(forKey: id), !gone.contains(.simulators) else { continue }
            lost += use.cpu / busy
            second.apps[.simulators]!.cpu -= use.cpu
            second.apps[.simulators]!.memory -= use.memory
        }
        if gone.contains(.simulators) { second.simulators = [:] }
        for owner in gone { second.apps[owner] = nil }
        // Just opened, an app takes much less than after a day of work.
        for owner in back {
            guard let use = second.apps[owner] else { continue }
            second.apps[owner]!.memory *= 0.1
            second.apps[owner]!.cpu *= 0.1
            lost += use.cpu * 0.9 / busy
        }
        for core in second.cores.indices {
            second.cores[core].programs *= 1 - lost
            second.cores[core].system *= 1 - lost
        }
        let isShort = scene == .peak && second.asked > Self.machine.memory
        second.memory = Memory(system: (isShort ? 2.9 : 2.3) * giga, programs: (isShort ? 5.4 : 6.3 * size) * giga, compressed: (isShort ? 5.9 : 1.1) * giga,
                               cache: (isShort ? 1.4 : 4.2) * giga, swap: isShort ? 7.3 * giga : 0, isShort: isShort)
        let quiet = scene == .calm ? 0.05 : 1.0
        second.read = quiet * (4e6 + pow(wave(23), 6) * 180e6 + random() * 6e6)
        second.written = quiet * (2e6 + pow(wave(17, 5), 6) * 90e6 + random() * 4e6)
        second.received = quiet * (3e5 + pow(wave(29, 11), 4) * 6e6 + random() * 4e5)
        second.sent = quiet * (1e5 + pow(wave(13), 4) * 7e5 + random() * 1e5)
        second.temperature = 44 + busy * 46
        second.watts = 6 + busy * 24
        return second
    }
}

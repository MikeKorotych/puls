import Foundation
import PulsCore

/// An invented Mac for screenshots: nobody has to see what really runs on yours. `--demo [calm|work|peak]`
final class Demo {
    enum Scene: String { case calm, work, peak }

    static let machine = Machine(chip: "M2", memory: 16 * 1_073_741_824, fast: [4, 5, 6, 7], efficient: [0, 1, 2, 3], gpuCores: 10)

    private let scene: Scene
    private var time = 0
    private var seed: UInt64 = 7

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--demo") else { return nil }
        scene = arguments.dropFirst(flag + 1).first.flatMap(Scene.init) ?? .work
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
        app("/System/Applications/Photos.app", 0.09, 1.7 * size, 6, ["Photos", "photolibraryd"])
        app("/System/Applications/Music.app", 0.06, 0.6 * size, 3, ["Music"])
        app("/System/Applications/Mail.app", 0.03, 0.9 * size, 5, ["Mail"])
        app("/System/Applications/Notes.app", 0.02, 0.4 * size, 2, ["Notes"])
        app("/System/Applications/Messages.app", 0.01, 0.3 * size, 2, ["Messages"])
        second.apps[.macOS] = Use(cpu: busy * 0.12, memory: 2.1 * giga, count: 512)
        let isShort = scene == .peak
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

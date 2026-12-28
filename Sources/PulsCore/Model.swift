import Foundation

/// How busy one core was during a second, from 0 to 1.
public struct CoreLoad: Equatable, Sendable {
    public var programs: Double
    public var system: Double
    public var total: Double { min(1, programs + system) }

    public init(programs: Double, system: Double) {
        self.programs = programs
        self.system = system
    }
}

/// Bytes, as macOS counts them.
public struct Memory: Equatable, Sendable {
    public var system = 0.0
    public var programs = 0.0
    public var compressed = 0.0
    public var cache = 0.0
    /// What did not fit and lies on the disk.
    public var swap = 0.0
    /// macOS itself says that memory is short.
    public var isShort = false

    public init(system: Double = 0, programs: Double = 0, compressed: Double = 0, cache: Double = 0, swap: Double = 0, isShort: Bool = false) {
        self.system = system
        self.programs = programs
        self.compressed = compressed
        self.cache = cache
        self.swap = swap
        self.isShort = isShort
    }
}

/// What one app takes together with everything that it has started.
public struct Use: Equatable, Sendable {
    /// A share of the whole processor, from 0 to 1.
    public var cpu: Double
    /// Bytes the app has asked for, wherever they are now: in memory, compressed or on the disk.
    public var memory: Double
    public var count: Int
    /// How many of them somebody else runs, mostly the system. Only the user's own can be asked to quit.
    public var foreign = 0
    /// Names of its busiest processes, the busiest first.
    public var busiest: [String]

    public init(cpu: Double = 0, memory: Double = 0, count: Int = 0, busiest: [String] = []) {
        self.cpu = cpu
        self.memory = memory
        self.count = count
        self.busiest = busiest
    }

    public var isForeign: Bool { count > 0 && foreign >= count }
}

/// Everything known about one second. `nil` means that this Mac does not report it.
public struct Second: Equatable, Sendable {
    public var cores: [CoreLoad] = []
    public var gpu: Double?
    public var memory = Memory()
    /// Bytes a second.
    public var read = 0.0, written = 0.0, received = 0.0, sent = 0.0
    public var temperature: Double?
    public var watts: Double?
    public var apps: [Owner: Use] = [:]
    /// Every simulator by the identifier of its device. All of them together are one of the apps.
    public var simulators: [String: Use] = [:]

    public init() {}

    func use(of owner: Owner) -> Use? { if case .simulator(let id) = owner { simulators[id] } else { apps[owner] } }

    public var busy: Double { cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.total } / Double(cores.count) }
    public var asked: Double { apps.values.reduce(0) { $0 + $1.memory } }
}

/// What does not change while the Mac is on.
public struct Machine: Equatable, Sendable {
    public var chip: String
    public var memory: Double
    /// Places of the fast and of the efficient cores in `Second.cores`.
    public var fast: [Int]
    public var efficient: [Int]
    public var gpuCores: Int

    public init(chip: String, memory: Double, fast: [Int], efficient: [Int], gpuCores: Int) {
        self.chip = chip
        self.memory = memory
        self.fast = fast
        self.efficient = efficient
        self.gpuCores = gpuCores
    }
}

import Foundation

/// The last minute, a value for every second, the newest at the end.
public struct History: Equatable, Sendable {
    public static let length = 60
    /// Single seconds jump too much to be read, so the apps and the verdict are averages.
    public static let span = 10

    public var machine: Machine
    public private(set) var seconds: [Second] = []
    /// How many seconds have already left the minute.
    private var gone = 0

    public init(machine: Machine, seconds: [Second] = []) {
        self.machine = machine
        self.seconds = seconds.suffix(Self.length)
    }

    public var last: Second { seconds.last ?? Second() }

    public mutating func add(_ second: Second) {
        seconds.append(second)
        if seconds.count > Self.length {
            gone += seconds.count - Self.length
            seconds.removeFirst(seconds.count - Self.length)
        }
    }

    /// After sleep the old minute is not the last one any more.
    public mutating func forget() { seconds = [] }

    private var recent: ArraySlice<Second> { seconds.suffix(Self.span) }

    public var busy: Double { recent.isEmpty ? 0 : recent.reduce(0) { $0 + $1.busy } / Double(recent.count) }

    /// Processor averaged over the span, everything else as it is now.
    public var uses: [Owner: Use] {
        var uses = last.apps
        for owner in uses.keys { uses[owner]!.cpu = recent.reduce(0) { $0 + ($1.apps[owner]?.cpu ?? 0) } / Double(max(1, recent.count)) }
        // What no process of the user answers for: the kernel, the services of macOS and what has quit in the meantime.
        uses[.macOS, default: Use()].cpu += max(0, busy - uses.values.reduce(0) { $0 + $1.cpu })
        return uses
    }

    /// The apps that take the most of the processor and the memory together.
    public func leaders(_ count: Int) -> [Owner] {
        let uses = uses
        func weight(_ use: Use) -> Double { use.memory / max(1, machine.memory) + use.cpu }
        return uses.filter { $0.key != .macOS }.sorted { (weight($0.value), "\($0.key)") > (weight($1.value), "\($1.key)") }.prefix(count).map(\.key)
    }

    // MARK: The verdict

    public enum Verdict: Equatable, Sendable { case calm, memory, processor, both }

    public var verdict: Verdict {
        // One second of warning is not yet a state of the Mac.
        let isShort = recent.count { $0.memory.isShort } * 2 > recent.count
        return switch (isShort, busy >= 0.88) {
        case (true, true): .both
        case (true, false): .memory
        case (false, true): .processor
        case (false, false): .calm
        }
    }

    /// Whom to look at first. `.macOS` when the system itself is the busiest.
    public var culprit: Owner? {
        switch verdict {
        case .calm: nil
        case .memory, .both: last.apps.filter { $0.key != .macOS }.max { $0.value.memory < $1.value.memory }?.key
        case .processor: uses.max { $0.value.cpu < $1.value.cpu }?.key
        }
    }

    // MARK: Who was the busiest

    public struct Run: Equatable, Sendable {
        public var owner: Owner
        public var seconds: Int
    }

    public static func leader(of second: Second) -> Owner {
        var uses = second.apps
        uses[.macOS, default: Use()].cpu += max(0, second.busy - uses.values.reduce(0) { $0 + $1.cpu })
        return uses.max { ($0.value.cpu, "\($0.key)") < ($1.value.cpu, "\($1.key)") }?.key ?? .macOS
    }

    /// Four seconds vote together, otherwise the ribbon is confetti. The groups keep their borders while the minute moves.
    public var runs: [Run] {
        var runs: [Run] = [], start = 0
        while start < seconds.count {
            let end = min(seconds.count, start + 4 - (gone + start) % 4)
            let votes = Dictionary(grouping: seconds[start..<end].map(Self.leader)) { $0 }.mapValues(\.count)
            let winner = votes.max { ($0.value, "\($0.key)") < ($1.value, "\($1.key)") }!.key
            if runs.last?.owner == winner { runs[runs.count - 1].seconds += end - start } else { runs.append(Run(owner: winner, seconds: end - start)) }
            start = end
        }
        return runs
    }
}

import Darwin
import Foundation

/// Reads all the counters once a second. Everything runs on one queue, away from the interface.
public final class Sampler: @unchecked Sendable {
    public static let machine = Meters.machine()

    private let queue = DispatchQueue(label: "puls.sampler", qos: .utility)
    private let processes = Processes()
    private lazy var thermometer = Thermometer()
    private var timer: DispatchSourceTimer?
    private var isWatched = false
    private var turn = 0
    private var last: (time: UInt64, ticks: [[UInt32]], disk: (read: Double, written: Double), network: (received: Double, sent: Double))?
    private var apps: [Owner: Use] = [:]
    private var temperature: Double?, watts: Double?

    public init() {}

    /// `isFresh` is false for the first second after a pause: what was before it is no longer the last minute.
    public func start(_ report: @escaping @Sendable (_ second: Second, _ isFresh: Bool) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            if let (second, isFresh) = self?.read() { report(second, isFresh) }
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() { timer?.cancel() }

    /// Somebody looks at the numbers: apps are counted and the sensors are read more often.
    public func setWatched(_ isWatched: Bool) {
        queue.async { [self] in
            self.isWatched = isWatched
            turn = 0
        }
    }

    private func read() -> (Second, Bool)? {
        // This clock goes on while the Mac sleeps.
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), ticks = Meters.ticks(), disk = Meters.disk(), network = Meters.network()
        let old = last
        last = (now, ticks, disk, network)
        guard let old else {
            apps = processes.read(cores: ticks.count, othersEvery: 0)
            return nil
        }
        let passed = Double(now - old.time) / 1e9
        guard passed > 0.2 else { return nil }
        if isWatched || turn % 5 == 0 {
            temperature = thermometer?.read()
            watts = Meters.watts()
        }
        if turn % (isWatched ? 2 : 5) == 0 { apps = processes.read(cores: ticks.count, othersEvery: isWatched ? 15 : 60) }
        turn += 1
        var second = Second()
        second.cores = Meters.loads(from: old.ticks, to: ticks)
        second.gpu = Meters.gpu()
        second.memory = Meters.memory()
        // A disk that was taken out takes its bytes along.
        second.read = max(0, disk.read - old.disk.read) / passed
        second.written = max(0, disk.written - old.disk.written) / passed
        second.received = max(0, network.received - old.network.received) / passed
        second.sent = max(0, network.sent - old.network.sent) / passed
        second.temperature = temperature
        second.watts = watts
        second.apps = apps
        second.simulators = processes.simulators
        return (second, passed < 6)
    }
}

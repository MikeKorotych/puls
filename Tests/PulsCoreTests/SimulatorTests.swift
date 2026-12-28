import Foundation
import Testing
@testable import PulsCore

private let giga = 1_073_741_824.0

@Suite(.inUkrainian) struct SimulatorTests {
    private let one = "AAAAAAAA-0000-0000-0000-000000000001", two = "AAAAAAAA-0000-0000-0000-000000000002"

    @Test func theLogTellsWhoWasNeededLast() throws {
        let line = "Mac CoreSimulatorService[1441] <Debug>: Received request for device"
        let log = Data("""
        Dec 28 21:25:19 \(line) \(one) from peer simctl[1]: device_boot
        Dec 28 21:40:05 \(line) \(two) from peer xcodebuild[2]: device_getenv
        Dec 28 22:10:43 \(line) \(one) from peer simctl[3]: device_bootstrap_lookup
        Dec 28 22:12:00 \(line) \(one) from peer CoreDeviceService[4]: device_bootstrap_lookup
        Dec 28 22:14:00 Mac simctl[5] <Debug>: Adding device iPhone 17 (\(two), iOS 27.2, Shutdown)

        """.utf8)
        let first = try #require(Simulators.request(to: one, in: log)), second = try #require(Simulators.request(to: two, in: log))
        #expect(Calendar.current.dateComponents([.hour, .minute, .second], from: first) == DateComponents(hour: 22, minute: 10, second: 43))
        #expect(first.timeIntervalSince(second) == 30 * 60 + 38)
        #expect(Simulators.request(to: "nobody", in: log) == nil)
    }

    /// CoreSimulator starts a new log every two hours. What came after the last look and before that is in the old one.
    @Test func aNewLogDoesNotHideTheLastRequest() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "puls-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appending(path: "CoreSimulator.log"), before = folder.appending(path: "CoreSimulator.prev.log")
        func line(_ time: String, _ id: String) -> String { "Dec 28 \(time) Mac CoreSimulatorService[1] <Debug>: Received request for device \(id) from peer simctl[1]: device_boot\n" }
        func minute(_ date: Date?) -> Int? { date.map { Calendar.current.component(.minute, from: $0) } }
        let simulators = Simulators(logs: folder), devices = [one: Date.distantPast, two: .distantPast]

        try (line("21:01:00", one) + line("21:02:00", two)).write(to: log, atomically: false, encoding: .utf8)
        var asked = await simulators.lastRequests(to: devices)
        #expect(minute(asked[one]) == 1 && minute(asked[two]) == 2)

        let end = try FileHandle(forWritingTo: log)
        try end.seekToEnd()
        try end.write(contentsOf: Data(line("21:30:00", one).utf8))
        try end.close()
        try FileManager.default.moveItem(at: log, to: before)
        // Longer than the old one was, so the length alone does not give it away.
        try (String(repeating: "Dec 28 21:40:00 Mac nothing\n", count: 40) + line("21:45:00", two)).write(to: log, atomically: false, encoding: .utf8)
        asked = await simulators.lastRequests(to: devices)
        #expect(minute(asked[one]) == 30 && minute(asked[two]) == 45)
    }

    @Test func theLogDoesNotWriteTheYear() throws {
        let calendar = Calendar(identifier: .gregorian)
        let january = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2)))
        let date = try #require(Simulators.date(Data("Dec 31 23:59:58 Mac".utf8), now: january))
        #expect(calendar.component(.year, from: date) == 2026)
        #expect(Simulators.date(Data("  udid = 1".utf8)) == nil)
    }

    @Test func onlyTheAppItselfCounts() {
        let place = "/Users/someone/Library/Developer/CoreSimulator/Devices/\(one)/data/Containers/Bundle/Application/1"
        #expect(Simulators.app(in: place + "/Shop.app/Shop")?.id == one)
        #expect(Simulators.app(in: place + "/Shop.app/Shop")?.app == place + "/Shop.app")
        #expect(Simulators.app(in: place + "/Shop.app/PlugIns/Widget.appex/Widget") == nil)
        #expect(Simulators.app(in: place + "/ShopUITests-Runner.app/ShopUITests-Runner") == nil)
        #expect(Simulators.app(in: "/Applications/Shop.app/Contents/MacOS/Shop") == nil)
    }

    @Test func oneThrownOutLeavesTheOthers() {
        var second = Second()
        second.cores = [CoreLoad(programs: 0.8, system: 0)]
        second.apps = [.simulators: Use(cpu: 0.5, memory: 5 * giga, count: 300)]
        second.simulators = [one: Use(cpu: 0.1, memory: giga, count: 100), two: Use(cpu: 0.3, memory: 3 * giga, count: 150)]
        let history = History(machine: Machine(chip: "M0", memory: 16 * giga, fast: [0], efficient: [], gpuCores: 8), seconds: Array(repeating: second, count: 10))
        let left = history.uses(without: [.simulator(id: two)])[.simulators]
        #expect(abs((left?.cpu ?? 0) - 0.2) < 1e-9 && left?.memory == 2 * giga && left?.count == 150)
        #expect(abs(history.busy(without: [.simulator(id: two)]) - 0.5) < 1e-9)
        #expect(history.asked(without: [.simulator(id: two)]) == 2 * giga)
        // Taken away together, they are not taken away twice.
        #expect(abs(history.busy(without: [.simulators, .simulator(id: two)]) - 0.3) < 1e-9)
        #expect(history.asked(without: [.simulators, .simulator(id: two)]) == 0)
        #expect(history.use(ofSimulator: "nobody") == nil)
    }

    @Test func argumentsOfThisProcess() { #expect(Processes.arguments(getpid()).first == CommandLine.arguments.first) }

    @Test(arguments: [(20, "1 хв"), (754, "12 хв"), (7800, "2 год 10 хв"), (7200, "2 год"), (93_600, "1 д 2 год")] as [(Double, String)])
    func durations(_ seconds: Double, _ text: String) { #expect(Format.duration(seconds).replacing("\u{00A0}", with: " ") == text) }
}

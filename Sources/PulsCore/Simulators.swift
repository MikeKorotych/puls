import Foundation

/// A simulator that is switched on.
public struct Simulator: Identifiable, Equatable, Sendable {
    public let id: String
    /// "iPhone 17 Pro".
    public var device: String
    /// The app that was started in it last or, when nothing is open there, installed last.
    public var app: String?
    public var isAppOpen: Bool
    /// When a tool has last asked it for something: to start an app, to make a screenshot, to run a test.
    public var asked: Date

    public init(id: String, device: String, app: String?, isAppOpen: Bool, asked: Date) {
        self.id = id
        self.device = device
        self.app = app
        self.isAppOpen = isAppOpen
        self.asked = asked
    }

    /// Nobody has needed it for so long that it was probably forgotten.
    public static let patience: TimeInterval = 30 * 60

    public func idle(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(asked)) }
}

/// Finds the simulators that are on, and in the log of CoreSimulator when each was needed last.
public actor Simulators {
    private let logs: URL
    private var asked: [String: Date] = [:]
    /// Which log was read last, and how much of it.
    private var seen: (id: UInt64, size: UInt64) = (0, 0)

    public init(logs: URL = .homeDirectory.appending(path: "Library/Logs/CoreSimulator")) { self.logs = logs }

    /// The first process of a device and the folder in which the device lives.
    static func device(of pid: pid_t) -> URL? {
        let end = "/data/var/run/launchd_bootstrap.plist"
        return Processes.arguments(pid).first { $0.hasSuffix(end) }.map { URL(filePath: String($0.dropLast(end.count))) }
    }

    /// The first process and the folder of every simulator that is on, or of one of them.
    public static func on(_ id: String? = nil) -> [(pid: pid_t, folder: URL)] {
        Owner.simulators.processes(named: "launchd_sim").compactMap { pid in
            guard let folder = device(of: pid), id == nil || folder.lastPathComponent == id else { return nil }
            return (pid, folder)
        }
    }

    public func read() -> [Simulator] {
        var folders: [(folder: URL, started: Date)] = [], open: [String: (started: Date, app: String)] = [:]
        for pid in Processes.list() {
            let path = Processes.path(pid)
            if path.hasSuffix("/launchd_sim") {
                if let folder = Self.device(of: pid) { folders.append((folder, Processes.started(pid))) }
            } else if let (id, app) = Self.app(in: path) {
                let started = Processes.started(pid)
                if open[id].map({ $0.started < started }) ?? true { open[id] = (started, app) }
            }
        }
        let asked = lastRequests(to: Dictionary(folders.map { ($0.folder.lastPathComponent, $0.started) }) { max($0, $1) })
        return folders.sorted { $0.started < $1.started }.map { folder, started in
            let id = folder.lastPathComponent, open = open[id]
            let about = NSDictionary(contentsOf: folder.appending(path: "device.plist"))
            return Simulator(id: id, device: about?["name"] as? String ?? "iOS", app: open?.app ?? Self.newest(in: folder), isAppOpen: open != nil,
                             asked: [started, open?.started, asked[id]].compactMap { $0 }.max()!)
        }
    }

    /// The device and the bundle, when it is the main process of an installed app. The apps that only press the buttons for a test do not count.
    static func app(in path: String) -> (id: String, app: String)? {
        guard let middle = path.range(of: "/data/Containers/Bundle/Application/"), let end = path.range(of: ".app/", range: middle.upperBound..<path.endIndex) else { return nil }
        let app = String(path[..<end.lowerBound]) + ".app"
        guard !path[end.upperBound...].contains("/"), !app.hasSuffix("-Runner.app") else { return nil }
        return ((String(path[..<middle.lowerBound]) as NSString).lastPathComponent, app)
    }

    private static func newest(in folder: URL) -> String? {
        let files = FileManager.default, places = folder.appending(path: "data/Containers/Bundle/Application")
        let apps = ((try? files.contentsOfDirectory(at: places, includingPropertiesForKeys: nil)) ?? []).flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
        func date(_ app: URL) -> Date { (try? app.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return apps.filter { $0.pathExtension == "app" && !$0.lastPathComponent.hasSuffix("-Runner.app") }.max { date($0) < date($1) }?.path
    }

    // MARK: The log

    /// CoreSimulator starts a new log every two hours and keeps the one before.
    private struct Log {
        let file: FileHandle
        let id, size: UInt64

        init?(_ place: URL) {
            var about = stat()
            guard let file = try? FileHandle(forReadingFrom: place), fstat(file.fileDescriptor, &about) == 0 else { return nil }
            (self.file, id, size) = (file, UInt64(about.st_ino), UInt64(max(0, about.st_size)))
        }
    }

    /// `devices` with the time when each was switched on: nothing before that matters.
    func lastRequests(to devices: [String: Date]) -> [String: Date] {
        asked = asked.filter { devices[$0.key] != nil }
        guard !devices.isEmpty, let log = Log(logs.appending(path: "CoreSimulator.log")) else { return asked }
        let isNew = log.id != seen.id || log.size < seen.size
        let known = devices.filter { asked[$0.key] != nil }, new = devices.filter { asked[$0.key] == nil }
        var found = Self.requests(to: known, in: log, from: isNew ? 0 : seen.size)
        found.merge(Self.requests(to: new, in: log, from: 0)) { max($0, $1) }
        // The log before has all about a new device and, for the others, what was written after the last look.
        let missing = devices.filter { found[$0.key] == nil && (isNew || asked[$0.key] == nil) }
        if !missing.isEmpty, let before = Log(logs.appending(path: "CoreSimulator.prev.log")) {
            let new = missing.filter { asked[$0.key] == nil }, known = missing.filter { asked[$0.key] != nil }
            found.merge(Self.requests(to: new, in: before, from: 0)) { max($0, $1) }
            found.merge(Self.requests(to: known, in: before, from: before.id == seen.id ? min(seen.size, before.size) : 0)) { max($0, $1) }
        }
        asked.merge(found) { max($0, $1) }
        for id in devices.keys where asked[id] == nil { asked[id] = devices[id] }
        seen = (log.id, log.size)
        return asked
    }

    /// From the end of the file to its beginning, as the newest lines are the ones needed. The file may have tens of megabytes.
    private static func requests(to devices: [String: Date], in log: Log, from start: UInt64) -> [String: Date] {
        let step: UInt64 = 1 << 20, overlap: UInt64 = 400
        var found: [String: Date] = [:], end = log.size
        while end > start, found.count < devices.count {
            let begin = end - start > step ? end - step : start
            guard (try? log.file.seek(toOffset: begin)) != nil, let part = try? log.file.read(upToCount: Int(end - begin)), !part.isEmpty else { break }
            for (id, _) in devices where found[id] == nil { found[id] = request(to: id, in: part) }
            if let first = part.firstIndex(of: 10).flatMap({ date(part[($0 + 1)...]) }), devices.allSatisfy({ found[$0.key] != nil || first < $0.value }) { break }
            end = begin > start ? begin + overlap : start
        }
        return found
    }

    /// The last line in which a tool asks the device for something. The service of Xcode asks by itself, so it does not count.
    static func request(to id: String, in log: Data) -> Date? {
        let mark = Data("Received request for device \(id) from peer ".utf8)
        var end = log.endIndex
        while let place = log.range(of: mark, options: .backwards, in: log.startIndex..<end) {
            if !log[place.upperBound...].starts(with: Data("CoreDeviceService".utf8)) {
                return date(log[(log[..<place.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? log.startIndex)...])
            }
            end = place.lowerBound
        }
        return nil
    }

    /// "Dec 28 22:37:07", and the year is not written.
    static func date(_ line: Data, now: Date = .now) -> Date? {
        let words = String(decoding: line.prefix(15), as: UTF8.self).split(separator: " ")
        guard words.count == 3, let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].firstIndex(of: String(words[0])), let day = Int(words[1]) else { return nil }
        let clock = words[2].split(separator: ":").compactMap { Int($0) }, calendar = Calendar(identifier: .gregorian)
        guard clock.count == 3 else { return nil }
        var parts = DateComponents(year: calendar.component(.year, from: now), month: month + 1, day: day, hour: clock[0], minute: clock[1], second: clock[2])
        guard let date = calendar.date(from: parts), date > now.addingTimeInterval(86400) else { return calendar.date(from: parts) }
        parts.year! -= 1
        return calendar.date(from: parts)
    }
}

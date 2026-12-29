import Darwin
import Foundation

/// Adds the processes up into apps.
///
/// macOS gives exact numbers only for the user's own processes. The others belong mostly to the system: their memory
/// comes from `ps` now and then, and their processor time is what is left of the whole.
final class Processes {
    private struct Known {
        var started: UInt64
        var spent: UInt64
        var owner: Owner
        var name: String
        /// The device it runs in.
        var simulator: String?
        var looks = 1

        init(_ pid: pid_t, started: UInt64, spent: UInt64) {
            let path = Processes.path(pid)
            (self.started, self.spent, owner, name) = (started, spent, Processes.owner(pid, path: path), Format.processName(Owner.command(path)))
            if owner == .simulators { simulator = Processes.simulator(pid) }
        }
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }
    private static let nanoseconds: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom)
    }()

    private var known: [pid_t: Known] = [:]
    private var last: UInt64 = 0
    private var others: [Owner: Use] = [:]
    private var othersRead: UInt64 = 0
    /// From the last reading, every simulator by itself.
    private(set) var simulators: [String: Use] = [:]

    static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    static func list() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 200)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, count)).filter { $0 > 0 }
    }

    /// macOS tells about nobody else's.
    static func isOwn(_ pid: pid_t) -> Bool { usage(pid) != nil }

    private static func usage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info : nil
    }

    private static func about(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func started(_ pid: pid_t) -> Date { about(pid).map { Date(timeIntervalSince1970: Double($0.pbi_start_tvsec)) } ?? .distantPast }

    /// The command line, the program itself first.
    static func arguments(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        // The number of the arguments, the path of the program, zeros, and then the arguments one after another.
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let words = bytes[4..<size].split(separator: 0, omittingEmptySubsequences: true)
        return words.dropFirst().prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Everything inside a simulator descends from its own first process.
    private static func simulator(_ pid: pid_t) -> String? {
        var pid = pid
        for _ in 0..<6 where pid > 1 {
            if path(pid).hasSuffix("/launchd_sim") { return Simulators.device(of: pid)?.lastPathComponent }
            pid = about(pid).map { pid_t($0.pbi_ppid) } ?? 0
        }
        return nil
    }

    static func owner(_ pid: pid_t, path: String) -> Owner {
        // The process itself first: a simulator is one, whoever has started it.
        if Owner(path: path) == .simulators { return .simulators }
        let head = responsible?(pid) ?? 0
        // The one that was responsible may have quit already.
        let responsible = head > 0 && head != pid ? self.path(head) : ""
        return Owner(path: responsible.isEmpty ? path : responsible)
    }

    /// `cores` turns the time into a share of the whole processor. The first call has nothing to compare with.
    func read(cores: Int, othersEvery pause: Double) -> [Owner: Use] {
        let now = mach_absolute_time()
        let pids = Self.list()
        let whole = Double(now - last) * Double(max(1, cores))
        var uses: [Owner: Use] = [:], busiest: [Owner: [String: Double]] = [:], alive: [pid_t: Known] = [:], simulators: [String: Use] = [:]
        alive.reserveCapacity(pids.count)
        for pid in pids {
            guard let usage = Self.usage(pid) else { continue }
            let spent = usage.ri_user_time + usage.ri_system_time, started = usage.ri_proc_start_abstime
            var process: Known, before: UInt64
            if let old = known[pid], old.started == started {
                process = old
                before = old.spent
                process.spent = spent
                // A shell turns into the command it runs, so a young process is looked at again.
                if process.looks < 3 {
                    let looks = process.looks
                    process = Known(pid, started: started, spent: spent)
                    process.looks = looks + 1
                }
            } else {
                process = Known(pid, started: started, spent: spent)
                before = started > last ? 0 : spent
            }
            alive[pid] = process
            let share = last > 0 && spent > before ? Double(spent - before) / whole : 0
            uses[process.owner, default: Use()].cpu += share
            uses[process.owner]!.memory += Double(usage.ri_phys_footprint)
            uses[process.owner]!.count += 1
            if let id = process.simulator {
                simulators[id, default: Use()].cpu += share
                simulators[id]!.memory += Double(usage.ri_phys_footprint)
                simulators[id]!.count += 1
            }
            if share > 0.0005 { busiest[process.owner, default: [:]][process.name, default: 0] += share }
        }
        for (owner, names) in busiest { uses[owner]!.busiest = names.sorted { $0.value > $1.value }.prefix(2).map(\.key) }
        known = alive
        self.simulators = simulators
        last = now
        if othersRead == 0 || Double(now - othersRead) * Self.nanoseconds > pause * 1e9 {
            others = Self.othersNow(except: alive)
            othersRead = now
        }
        for (owner, use) in others {
            uses[owner, default: Use()].memory += use.memory
            uses[owner]!.count += use.count
            uses[owner]!.foreign += use.count
        }
        return uses
    }

    private static func othersNow(except own: [pid_t: Known]) -> [Owner: Use] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-Axo", "pid=,rss=,comm="]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return others(in: text) { own[$0] != nil }
    }

    static func others(in text: String, isOwn: (pid_t) -> Bool) -> [Owner: Use] {
        var uses: [Owner: Use] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = pid_t(fields[0]), let kilobytes = Double(fields[1]), !isOwn(pid) else { continue }
            let path = fields[2].trimmingCharacters(in: .whitespaces)
            // Some services call themselves by a bare name, and all of them come from macOS.
            let owner = path.hasPrefix("/") ? Owner(path: path) : .macOS
            uses[owner, default: Use()].memory += kilobytes * 1024
            uses[owner]!.count += 1
        }
        return uses
    }
}

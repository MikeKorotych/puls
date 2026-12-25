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
        var looks = 1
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

    static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    private static func usage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info : nil
    }

    private static func owner(_ pid: pid_t, path: String) -> Owner {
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
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 200)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let whole = Double(now - last) * Double(max(1, cores))
        var uses: [Owner: Use] = [:], busiest: [Owner: [String: Double]] = [:], alive: [pid_t: Known] = [:]
        alive.reserveCapacity(count)
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            guard let usage = Self.usage(pid) else { continue }
            let spent = usage.ri_user_time + usage.ri_system_time, started = usage.ri_proc_start_abstime
            var process: Known, before: UInt64
            if let old = known[pid], old.started == started {
                process = old
                before = old.spent
                process.spent = spent
                // A shell turns into the command it runs, so a young process is looked at again.
                if process.looks < 3 {
                    let path = Self.path(pid)
                    process.owner = Self.owner(pid, path: path)
                    process.name = Owner.command(path)
                    process.looks += 1
                }
            } else {
                let path = Self.path(pid)
                process = Known(started: started, spent: spent, owner: Self.owner(pid, path: path), name: Owner.command(path))
                before = started > last ? 0 : spent
            }
            alive[pid] = process
            let share = last > 0 && spent > before ? Double(spent - before) / whole : 0
            uses[process.owner, default: Use()].cpu += share
            uses[process.owner]!.memory += Double(usage.ri_phys_footprint)
            uses[process.owner]!.count += 1
            if share > 0.0005 { busiest[process.owner, default: [:]][Format.processName(process.name), default: 0] += share }
        }
        for (owner, names) in busiest { uses[owner]!.busiest = names.sorted { $0.value > $1.value }.prefix(2).map(\.key) }
        known = alive
        last = now
        if othersRead == 0 || Double(now - othersRead) * Self.nanoseconds > pause * 1e9 {
            others = Self.othersNow(except: alive)
            othersRead = now
        }
        for (owner, use) in others {
            uses[owner, default: Use()].memory += use.memory
            uses[owner]!.count += use.count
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

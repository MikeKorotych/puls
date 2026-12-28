import Foundation

/// Whom a process belongs to: a person thinks in apps, not in a thousand and a half processes.
public enum Owner: Hashable, Sendable {
    /// The outermost bundle: a helper inside Chrome is Chrome.
    case app(path: String)
    /// A command that no app has started.
    case tool(name: String)
    /// All the simulators together, and one of them by the identifier of its device. Only the first is among the apps.
    case simulators, simulator(id: String)
    case macOS

    /// `path` is the executable of the process that macOS holds responsible: for an agent started in a terminal it is the terminal.
    public init(path: String) {
        if path.contains("/CoreSimulator") || path.contains("/Simulator.app/") || path.contains("/data/Containers/Bundle/Application/") {
            self = .simulators
        } else if let bundle = Self.bundle(in: path), !Self.isPartOfSystem(path) {
            self = .app(path: bundle)
        } else if path.isEmpty || Self.isPartOfSystem(path) {
            self = .macOS
        } else {
            self = .tool(name: Self.command(path))
        }
    }

    public init(pid: pid_t) { self.init(path: Processes.path(pid)) }

    /// The processes of the user that belong to it right now.
    public func processes(named name: String? = nil) -> [pid_t] {
        Processes.list().filter { $0 != getpid() && Processes.isOwn($0) }.filter { pid in
            let path = Processes.path(pid)
            return (name == nil || Self.command(path) == name) && Processes.owner(pid, path: path) == self
        }
    }

    /// What has quit has no path any more, even when nobody has collected it yet.
    public static func isRunning(_ pid: pid_t) -> Bool { !Processes.path(pid).isEmpty }

    /// Some tools are kept as `tool/versions/2.1.35`, and the number alone says nothing.
    static func command(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        return parts.last { !($0.first?.isNumber ?? true) && !["versions", "bin", "Current"].contains($0) } ?? (path as NSString).lastPathComponent
    }

    private static func bundle(in path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    /// Safari, Mail and the like also come with macOS, but they are apps.
    private static func isPartOfSystem(_ path: String) -> Bool {
        if path.hasPrefix("/System/Applications/") || path.hasPrefix("/System/Cryptexes/App/") || path.hasPrefix("/System/Volumes/Preboot/Cryptexes/App/") {
            return bundle(in: path) == nil
        }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
}

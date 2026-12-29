import AppKit
import PulsCore

/// Asks a program to quit. Nothing is ever killed: an app may still ask about unsaved work and stay.
@MainActor
enum Quitting {
    static func apps(of owner: Owner) -> [NSRunningApplication] {
        guard owner != .macOS else { return [] }
        // By the process and not by the bundle: for Safari the two paths differ. Helpers quit along with their app.
        return NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy != .prohibited && app.processIdentifier != getpid() && Owner(pid: app.processIdentifier) == owner
        }
    }

    /// Returns the processes that have to be gone for it to be over.
    static func ask(_ owner: Owner) async -> [pid_t] {
        let apps = apps(of: owner)
        // The same as ⌘Q.
        apps.forEach { $0.terminate() }
        let heads = apps.map(\.processIdentifier)
        if owner == .simulators { return heads + (await shutDown(nil)) }
        if case .simulator(let id) = owner { return await shutDown(id) }
        guard apps.isEmpty else { return heads }
        // A command has no ⌘Q, and this is what Activity Monitor sends it for “Quit”.
        return await Task.detached {
            let processes = owner.processes()
            processes.forEach { kill($0, SIGTERM) }
            return processes
        }.value
    }

    /// One simulator or all of them.
    private static func shutDown(_ id: String?) async -> [pid_t] {
        let devices = await Task.detached { Simulators.on(id) }.value
        for (first, folder) in devices {
            Task.detached {
                // Apple's own way to switch a device off. Those that Xcode makes for its tests and previews live in a folder of their own,
                // so “all” would miss them. When there are no developer tools for it, the first process of the device is asked itself.
                if !run("/usr/bin/xcrun", ["simctl", "--set", folder.deletingLastPathComponent().path, "shutdown", folder.lastPathComponent]) { kill(first, SIGTERM) }
            }
        }
        return devices.map(\.pid)
    }

    /// Opens the app or brings it forward. False when macOS could not.
    static func show(_ owner: Owner, inFront: Bool) async -> Bool {
        guard case .app(let path) = owner else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = inFront
        return (try? await NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: configuration)) != nil
    }

    private nonisolated static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

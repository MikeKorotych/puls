import Foundation
import Testing
@testable import PulsCore

private let giga = 1_073_741_824.0
private let mac = Machine(chip: "M0", memory: 16 * giga, fast: [1], efficient: [0], gpuCores: 8)
private let browser = Owner.app(path: "/Applications/Browser.app"), editor = Owner.app(path: "/Applications/Editor.app")

private func second(_ load: Double, short: Bool = false, _ apps: [Owner: Use] = [:]) -> Second {
    var second = Second()
    second.cores = [CoreLoad(programs: load, system: 0), CoreLoad(programs: load, system: 0)]
    second.memory.isShort = short
    second.apps = apps
    return second
}

@Suite(.inUkrainian) struct Owners {
    @Test(arguments: [
        ("/Applications/Browser.app/Contents/Frameworks/Browser Helper.app/Contents/MacOS/Browser Helper", browser),
        ("/Applications/Safari.app/Contents/MacOS/Safari", .app(path: "/Applications/Safari.app")),
        ("/System/Applications/Mail.app/Contents/MacOS/Mail", .app(path: "/System/Applications/Mail.app")),
        ("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari", .app(path: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")),
        ("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", .macOS),
        ("/usr/libexec/trustd", .macOS), ("", .macOS),
        ("/opt/homebrew/bin/node", .tool(name: "node")),
        ("/Users/someone/.local/share/tool/versions/2.1.35", .tool(name: "tool")),
        ("/Library/Developer/CoreSimulator/Volumes/iOS/usr/libexec/locationd", .simulators),
        ("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator", .simulators),
    ] as [(String, Owner)])
    func path(_ path: String, _ owner: Owner) { #expect(Owner(path: path) == owner) }

    @Test func otherPeoplesProcesses() {
        let text = """
            1  2048 /sbin/launchd
          418 10240 /System/Library/WindowServer -daemon
           77  1024 /Applications/Browser.app/Contents/Library/Updater Service
           99  4096 /opt/own
           12   512 login
        """
        let uses = Processes.others(in: text) { $0 == 99 }
        #expect(uses[.macOS] == Use(memory: (2048 + 10240 + 512) * 1024, count: 3))
        #expect(uses[browser] == Use(memory: 1024 * 1024, count: 1))
        #expect(uses.count == 2)
    }

    /// A service of the system that is not a part of macOS cannot be asked to quit, an app with one such helper can.
    @Test func onlyTheUsersOwnCanQuit() {
        var use = Use(count: 1)
        #expect(!use.isForeign)
        use.foreign = 1
        #expect(use.isForeign)
        use.count = 2
        #expect(!use.isForeign)
    }
}

@Suite(.inUkrainian) struct Verdicts {
    private func history(_ seconds: [Second]) -> History { History(machine: mac, seconds: seconds) }

    @Test func oneBusySecondIsNotAState() {
        var seconds = Array(repeating: second(0.2), count: 9)
        seconds.append(second(1, short: true))
        #expect(history(seconds).verdict == .calm)
        #expect(history(seconds).culprit == nil)
    }

    @Test func shortMemoryBlamesTheBiggest() {
        let apps = [browser: Use(cpu: 0.05, memory: 9 * giga), editor: Use(cpu: 0.4, memory: 3 * giga), .macOS: Use(memory: 12 * giga)]
        let history = history(Array(repeating: second(0.5, short: true, apps), count: 10))
        #expect(history.verdict == .memory)
        #expect(history.culprit == browser)
    }

    @Test func fullProcessorBlamesTheBusiest() {
        let apps = [browser: Use(cpu: 0.1, memory: 9 * giga), editor: Use(cpu: 0.7, memory: giga)]
        let history = history(Array(repeating: second(0.95, apps), count: 10))
        #expect(history.verdict == .processor)
        #expect(history.culprit == editor)
        #expect(self.history(Array(repeating: second(0.95, short: true, apps), count: 10)).verdict == .both)
    }

    @Test func whatNobodyAnswersForIsTheSystem() {
        let history = history(Array(repeating: second(0.9, [browser: Use(cpu: 0.2)]), count: 10))
        #expect(abs(history.uses[.macOS]!.cpu - 0.7) < 1e-9)
        #expect(history.culprit == .macOS)
        #expect(history.leaders(5) == [browser])
    }

    @Test func whoeverIsThrownOutLeavesNoTrace() {
        // The browser quit a second ago, so nine of the ten seconds still count it.
        let with = [browser: Use(cpu: 0.4, memory: 4 * giga), editor: Use(cpu: 0.2, memory: giga)]
        let history = history(Array(repeating: second(0.8, with), count: 9) + [second(0.4, [editor: Use(cpu: 0.2, memory: giga)])])
        #expect(abs(history.busy(without: [browser]) - 0.4) < 1e-9)
        let uses = history.uses(without: [browser])
        #expect(uses[browser] == nil)
        #expect(abs(uses[.macOS]!.cpu - 0.2) < 1e-9)
        #expect(history.leaders(5, without: [browser]) == [editor])
        // Without that the system would be blamed for it.
        #expect(abs(history.uses[.macOS]!.cpu - 0.56) < 1e-9)
    }

    /// Just opened, it takes less than the others, and without this it would be lost among them.
    @Test func whoeverIsBroughtBackHasARow() {
        let messenger = Owner.app(path: "/Applications/Messenger.app")
        let big = (1...6).map { Owner.app(path: "/Applications/Big \($0).app") }
        var apps = Dictionary(uniqueKeysWithValues: big.enumerated().map { ($1, Use(memory: Double(9 - $0) * giga)) })
        #expect(history([second(0.1, apps)]).leaders(5) == Array(big.prefix(5)))
        // It is opening and there is nothing to count yet.
        #expect(history([second(0.1, apps)]).leaders(5, keeping: [messenger]) == big.prefix(5) + [messenger])
        apps[messenger] = Use(memory: 0.2 * giga)
        let history = history([second(0.1, apps)])
        #expect(!history.leaders(5).contains(messenger))
        #expect(history.leaders(5, keeping: [messenger]) == big.prefix(5) + [messenger])
        // Thrown out once more, it goes like everyone else.
        #expect(history.leaders(5, without: [messenger], keeping: [messenger]) == Array(big.prefix(5)))
        // Among the heaviest by itself, it takes one of their rows and not one more.
        #expect(history.leaders(5, keeping: [big[2]]) == Array(big.prefix(5)))
    }

    @Test func nothingYet() {
        let history = history([])
        #expect(history.verdict == .calm && history.busy == 0 && history.runs.isEmpty && history.leaders(5).isEmpty)
    }
}

@Suite(.inUkrainian) struct Minutes {
    @Test func onlyTheLastMinuteIsKept() {
        var history = History(machine: mac)
        for index in 0..<75 { history.add(second(Double(index) / 100)) }
        #expect(history.seconds.count == 60)
        #expect(abs(history.seconds[0].busy - 0.15) < 1e-9 && abs(history.last.busy - 0.74) < 1e-9)
        history.forget()
        #expect(history.seconds.isEmpty)
    }

    @Test func ribbonVotesByFourSeconds() {
        let one = second(0.5, [browser: Use(cpu: 0.4)]), two = second(0.5, [editor: Use(cpu: 0.4)])
        // A lone second of the editor does not break the run of the browser.
        let seconds = [one, two, one, one] + [one, one, one, two] + [two, two, one, two] + [two, two]
        var history = History(machine: mac, seconds: seconds)
        #expect(history.runs == [.init(owner: browser, seconds: 8), .init(owner: editor, seconds: 6)])
        // A minute later the borders have moved along with the seconds.
        for _ in 0..<49 { history.add(two) }
        #expect(history.runs == [.init(owner: browser, seconds: 5), .init(owner: editor, seconds: 55)])
    }
}

@Suite(.inUkrainian) struct Counters {
    @Test func loadsSurviveTheCounterStartingOver() {
        let loads = Meters.loads(from: [[UInt32.max - 9, 0, 0, 0]], to: [[20, 30, 30, 10]])
        #expect(loads == [CoreLoad(programs: 0.4, system: 0.3)])
        #expect(Meters.loads(from: [], to: [[1, 1, 1, 1]]) == [CoreLoad(programs: 0, system: 0)])
    }

    @Test func thisMac() {
        let machine = Meters.machine(), memory = Meters.memory()
        #expect(machine.fast.count + machine.efficient.count == ProcessInfo.processInfo.processorCount)
        #expect(Set(machine.fast).isDisjoint(with: machine.efficient))
        #expect(Meters.ticks().count == ProcessInfo.processInfo.processorCount)
        #expect(memory.system > 0 && memory.programs > 0 && memory.system + memory.programs + memory.compressed < machine.memory * 1.05)
    }

    @Test func aBusyProcessIsSeen() {
        let processes = Processes(), cores = ProcessInfo.processInfo.processorCount
        _ = processes.read(cores: cores, othersEvery: 0)
        let end = Date().addingTimeInterval(0.4)
        var waste = 0.0
        while Date() < end { waste += sin(waste + 1) }
        let uses = processes.read(cores: cores, othersEvery: 0)
        let all = uses.values.reduce(0) { $0 + $1.cpu }
        #expect(all > 0.01 && all < 1.2)
        #expect(uses[.macOS]!.count > 50)
    }

    @Test func aProcessIsFoundByItsNameUntilItQuits() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "pulstest\(getpid())")
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = file
        process.arguments = ["30"]
        try process.run()
        let pid = process.processIdentifier, owner = Processes.owner(pid, path: Processes.path(pid))
        #expect(owner.processes(named: file.lastPathComponent) == [pid])
        #expect(Owner.isRunning(pid))
        process.terminate()
        process.waitUntilExit()
        #expect(!Owner.isRunning(pid))
    }
}

@Suite(.inUkrainian) struct Texts {
    @Test func numbers() {
        #expect(Format.percent(0.426) == "43\u{A0}%")
        #expect(Format.size(3.25 * giga) == "3,2\u{A0}ГБ" || Format.size(3.25 * giga) == "3,3\u{A0}ГБ")
        #expect(Format.size(9.97 * giga) == "10\u{A0}ГБ")
        #expect(Format.speed(0) == "0\u{A0}КБ/с")
        #expect(Format.speed(820_000) == "820\u{A0}КБ/с")
        #expect(Format.speed(999_700) == "1,0\u{A0}МБ/с")
        #expect(Format.speed(24_400_000) == "24\u{A0}МБ/с")
    }

    @Test(arguments: [(1, "процес"), (3, "процеси"), (5, "процесів"), (12, "процесів"), (21, "процес"), (112, "процесів")])
    func plural(_ count: Int, _ word: String) { #expect(Format.processes(count) == "\(count)\u{A0}\(word)") }

    @Test func names() {
        #expect(Format.processName("Browser Helper (Renderer)") == "Browser")
        #expect(Format.processName("Messenger (GPU)") == "Messenger")
        #expect(Format.processName("node") == "node")
        #expect(Format.processName(" Helper") == " Helper")
    }
}

@Suite(.inEnglish) struct EnglishTexts {
    @Test func numbers() {
        #expect(Format.percent(0.426) == "43%")
        #expect(Format.size(9.97 * giga) == "10\u{A0}GB")
        #expect(Format.speed(1_500_000) == "1.5\u{A0}MB/s")
        #expect(Format.processes(1) == "1\u{A0}process" && Format.processes(1200) == "1,200\u{A0}processes")
    }

    @Test(arguments: [(["en-US", "uk-UA"], Language.english), (["uk-UA", "en-US"], .ukrainian), (["ru-UA", "uk-UA"], .ukrainian), (["de-DE"], .english), ([], .english)])
    func language(_ preferred: [String], _ language: Language) { #expect(Language.best(of: preferred) == language) }
}

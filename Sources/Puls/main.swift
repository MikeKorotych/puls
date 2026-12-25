import Foundation
import PulsCore

// Without arguments this is the menu bar app. `--probe [seconds]` prints what it measures, to compare with `top`.
if CommandLine.arguments.dropFirst().first == "--probe" {
    let length = CommandLine.arguments.dropFirst(2).first.flatMap(Int.init) ?? 10
    let sampler = Sampler(), done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var history = History(machine: Sampler.machine)
    sampler.setWatched(true)
    sampler.start { second, _ in
        history.add(second)
        if history.seconds.count == length { done.signal() }
    }
    done.wait()
    sampler.stop()
    let last = history.last, memory = last.memory
    print(history.machine)
    print("busy \(Format.percent(history.busy)), gpu \(last.gpu.map(Format.percent) ?? "–"), \(last.temperature.map { Format.number($0, digits: 1) } ?? "–") °C, \(last.watts.map { Format.number($0, digits: 1) } ?? "–") W")
    print("wired \(Format.size(memory.system)), app \(Format.size(memory.programs)), compressed \(Format.size(memory.compressed)), cache \(Format.size(memory.cache)), swap \(Format.size(memory.swap)), short \(memory.isShort)")
    print("disk \(Format.speed(last.read)) \(Format.speed(last.written)), net \(Format.speed(last.received)) \(Format.speed(last.sent)); \(history.verdict)")
    for (owner, use) in history.uses.sorted(by: { $0.value.cpu > $1.value.cpu }).prefix(12) {
        print("\(Format.number(use.cpu * 100, digits: 1)) % \(Format.size(use.memory)) \(use.count) \(owner) \(use.busiest)")
    }
} else {
    PulsApp.main()
}

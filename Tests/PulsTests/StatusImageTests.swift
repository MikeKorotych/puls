import PulsCore
import Testing
@testable import Puls

/// macOS spends more on a new picture than Puls on all its counting, so there should be no more of them than one can see.
@MainActor @Suite("The picture in the menu bar", .serialized) struct StatusImageTests {
    private func mac(busy: Double) -> History {
        var second = Second()
        second.cores = [CoreLoad(programs: busy, system: 0)]
        return History(machine: Machine(chip: "M2", memory: 16e9, fast: [0], efficient: [], gpuCores: 8), seconds: [second])
    }

    @Test("One percent can wait, two cannot", arguments: [BarStyle.row, .numbers]) func near(_ style: BarStyle) {
        let first = StatusImage.make(mac(busy: 0.30), style: style)
        #expect(StatusImage.make(mac(busy: 0.31), style: style, isExact: false) === first)
        #expect(StatusImage.make(mac(busy: 0.32), style: style, isExact: false) !== first)
    }

    @Test("Next to the open panel it has to be exact") func exact() {
        let first = StatusImage.make(mac(busy: 0.50), style: .row)
        #expect(StatusImage.make(mac(busy: 0.50), style: .row) === first)
        #expect(StatusImage.make(mac(busy: 0.51), style: .row) !== first)
    }

    @Test("That the Mac cannot keep up is shown at once") func overloaded() {
        let calm = StatusImage.make(mac(busy: 0.87), style: .row)
        let bad = StatusImage.make(mac(busy: 0.88), style: .row, isExact: false)
        #expect(bad !== calm && calm.isTemplate && !bad.isTemplate)
    }
}

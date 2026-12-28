import Foundation
import simd

/// What goes on with an app in the air: how it hangs on the pointer, and how much it is afraid.
///
/// It is afraid of heights, and shows it with its whole body. Taken over the edge of the panel it flinches, high over the bottom of
/// the screen it pulls itself up to the hand and trembles, and right above the bottom it calms down.
struct Fear {
    private(set) var tilt = 0.0
    /// How far it has pulled itself up, in points.
    private(set) var lift = 0.0
    /// Trembling: points to the side and radians.
    private(set) var shake = SIMD2(0.0, 0.0)
    /// It is going to rattle: in so many seconds, and for so long. It is told in advance, because a sound needs its time to come out.
    /// Not every fit of trembling is heard: that would get on the nerves.
    private(set) var rattle: (wait: Double, long: Double)?

    private var time = 0.0, place: SIMD2<Double>?, speed = SIMD2(0.0, 0.0), tilting = 0.0, lifting = 0.0
    private var fear = 0.0, burst = 0.0, wasOut = false, fit = (from: 0.0, to: 0.0), silent = 0.0

    /// `height` is over the bottom of the screen, in points. `isOut` is over the edge of the panel.
    mutating func step(_ step: Double, at now: SIMD2<Double>, height: Double, isOut: Bool) {
        guard step > 0 else { return }
        time += step
        func near(_ value: Double, _ goal: Double, _ pace: Double) -> Double { value + (goal - value) * (1 - exp(-pace * step)) }
        speed += ((now - (place ?? now)) / step - speed) * (1 - exp(-22 * step))
        place = now
        fear = near(fear, isOut ? 0.30 + 0.70 * max(0, min(1, (height - 90) / 560)) : 0, isOut ? 9 : 12)

        // It trembles in fits, the first one right over the edge. In a fast hand it has no time for it.
        if isOut, !wasOut { (fit, lifting) = ((time, time + 0.7), lifting + 150) }
        wasOut = isOut
        let still = max(0, min(1, 1.4 - simd_length(speed) / 500))
        rattle = nil
        if time > fit.to {
            fit.from = time + .random(in: 0.25...0.6)
            fit.to = fit.from + .random(in: 0.35...0.7)
            if fit.from > silent, fear * still > 0.7 { (rattle, silent) = ((fit.from - time, fit.to - fit.from), fit.to + .random(in: 0.5...1.4)) }
        }
        burst = near(burst, time > fit.from ? 1 : 0.22, 24)
        let strength = fear * burst * still
        shake = SIMD2(2.4 * sin(time * 76) + 1.0 * sin(time * 107 + 1), 0.060 * sin(time * 68 + 0.7)) * strength

        // It hangs by its upper edge and swings.
        tilting += ((max(-0.45, min(0.45, -speed.x / 2200)) - tilt) * 210 - tilting * 11) * step
        tilt += tilting * step
        lifting += ((5 * strength - lift) * 420 - lifting * 24) * step
        lift += lifting * step
    }
}

import Foundation
import simd

/// What goes on with an app in the air: how it hangs on the pointer, and how much it is afraid.
///
/// It is afraid of heights, and shows it with its whole body. Taken over the edge of the panel it flinches. High over the bottom of
/// the screen it trembles in fits, and between them it cannot help it: it leans over to look down, holds its breath and starts back.
/// Right above the bottom it calms down.
struct Fear {
    private(set) var tilt = 0.0
    /// How far it leans over to look down, in radians.
    private(set) var nod = 0.0
    /// How far it has pulled itself up, in points.
    private(set) var lift = 0.0
    /// Trembling: points to the side and radians.
    private(set) var shake = SIMD2(0.0, 0.0)
    /// It is going to rattle: in so many seconds, and for so long. It is told in advance, because a sound needs its time to come out.
    /// Not every fit of trembling is heard: that would get on the nerves.
    private(set) var rattle: (wait: Double, long: Double)?

    private var time = 0.0, place: SIMD2<Double>?, speed = SIMD2(0.0, 0.0), tilting = 0.0, lifting = 0.0, nodding = 0.0
    private var fear = 0.0, burst = 0.0, wasOut = false, silent = 0.0
    /// The next fit, or the one that is going on, and when it leans over before that. Then it does not move at all.
    private var fit = (from: 0.0, to: 0.0), look = 0.0, hold = 0.0

    /// `height` is over the bottom of the screen, in points. `isOut` is over the edge of the panel.
    mutating func step(_ step: Double, at now: SIMD2<Double>, height: Double, isOut: Bool) {
        guard step > 0 else { return }
        time += step
        func near(_ value: Double, _ goal: Double, _ pace: Double) -> Double { value + (goal - value) * (1 - exp(-pace * step)) }
        speed += ((now - (place ?? now)) / step - speed) * (1 - exp(-22 * step))
        place = now
        fear = near(fear, isOut ? 0.30 + 0.70 * max(0, min(1, (height - 90) / 560)) : 0, isOut ? 9 : 12)

        // The first fit comes right over the edge. In a fast hand it has no time to be afraid.
        if isOut, !wasOut { (fit, look, hold, lifting) = ((time, time + 0.55), time, time, lifting + 150) }
        wasOut = isOut
        let still = max(0, min(1, 1.4 - simd_length(speed) / 500)), afraid = fear * still
        rattle = nil
        if time > fit.to {
            let isLooking = look <= hold - 0.1 ? Double.random(in: 0...1) < 0.45 : true
            fit.from = time + (isLooking ? .random(in: 0.72...1.05) : .random(in: 0.30...0.50))
            fit.to = fit.from + .random(in: 0.35...0.7)
            hold = fit.from - .random(in: 0.12...0.16)
            look = isLooking ? hold - 0.34 : hold
            if fit.from > silent, afraid > 0.7 { (rattle, silent) = ((fit.from - time, fit.to - fit.from), fit.to + .random(in: 0.5...1.4)) }
        }

        // Between the fits it is never quite calm, right before one it is.
        let isFit = time > fit.from, isHolding = !isFit && time > hold
        burst = near(burst, isFit ? 1 : isHolding ? 0 : 0.14 + 0.10 * sin(time * 5.3) * sin(time * 2.1 + 1), isFit ? 70 : isHolding ? 45 : 16)
        let strength = afraid * burst
        shake = SIMD2(2.4 * sin(time * 76) + 1.0 * sin(time * 107 + 1), 0.060 * sin(time * 68 + 0.7)) * strength

        // Over it leans slowly, and back it starts at once.
        let leaning = isFit ? -0.22 : time > look ? 0.66 : 0
        nodding += ((leaning * afraid - nod) * (isFit ? 620 : 150) - nodding * (isFit ? 36 : 22)) * step
        nod += nodding * step

        // It hangs by its upper edge and swings.
        tilting += ((max(-0.45, min(0.45, -speed.x / 2200)) - tilt) * 210 - tilting * 11) * step
        tilt += tilting * step
        lifting += (((isFit ? 5 * strength : isHolding ? 1.5 * afraid : 0) - lift) * 420 - lifting * 24) * step
        lift += lifting * step
    }
}

import CoreGraphics
import simd

/// The way down: from letting an app go to its hit on the edge of the screen. It is known at once, so the icon falls while its pieces
/// are still being cut.
///
/// The space is in points of the screen, zero is its lower left corner.
struct GlassFall: Sendable {
    /// The memory it held, from nothing at 0 to a huge browser at 1. The heavier, the harder and the longer.
    let weight: Double
    /// Seconds from letting go to the hit, and where it is.
    let hit: Double, place: CGPoint
    /// How large the icon is, how thick its glass is, and where in the icon the hit was.
    let side: Double, thickness: Double, touch: SIMD2<Double>
    /// The icon goes around like this, and that is its speed at the hit.
    let around: [SIMD2<Double>], speed: SIMD2<Double>
    private let flight: [Moment]

    struct Moment: Sendable {
        var place: SIMD3<Double>, turn: simd_quatd

        func toward(_ next: Moment, _ part: Double) -> Moment {
            Moment(place: place + (next.place - place) * part, turn: simd_slerp(turn, next.turn, part))
        }
    }

    /// `outline` goes around the icon counterclockwise, in parts of its side from its middle.
    init(outline: [SIMD2<Double>], side: Double, from start: CGPoint, speed throwing: CGVector, tilt: Double, memory gigabytes: Double, room: CGSize) {
        weight = max(0, min(1, log2(1 + gigabytes / 0.3) / log2(1 + 8 / 0.3)))
        (self.side, thickness) = (side, side * 0.072)
        let around = outline.map { $0 * side }
        self.around = around

        let step = 1.0 / 240, gravity = 3000.0
        var speed = SIMD2<Double>(max(-2200, min(2200, Double(throwing.dx))), max(-2600, min(1100, Double(throwing.dy))))
        let way = speed.x < -30 ? 1.0 : speed.x > 30 ? -1.0 : tilt < 0 ? -1.0 : 1.0
        let lean = way * Double.random(in: 0.2...0.36), nod = Double.random(in: 0.16...0.30), yaw = -way * Double.random(in: 0.25...0.42)
        /// It turns a little to all sides on the way.
        func turn(_ time: Double) -> simd_quatd {
            let soft = Self.soft(time / 0.42), flutter = sin(time * 9) * 0.06 * soft
            return simd_quatd(angle: tilt + (lean - tilt) * soft + flutter, axis: SIMD3(0, 0, 1))
                * simd_quatd(angle: nod * soft + sin(time * 7) * 0.08 * soft, axis: SIMD3(1, 0, 0)) * simd_quatd(angle: yaw * soft, axis: SIMD3(0, 1, 0))
        }
        /// The lowest place of the icon, from its middle.
        func lowest(_ turn: simd_quatd) -> (reach: Double, corner: Int) {
            var low = (reach: 0.0, corner: 0)
            for (index, corner) in around.enumerated() {
                let reach = -turn.act(SIMD3(corner.x, corner.y, 0)).y
                if reach > low.reach { low = (reach, index) }
            }
            return low
        }
        var place = SIMD2(Double(start.x), Double(start.y)), time = 0.0, flight: [Moment] = [], low = lowest(turn(0))
        while place.y > low.reach, time < 3.5 {
            flight.append(Moment(place: SIMD3(place.x, place.y, 0), turn: turn(time)))
            speed.y -= gravity * step
            place += speed * step
            let half = side * 0.42, edge = max(half, min(Double(room.width) - half, place.x))
            if edge != place.x, (place.x < edge) == (speed.x < 0) { speed.x *= -0.45 }
            place.x = edge
            time += step
            low = lowest(turn(time))
        }
        let end = Moment(place: SIMD3(place.x, low.reach, 0), turn: turn(time))
        (self.flight, self.speed, hit) = (flight + [end], speed, time)
        touch = around[low.corner] * 0.985
        self.place = CGPoint(x: end.place.x + end.turn.act(SIMD3(touch.x, touch.y, 0)).x, y: 0)
    }

    /// The icon while it is whole, `time` from letting go.
    func icon(at time: Double) -> Moment {
        let at = max(0, min(Double(flight.count - 1), time * 240)), index = min(flight.count - 2, Int(at))
        return index < 0 ? flight[0] : flight[index].toward(flight[index + 1], at - Double(index))
    }

    /// How much of the glass is seen: it comes in on the way down.
    func glass(at time: Double) -> Double { hit > 0 ? Self.soft(time / min(hit, 0.28)) : 1 }

    /// How much light of the lamp falls on the icon when it hits.
    var lamp: Double { max(0, simd_dot(flight.last!.turn.act(SIMD3(0, 0, 1)), SIMD3(-0.4496, 0.7193, 0.5295))) }

    private static func soft(_ part: Double) -> Double {
        let part = max(0, min(1, part))
        return part * part * (3 - 2 * part)
    }
}

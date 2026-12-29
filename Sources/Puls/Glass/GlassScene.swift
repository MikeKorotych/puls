import CoreGraphics
import simd

/// From letting an app go to the last glint: where everything is at any moment. All of it is known before the first frame.
///
/// The space is in points, and its zero is on the edge of the screen where the app hits it.
struct GlassScene: Sendable {
    let fall: GlassFall, clock: Clock
    /// Seconds from the hit to the end.
    let rest: Double
    /// The icon as one plate, and cut into pieces.
    let whole: Glass, broken: Glass, pieces: [Piece], hits: [Hit]
    /// How hard the hit was.
    let force: Double

    var weight: Double { fall.weight }
    var hit: Double { fall.hit }

    struct Corner {
        var place: (Float, Float, Float), normal: (Float, Float, Float), flat: (Float, Float), edge: (Float, Float, Float), crack: Float, kind: Float, piece: UInt32
    }

    /// Plates of glass as triangles: twelve corners for every side of a plate, three of its front, three of its back and six of the side.
    struct Glass {
        var corners: [Corner] = [], plates: [(first: Int, sides: [(out: SIMD2<Float>, distance: Float)])] = []
    }

    struct Pose {
        var place: SIMD4<Float>, turn: SIMD4<Float>, about: SIMD4<Float>
    }

    struct Piece {
        /// Its middle in the icon, and how far its corners are from there.
        let middle: SIMD2<Double>, reach: Double, chance: Double
        /// As soon as the cracks have gone around it, it sits a little askew.
        let askew: simd_quatd
        /// When the light that takes the pieces away comes to it.
        var gone = 0.0
        /// 120 times a second of the slowed time, from the hit on.
        var way: [GlassFall.Moment] = []
    }

    /// The moment of the hit is stretched. The icon stops dead, and the cracks run through it while it is still whole. Then it bursts at
    /// full speed, and in the middle of that the time almost stops: the pieces hang in the air, and come down like rain when it goes on.
    struct Clock: Sendable {
        let still: Double, cracks: Double, burst: Double, brake = 0.040, hang: Double, gather: Double
        /// The pace while they hang.
        let slow: Double

        init(weight: Double) {
            still = 0.018 + 0.030 * weight
            cracks = 0.046 + 0.065 * weight
            burst = 0.082 - 0.012 * weight
            hang = 0.115 + 0.205 * weight
            gather = 0.074 + 0.036 * weight
            slow = 0.10 - 0.02 * weight
        }

        /// When it comes apart, and when the time goes on.
        var snap: Double { still + cracks }
        var over: Double { snap + burst + brake + hang + gather }

        /// How far the cracks are, from 0 to 1.
        func cracked(_ time: Double) -> Double {
            let part = max(0, min(1, (time - still) / cracks))
            return part * (1.3 - 0.3 * part)
        }

        /// How much of the burst and of the hanging is over, from 0 to 1.
        func hung(_ time: Double) -> Double { max(0, min(1, (time - snap) / (over - snap))) }

        /// Seconds that have passed for the pieces.
        func slowed(_ time: Double) -> Double {
            // Between two paces it goes like 3x² - 2x³, and this is its sum.
            func ramp(_ time: Double, _ long: Double, _ from: Double, _ to: Double) -> Double {
                let x = max(0, min(1, time / long))
                return long * (from * x + (to - from) * x * x * x * (1 - x / 2))
            }
            let time = time - snap, braked = time - burst, hanging = braked - brake, gathered = hanging - hang
            return max(0, min(time, burst)) + ramp(braked, brake, 1, slow) + slow * max(0, min(hanging, hang)) + ramp(gathered, gather, slow, 1) + max(0, gathered - gather)
        }

        /// How fast the time goes, from almost nothing to 1.
        func pace(_ time: Double) -> Double { max(slow, min(1, (slowed(time + 0.002) - slowed(time - 0.002)) / 0.004)) }

        /// When so many slowed seconds have passed.
        func real(_ slowed: Double) -> Double {
            var from = snap, to = over + slowed
            for _ in 0..<40 {
                let middle = (from + to) / 2
                if self.slowed(middle) < slowed { from = middle } else { to = middle }
            }
            return to
        }
    }

    init(_ fall: GlassFall) {
        self.fall = fall
        let weight = fall.weight, side = fall.side, thickness = fall.thickness, touch = fall.touch, speed = fall.speed, end = fall.icon(at: fall.hit)
        clock = Clock(weight: weight)
        rest = 1.40 + 0.52 * weight
        // Small things do not throw their pieces as far as large ones.
        let force = (min(1900, simd_length(speed)) * (0.62 + 0.38 * weight) + 250) * side / 105
        self.force = force

        var whole = Glass(), broken = Glass(), pieces: [Piece] = [], hits: [Hit] = []
        Self.build(fall.around.map { ($0, 0) }, middle: .zero, thickness: thickness, outline: fall.around, into: &whole)
        let shapes = Self.shatter(fall.around, from: touch, side: side, weight: weight)
        let sizes = shapes.map { Self.area($0).squareRoot() / side }, main = shapes.firstIndex { Self.isInside(.zero, $0) }
        // One comes at the viewer: not a small one, it would not be seen, and not the one that everybody looks at.
        let near = weight < 0.5 ? nil : shapes.indices.filter { $0 != main && sizes[$0] > 0.10 && sizes[$0] < 0.20 }.randomElement()
        for (index, shape) in shapes.enumerated() {
            let middle = Self.middle(shape), size = sizes[index], corners = shape.map { $0.corner - middle }
            Self.build(shape, middle: middle, thickness: thickness, outline: fall.around, into: &broken)
            let away = end.turn.act(SIMD3(middle.x - touch.x, middle.y - touch.y, 0))
            // The picture opens like a flower: the farther from the hit, the faster. So it can still be read when it hangs in the air.
            let open: Double = force / 200 * .random(in: 0.82...1.22)
            // What is crushed is thrown to all sides, most of it low.
            let small = max(0, 1 - size / 0.13), angle = Double.random(in: 0.12...(.pi - 0.12)), push = force * small * .random(in: 0.25...0.75)
            var thing = Thing(corners, thickness: thickness, place: SIMD3(end.place.x - fall.place.x, end.place.y, 0) + end.turn.act(SIMD3(middle.x, middle.y, -thickness / 2)), turn: end.turn)
            thing.speed.x = away.x * open + cos(angle) * push * 1.2 + speed.x * .random(in: 0.25...0.45)
            thing.speed.y = max(0, away.y) * open + sin(angle) * push * 0.8 + force * .random(in: 0.04...0.14)
            thing.speed.z = force * .random(in: -0.26...0.30)
            var spinning = Double.random(in: 4...8) + 9 * small
            if index == main {
                (thing.speed.z, spinning) = (force * 0.12, .random(in: 2.2...3.2))
            } else if index == near {
                // The eye goes around the pieces the other way, so it never hides them.
                (thing.speed, thing.isNear) = (SIMD3(-Self.hand(of: fall) * force * .random(in: 0.40...0.56), force * .random(in: 0.34...0.46), force * .random(in: 0.95...1.2)), true)
            }
            thing.spin = simd_normalize(SIMD3(.random(in: -1...1), .random(in: -1...1), .random(in: -0.35...0.35))) * spinning * min(1.2, force / 900 + 0.2)
            let askew = simd_quatd(angle: .random(in: 0.015...0.045), axis: simd_normalize(SIMD3(.random(in: -1...1), .random(in: -1...1), 0.2)))
            var piece = Piece(middle: middle, reach: corners.map(simd_length).max()!, chance: .random(in: 0...1), askew: askew)
            let (way, landed) = thing.way(for: clock.slowed(rest), weight: weight)
            piece.way = way
            piece.gone = min(1, abs(way.last!.place.x) / Self.reach) * Self.sweep + .random(in: 0...0.03)
            let last = clock.slowed(rest - Self.ending + piece.gone)
            hits += landed.filter { $0.time < last }.map { Hit(piece: pieces.count, time: $0.time, speed: $0.speed, size: $0.size, side: $0.side) }
            pieces.append(piece)
        }
        (self.whole, self.broken, self.pieces, self.hits) = (whole, broken, pieces, hits)
    }

    /// At the end a light runs from the place of the hit to both sides, and takes along what lies there: how far and how long, and how long everything takes.
    static let reach = 460.0, sweep = 0.26, ending = 0.46

    /// Splinters too small to be cut out of the icon.
    var dust: Int { 110 + Int(250 * weight) }

    /// The eye goes around the hanging pieces to the side the app was thrown to: 1 is to the right.
    private static func hand(of fall: GlassFall) -> Double { fall.speed.x < 0 ? -1 : 1 }

    /// How far to the side the eye is. The heavier the app, the longer its way.
    func aside(at time: Double) -> Double {
        func soft(_ part: Double) -> Double { let part = max(0, min(1, part)); return part * part * (3 - 2 * part) }
        return (soft(clock.hung(time - hit)) - soft((time - hit - clock.over) / 0.8)) * (110 + 130 * weight) * Self.hand(of: fall)
    }

    // MARK: At a moment

    /// Whether it is still one plate.
    func isWhole(at time: Double) -> Bool { time <= hit + clock.still }

    /// How far from the hit the cracks are, in points.
    func cracks(at time: Double) -> Double { time <= hit ? -1000 : clock.cracked(time - hit) * (fall.side * 1.35 + 26) - 12 }

    /// The plate or all its pieces, zero is under the hit.
    func poses(at time: Double, isWhole: Bool) -> [Pose] {
        if isWhole {
            let icon = fall.icon(at: time), place = icon.place - SIMD3(fall.place.x, 0, 0) - icon.turn.act(SIMD3(0, 0, fall.thickness / 2))
            return [Pose(place: SIMD4(SIMD3<Float>(place), Float(fall.side / 2)), turn: SIMD4<Float>(icon.turn.vector), about: .zero)]
        }
        let at = clock.slowed(time - hit) * 120, cracks = cracks(at: time), straight = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        return pieces.map { piece in
            let index = min(piece.way.count - 2, Int(at)), moment = piece.way[index].toward(piece.way[index + 1], min(1, at - Double(index)))
            let loose = max(0, min(1, (cracks - simd_length(piece.middle - fall.touch)) / 14)), turn = moment.turn * simd_slerp(straight, piece.askew, loose)
            return Pose(place: SIMD4(SIMD3<Float>(moment.place), Float(piece.reach)), turn: SIMD4<Float>(turn.vector), about: SIMD4(Float(piece.chance), Float(loose), Float(piece.gone), 0))
        }
    }

    /// The corners in the order they have to be drawn in: from the farthest piece to the nearest, and of every piece first what is turned
    /// away. Only so one sees through clear glass what is behind it.
    func order(at time: Double, eye: SIMD3<Float>) -> [UInt32] {
        let isWhole = isWhole(at: time), glass = isWhole ? whole : broken, half = Float(fall.thickness / 2)
        let looks = poses(at: time, isWhole: isWhole).map { pose in simd_quatf(vector: pose.turn).inverse.act(eye - SIMD3(pose.place.x, pose.place.y, pose.place.z)) }
        var order: [UInt32] = []
        order.reserveCapacity(glass.corners.count)
        for index in looks.indices.sorted(by: { simd_length_squared(looks[$0]) > simd_length_squared(looks[$1]) }) {
            let look = looks[index], flat = SIMD2(look.x, look.y)
            for isNear in [false, true] {
                var first = UInt32(glass.plates[index].first)
                for side in glass.plates[index].sides {
                    if (look.z > half) == isNear { order += first..<first + 3 }
                    if (look.z < -half) == isNear { order += first + 3..<first + 6 }
                    if (simd_dot(flat, side.out) > side.distance) == isNear { order += first + 6..<first + 12 }
                    first += 12
                }
            }
        }
        return order
    }

    // MARK: Motion

    /// A plate of glass in the air: it turns, falls, hits the edge of the screen with its corners and rocks until it lies.
    private struct Thing {
        var place: SIMD3<Double>, turn: simd_quatd, speed = SIMD3<Double>.zero, spin = SIMD3<Double>.zero, isNear = false
        /// Its corners from the middle, and how hard it is to turn around its own axes.
        let corners: [SIMD3<Double>], inertia: SIMD3<Double>, reach: Double
        private var isDown = false

        init(_ shape: [SIMD2<Double>], thickness: Double, place: SIMD3<Double>, turn: simd_quatd) {
            (self.place, self.turn) = (place, turn)
            corners = shape.flatMap { [SIMD3($0.x, $0.y, thickness / 2), SIMD3($0.x, $0.y, -thickness / 2)] }
            reach = corners.map(simd_length).max()!
            let half = SIMD3(GlassScene.width(shape, SIMD2(1, 0)), GlassScene.width(shape, SIMD2(0, 1)), thickness) / 2, square = half * half
            inertia = SIMD3(square.y + square.z, square.x + square.z, square.x + square.y) / 3
        }

        /// 120 places a second, and the hits on the way.
        func way(for time: Double, weight: Double) -> (moments: [GlassFall.Moment], hits: [Hit]) {
            var thing = self, hits: [Hit] = []
            // What is heavy jumps less.
            let bounce = Double.random(in: 0.22...0.46) * (1 - 0.3 * weight), steps = 6, step = 1.0 / 120 / Double(steps), ledge = Double.random(in: -14...10)
            // It does not lie quite flat: there are splinters under it, so its colour can be seen.
            let lean = simd_normalize(SIMD3(Double.random(in: -0.35...0.35), 1, Double.random(in: 0.25...0.85)))
            let moments = (0...(Int(time * 120) + 2)).map { index in
                let moment = GlassFall.Moment(place: thing.place, turn: thing.turn), part = max(0, min(1, Double(index) / 120 / 0.3 - 0.15))
                let floor = simd_normalize(SIMD3(0, 1, 0) * (1 - part) + lean * part)
                var strongest = 0.0
                for _ in 0..<steps { strongest = max(strongest, thing.move(step, bounce: bounce, floor: floor, ledge: ledge)) }
                if strongest > 60, index > 3 { hits.append(Hit(piece: 0, time: Double(index) / 120, speed: strongest, size: reach, side: thing.place.x)) }
                return moment
            }
            return (moments, hits)
        }

        /// Returns how hard it hit.
        private mutating func move(_ step: Double, bounce: Double, floor: SIMD3<Double>, ledge: Double) -> Double {
            speed.y -= GlassFall.gravity * step
            speed *= exp(-0.6 * step)
            // The edge of the screen is narrow, and what falls comes to it. Only what flies at the viewer falls past it.
            if speed.y < 0, !isNear { speed.z += ((ledge - place.z) * 90 - speed.z * 14) * step }
            place += speed * step
            let fast = simd_length(spin)
            if fast > 1e-6 { turn = simd_normalize(simd_quatd(angle: fast * step, axis: spin / fast) * turn) }
            guard place.y < reach * 1.5, place.z < 60, place.y > -reach else { return 0 }
            // A plate does not stay on its edge, it falls over.
            if isDown, place.y < reach {
                let front = turn.act(SIMD3(0, 0, 1)), up = simd_dot(front, floor) < 0 ? -front : front
                spin += simd_cross(up, floor) * 240 * step
            }
            // Leaning, it stands on its front side, and that must not be under the screen.
            var arm = SIMD3<Double>.zero, depth = 0.0
            let height = place.y * floor.y - reach * 0.7 * simd_length(SIMD2(floor.x, floor.z))
            for corner in corners {
                let point = turn.act(corner), over = simd_dot(point, floor) + height
                if over < depth { (arm, depth) = (point, over) }
            }
            guard depth < 0 else { return 0 }
            isDown = true
            place.y -= depth / floor.y * 0.5
            let along = speed + simd_cross(spin, arm), down = simd_dot(along, floor)
            var hard = 0.0
            if down < 0 {
                hard = -down
                let push = hard * (1 + (hard > 110 ? bounce : 0)) / resistance(arm, floor)
                kick(floor * push, arm)
                let aside = along - floor * down, slide = simd_length(aside)
                if slide > 1e-6 { let back = -aside / slide; kick(back * min(slide / resistance(arm, back), 0.45 * push), arm) }
            }
            spin *= exp(-9 * step)
            speed *= SIMD3(exp(-3 * step), 1, exp(-3 * step))
            if simd_length(spin) > 45 { spin *= 45 / simd_length(spin) }
            return hard
        }

        private func turned(_ by: SIMD3<Double>) -> SIMD3<Double> { turn.act(turn.inverse.act(by) / inertia) }
        private func resistance(_ arm: SIMD3<Double>, _ way: SIMD3<Double>) -> Double { 1 + simd_dot(simd_cross(turned(simd_cross(arm, way)), arm), way) }
        private mutating func kick(_ push: SIMD3<Double>, _ arm: SIMD3<Double>) {
            speed += push
            spin += turned(simd_cross(arm, push))
        }
    }

    /// A piece hits the edge of the screen: which one, when in the slowed time, how hard, how large it is and where.
    struct Hit {
        let piece: Int, time: Double, speed: Double, size: Double, side: Double
    }

    // MARK: Shapes

    /// The corners of a piece counterclockwise, and how bright the crack is that begins in each of them. Zero is the border of the icon.
    private typealias Shape = [(corner: SIMD2<Double>, crack: Double)]

    /// A few long cracks run from the hit through the whole icon, and what is between them breaks on, the closer to the hit the smaller.
    /// They all go past the middle of the icon: the largest piece still shows what it was.
    private static func shatter(_ outline: [SIMD2<Double>], from hit: SIMD2<Double>, side: Double, weight: Double) -> [Shape] {
        let up = atan2(-hit.y, -hit.x), hand = Bool.random() ? 1.0 : -1.0
        let turns: [Double] = [.random(in: 0.15...0.26), .random(in: -0.32 ... -0.16), .random(in: 0.46...0.62), .random(in: -0.66 ... -0.48)]
        var left: [Shape] = [outline.map { ($0, 0) }], done: [Shape] = []
        for (index, turn) in turns.prefix(weight < 0.35 ? 3 : 4).enumerated() {
            let angle = up + hand * turn, way = SIMD2(cos(angle), sin(angle))
            left = left.flatMap { split($0, through: hit, along: way, crack: index < 3 ? 1 : 0.55) }
        }
        // The largest one does not reach down to the hit, or it would stay there like a nail.
        if let main = left.firstIndex(where: { isInside(.zero, $0) }) {
            let angle = up + .pi / 2 + Double.random(in: -0.35...0.35), below = hit - simd_normalize(hit) * (side * Double.random(in: 0.22...0.30))
            left.replaceSubrange(main...main, with: split(left[main], through: below, along: SIMD2(cos(angle), sin(angle)), crack: 0.6))
        }
        while let shape = left.popLast() {
            let middle = middle(shape), away = middle - hit, isMain = isInside(.zero, shape)
            let usual: Double = 0.036 - 0.014 * weight + (0.38 - 0.07 * weight) * simd_length(away) / side, goal: Double = isMain ? 0.31 : usual * Double.random(in: 0.85...1.3)
            guard area(shape).squareRoot() / side > goal else { done.append(shape); continue }
            // It breaks across where it is long. The pieces are a little longer along the way of the crack.
            let out = simd_normalize(away), aside = SIMD2(-out.y, out.x), isLong = width(shape, out) > width(shape, aside) * 1.5
            var best: (halves: [Shape], thin: Double)?
            for _ in 0..<8 {
                let turn = Double.random(in: -0.55...0.55), way = simd_quatd(angle: turn, axis: SIMD3(0, 0, 1)).act(SIMD3(isLong ? aside : out, 0)), along = SIMD2(way.x, way.y), across = SIMD2(-along.y, along.x)
                var through = middle + across * (width(shape, across) * Double.random(in: -0.16...0.16))
                let past = simd_dot(through, across), room = side * 0.13
                if isMain, abs(past) < room { through += across * ((past < 0 ? -room : room) - past) }
                let halves = split(shape, through: through, along: along, crack: .random(in: 0.35...0.55)), thin = halves.map(self.thin).max()!
                if halves.count == 2, thin < best?.thin ?? .infinity { best = (halves, thin) }
            }
            if let best { left += best.halves } else { done.append(shape) }
        }
        return done.filter { area($0) > 3 }
    }

    /// Both halves of a shape on the sides of a line.
    private static func split(_ shape: Shape, through point: SIMD2<Double>, along way: SIMD2<Double>, crack: Double) -> [Shape] {
        [SIMD2(-way.y, way.x), SIMD2(way.y, -way.x)].compactMap { across in
            var half: Shape = []
            for (index, (corner, own)) in shape.enumerated() {
                let next = shape[(index + 1) % shape.count].corner, here = simd_dot(corner - point, across), there = simd_dot(next - point, across)
                if here >= 0 { half.append((corner, own)) }
                if (here >= 0) != (there >= 0) { half.append((corner + (next - corner) * (here / (here - there)), here >= 0 ? crack : own)) }
            }
            // Points that fell together make no side.
            half = half.indices.filter { simd_length(half[$0].corner - half[($0 + 1) % half.count].corner) > 0.02 }.map { half[$0] }
            return half.count > 2 ? half : nil
        }
    }

    private static func sides(_ shape: Shape) -> Zip2Sequence<Shape, ArraySlice<Shape.Element>> { zip(shape, shape.dropFirst() + shape.prefix(1)) }

    private static func area(_ shape: Shape) -> Double { sides(shape).reduce(0) { $0 + simd_cross($1.0.corner, $1.1.corner).z } / 2 }

    private static func middle(_ shape: Shape) -> SIMD2<Double> {
        let first = shape[0].corner
        var sum = SIMD2<Double>.zero, whole = 0.0
        for (a, b) in sides(shape) {
            let one = simd_cross(a.corner - first, b.corner - first).z
            sum += (a.corner + b.corner - 2 * first) * one / 3
            whole += one
        }
        return first + sum / whole
    }

    private static func isInside(_ point: SIMD2<Double>, _ shape: Shape) -> Bool { sides(shape).allSatisfy { simd_cross($1.corner - $0.corner, point - $0.corner).z >= 0 } }

    private static func width(_ shape: Shape, _ way: SIMD2<Double>) -> Double { width(shape.map(\.corner), way) }

    private static func width(_ points: [SIMD2<Double>], _ way: SIMD2<Double>) -> Double {
        let along = points.map { simd_dot($0, way) }
        return along.max()! - along.min()!
    }

    /// How many times longer than wide it is.
    private static func thin(_ shape: Shape) -> Double {
        let widths = (0..<12).map { index in width(shape, SIMD2(cos(Double(index) * .pi / 12), sin(Double(index) * .pi / 12))) }
        return widths.max()! / max(0.01, widths.min()!)
    }

    /// A plate of glass in this shape: two faces and the sides between them.
    private static func build(_ shape: Shape, middle: SIMD2<Double>, thickness: Double, outline: [SIMD2<Double>], into glass: inout Glass) {
        let half = thickness / 2, index = UInt32(glass.plates.count)
        var corners: [Corner] = [], turns: [(out: SIMD2<Float>, distance: Float)] = []
        func add(_ point: SIMD2<Double>, _ z: Double, _ normal: SIMD3<Double>, _ edge: SIMD2<Double>, _ distance: Double, _ crack: Double, _ kind: Float) {
            let place = point - middle
            corners.append(Corner(place: (Float(place.x), Float(place.y), Float(z)), normal: (Float(normal.x), Float(normal.y), Float(normal.z)), flat: (Float(point.x), Float(point.y)),
                                  edge: (Float(edge.x), Float(edge.y), Float(distance)), crack: Float(crack), kind: kind, piece: index))
        }
        for (first, second) in sides(shape) {
            let (a, b, crack) = (first.corner, second.corner, first.crack), along = simd_normalize(b - a), out = SIMD2(along.y, -along.x), distance = simd_dot(a - middle, out)
            turns.append((SIMD2<Float>(out), Float(distance)))
            for (z, kind) in [(half, Float(0)), (-half, Float(1))] {
                let normal = SIMD3(0, 0, z > 0 ? 1.0 : -1.0)
                add(middle, z, normal, out, distance, crack, kind)
                add(z > 0 ? a : b, z, normal, out, 0, crack, kind)
                add(z > 0 ? b : a, z, normal, out, 0, crack, kind)
            }
            let (from, to) = crack == 0 ? (Self.normal(at: a, outline), Self.normal(at: b, outline)) : (out, out)
            for (point, z, side) in [(a, half, from), (a, -half, from), (b, half, to), (b, half, to), (a, -half, from), (b, -half, to)] {
                add(point, z, SIMD3(side.x, side.y, 0), out, half - abs(z), crack, 2)
            }
        }
        glass.plates.append((glass.corners.count, turns))
        glass.corners += corners
    }

    /// The border of an icon is round, so its light has no steps.
    private static func normal(at point: SIMD2<Double>, _ outline: [SIMD2<Double>]) -> SIMD2<Double> {
        let near = outline.indices.min { simd_length_squared(outline[$0] - point) < simd_length_squared(outline[$1] - point) }!, count = outline.count
        let along = outline[(near + 1) % count] - outline[(near + count - 1) % count]
        return simd_normalize(SIMD2(along.y, -along.x))
    }
}

extension GlassScene {
    /// The border of what is drawn in a picture, as parts of its side from its middle, counterclockwise. Always convex: glass has no holes.
    static func outline(of picture: CGImage) -> [SIMD2<Double>] {
        let size = 256, count = 360
        var shades = [UInt8](repeating: 0, count: size * size)
        shades.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?
                .draw(picture, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        func shade(_ x: Double, _ y: Double) -> Double {
            let column = (x + 0.5) * Double(size) - 0.5, row = (0.5 - y) * Double(size) - 0.5, i = Int(column.rounded(.down)), j = Int(row.rounded(.down))
            func one(_ i: Int, _ j: Int) -> Double { (0..<size).contains(i) && (0..<size).contains(j) ? Double(shades[j * size + i]) : 0 }
            let (u, v) = (column - Double(i), row - Double(j))
            return (one(i, j) * (1 - u) + one(i + 1, j) * u) * (1 - v) + (one(i, j + 1) * (1 - u) + one(i + 1, j + 1) * u) * v
        }
        let points = (0..<count).map { index -> SIMD2<Double> in
            let angle = Double(index) / Double(count) * 2 * .pi, way = SIMD2(cos(angle), sin(angle))
            var radius = 0.71
            // From the outside in, so that the hole of a ring does not matter.
            while radius > 0.12, shade(way.x * radius, way.y * radius) < 150 { radius -= 0.004 }
            let out = shade(way.x * (radius + 0.004), way.y * (radius + 0.004)), here = shade(way.x * radius, way.y * radius)
            return way * (radius + (here > out ? 0.004 * min(1, max(0, (here - 150) / (here - out))) : 0))
        }
        return hull(points)
    }

    private static func hull(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let points = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var line: [SIMD2<Double>] = []
            for point in points {
                while line.count > 1, simd_cross(line[line.count - 1] - line[line.count - 2], point - line[line.count - 1]).z <= 1e-7 { line.removeLast() }
                line.append(point)
            }
            return line.dropLast()
        }
        return half(points) + half(points.reversed())
    }
}

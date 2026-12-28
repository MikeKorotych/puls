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
    let whole: [Corner], corners: [Corner], pieces: [Piece], hits: [Hit]
    /// How hard the hit was.
    let force: Double

    var weight: Double { fall.weight }
    var hit: Double { fall.hit }

    struct Corner {
        var place: (Float, Float, Float), normal: (Float, Float, Float), flat: (Float, Float), edge: (Float, Float, Float), rim: Float, kind: Float, piece: UInt32
    }

    struct Pose {
        var place: SIMD4<Float>, turn: SIMD4<Float>, about: SIMD4<Float>
    }

    struct Piece {
        /// Its middle in the icon.
        let middle: SIMD2<Double>, chance: Double
        /// When the light that takes the pieces away comes to it.
        var gone = 0.0
        /// 120 times a second of the slowed time, from the hit on.
        var way: [GlassFall.Moment] = []
    }

    /// The moment of the hit is stretched: the icon stops dead, the cracks run through it while it is still whole, and the pieces
    /// float apart before the time goes on.
    struct Clock: Sendable {
        let still: Double, cracks: Double, float: Double

        init(weight: Double) {
            still = 0.018 + 0.030 * weight
            cracks = 0.055 + 0.075 * weight
            float = 0.13 + 0.25 * weight
        }

        /// How far the cracks are, from 0 to 1.
        func cracked(_ time: Double) -> Double {
            let part = max(0, min(1, (time - still) / cracks))
            return part * (1.6 - 0.6 * part)
        }

        /// Seconds that have passed for the pieces.
        func slowed(_ time: Double) -> Double {
            let start = still + cracks * 0.85, time = time - start
            guard time > 0 else { return 0 }
            // The pace grows from almost nothing to full with the third power, and this is its sum.
            let low = 0.10, part = min(1, time / float)
            return float * (low * part + (1 - low) * pow(part, 4) / 4) + max(0, time - float)
        }

        /// How fast the time goes, from almost nothing to 1.
        func pace(_ time: Double) -> Double { max(0.10, min(1, (slowed(time + 0.004) - slowed(time)) / 0.004)) }

        /// When so many slowed seconds have passed.
        func real(_ slowed: Double) -> Double {
            var from = still + cracks * 0.85, to = from + float + slowed
            for _ in 0..<40 {
                let middle = (from + to) / 2
                if self.slowed(middle) < slowed { from = middle } else { to = middle }
            }
            return to
        }
    }

    init(_ fall: GlassFall) {
        self.fall = fall
        let weight = fall.weight, side = fall.side, thickness = fall.thickness, around = fall.around, touch = fall.touch, speed = fall.speed, end = fall.icon(at: fall.hit)
        clock = Clock(weight: weight)
        rest = 1.35 + 0.60 * weight
        // Small things do not throw their pieces as far as large ones.
        let force = (min(1900, simd_length(speed)) * (0.62 + 0.38 * weight) + 250) * side / 105
        self.force = force

        var whole: [Corner] = [], corners: [Corner] = [], pieces: [Piece] = [], hits: [Hit] = []
        Self.build(around, middle: SIMD2(0, 0), thickness: thickness, outline: around, index: 0, into: &whole)
        let shapes = Self.web(around: touch, size: side, rays: 9 + Int(4 * weight), rings: weight < 0.35 ? [0.16, 0.42] : [0.11, 0.27, 0.52]).compactMap { Self.cut($0, by: around) }
        let middles = shapes.map { $0.reduce(SIMD2(0, 0), +) / Double($0.count) }, sizes = zip(shapes, middles).map { shape, middle in shape.map { simd_length($0 - middle) }.max()! }
        // A few come at the viewer: not the smallest, those would not be seen, and not the ones that everybody looks at.
        let near = Set(shapes.indices.filter { sizes[$0] > side * 0.10 && sizes[$0] < side * 0.24 }.shuffled().prefix(1 + Int(2.4 * weight)))
        for (index, shape) in shapes.enumerated() where sizes[index] > 1.2 {
            let middle = middles[index], size = sizes[index]
            Self.build(shape, middle: middle, thickness: thickness, outline: around, index: UInt32(pieces.count), into: &corners)
            let away = end.turn.act(SIMD3(middle.x - touch.x, middle.y - touch.y, 0)), distance = max(1, simd_length(away)), part = min(1, distance / side)
            // Near the hit everything is thrown to the sides. What is far away does not know yet that it is broken, and falls on.
            let close = max(0.28, 1.15 - part), lazy = 1.2 - min(1, size / side * 2.2) * 0.75, push = force * Double.random(in: 0.24...0.62) * close * lazy
            let still = 0.04 + 0.42 * part * part
            var thing = Thing(shape.map { $0 - middle }, thickness: thickness, place: SIMD3(end.place.x - fall.place.x, end.place.y, 0) + end.turn.act(SIMD3(middle.x, middle.y, -thickness / 2)), turn: end.turn)
            let aside: Double = away.x / distance * push * 1.15 + speed.x * Double.random(in: 0.2...0.45)
            let up: Double = max(-0.1, away.y / distance) * push + force * Double.random(in: 0.05...0.24) * close + speed.y * still
            thing.speed = SIMD3(aside, up, force * Double.random(in: -0.26...0.03))
            if near.contains(index) { thing.speed = SIMD3(aside * 0.5, force * Double.random(in: 0.30...0.46), force * Double.random(in: 0.62...0.95)) }
            let axis = SIMD3<Double>(.random(in: -1...1), .random(in: -1...1), .random(in: -0.5...0.5))
            thing.spin = simd_normalize(axis) * Double.random(in: 4...15) * lazy
            var piece = Piece(middle: middle, chance: .random(in: 0...1))
            let (way, landed) = thing.way(for: clock.slowed(rest), weight: weight)
            piece.way = way
            piece.gone = min(1, abs(piece.way.last!.place.x) / Self.reach) * Self.sweep + .random(in: 0...0.03)
            let end = clock.slowed(rest - Self.ending + piece.gone)
            hits += landed.filter { $0.time < end }.map { Hit(piece: pieces.count, time: $0.time, speed: $0.speed, size: $0.size, side: $0.side) }
            pieces.append(piece)
        }
        (self.whole, self.corners, self.pieces, self.hits) = (whole, corners, pieces, hits)
    }

    /// At the end a light runs from the place of the hit to both sides, and takes along what lies there: how far and how long, and how long everything takes.
    static let reach = 460.0, sweep = 0.26, ending = 0.62

    /// Splinters too small to be cut out of the icon.
    var dust: Int { 160 + Int(700 * weight) }

    struct Spark {
        var place: SIMD4<Float>, about: SIMD4<Float>
    }

    /// What flies up from the pieces when the light takes them.
    func sparks() -> [Spark] {
        pieces.flatMap { piece -> [Spark] in
            let since = rest - Self.ending + piece.gone, time = clock.slowed(since), at = piece.way[min(piece.way.count - 1, Int(time * 120))]
            guard at.place.y < 60, at.place.y > -10, abs(at.place.z) < 90 else { return [] }
            return (0..<4).map { _ in
                let away = SIMD3(Double.random(in: -9...9), Double.random(in: 0...5), Double.random(in: -4...4))
                return Spark(place: SIMD4(SIMD3<Float>(at.place + away), Float(time + .random(in: 0.02...0.16))), about: SIMD4(.random(in: 0...1), .random(in: 0...1), .random(in: 0...1), at.place.x < 0 ? -1 : 1))
            }
        }
    }

    // MARK: At a moment

    /// Whether it is still one plate.
    func isWhole(at time: Double) -> Bool { time <= hit + clock.still }

    /// The plate or all its pieces, zero is under the hit.
    func poses(at time: Double) -> [Pose] {
        if isWhole(at: time) {
            let icon = fall.icon(at: time), place = icon.place - SIMD3(fall.place.x, 0, 0) - icon.turn.act(SIMD3(0, 0, fall.thickness / 2))
            return [Pose(place: SIMD4(SIMD3<Float>(place), 0), turn: SIMD4<Float>(icon.turn.vector), about: .zero)]
        }
        let at = clock.slowed(time - hit) * 120
        return pieces.map { piece in
            let index = min(piece.way.count - 2, Int(at)), moment = piece.way[index].toward(piece.way[index + 1], min(1, at - Double(index)))
            return Pose(place: SIMD4(SIMD3<Float>(moment.place), 0), turn: SIMD4<Float>(moment.turn.vector), about: SIMD4(Float(piece.chance), 0, Float(piece.gone), 0))
        }
    }

    // MARK: Motion

    /// A plate of glass in the air: it turns, falls, hits the edge of the screen with its corners and rocks until it lies.
    private struct Thing {
        var place: SIMD3<Double>, turn: simd_quatd, speed = SIMD3<Double>.zero, spin = SIMD3<Double>.zero
        /// Its corners from the middle, and how hard it is to turn around its own axes.
        let corners: [SIMD3<Double>], inertia: SIMD3<Double>, reach: Double

        init(_ shape: [SIMD2<Double>], thickness: Double, place: SIMD3<Double>, turn: simd_quatd) {
            (self.place, self.turn) = (place, turn)
            corners = shape.flatMap { [SIMD3($0.x, $0.y, thickness / 2), SIMD3($0.x, $0.y, -thickness / 2)] }
            reach = corners.map(simd_length).max()!
            let half = SIMD3(GlassScene.width(shape, 0), GlassScene.width(shape, 1), thickness) / 2, square = half * half
            inertia = SIMD3(square.y + square.z, square.x + square.z, square.x + square.y) / 3
        }

        /// 120 places a second, and the hits on the way.
        func way(for time: Double, weight: Double) -> (moments: [GlassFall.Moment], hits: [Hit]) {
            var thing = self, hits: [Hit] = []
            // What is heavy jumps less.
            let bounce = Double.random(in: 0.22...0.46) * (1 - 0.3 * weight), steps = 6, step = 1.0 / 120 / Double(steps)
            // It does not lie quite flat: there are splinters under it, so its colour can be seen.
            let lean = simd_normalize(SIMD3(Double.random(in: -0.4...0.4), 1, Double.random(in: 0.2...0.8)))
            let moments = (0...(Int(time * 120) + 2)).map { index in
                let moment = GlassFall.Moment(place: thing.place, turn: thing.turn), part = max(0, min(1, Double(index) / 120 / 0.3 - 0.15))
                let floor = simd_normalize(SIMD3(0, 1, 0) * (1 - part) + lean * part)
                var strongest = 0.0
                for _ in 0..<steps { strongest = max(strongest, thing.move(step, bounce: bounce, floor: floor)) }
                if strongest > 60, index > 3 { hits.append(Hit(piece: 0, time: Double(index) / 120, speed: strongest, size: reach, side: thing.place.x)) }
                return moment
            }
            return (moments, hits)
        }

        /// Returns how hard it hit.
        private mutating func move(_ step: Double, bounce: Double, floor: SIMD3<Double>) -> Double {
            speed.y -= 2600 * step
            speed *= exp(-0.6 * step)
            place += speed * step
            let fast = simd_length(spin)
            if fast > 1e-6 { turn = simd_normalize(simd_quatd(angle: fast * step, axis: spin / fast) * turn) }
            // In front of the edge of the screen there is nothing to lie on.
            guard place.y < reach * 1.5, place.z < 40, place.y > -reach else { return 0 }
            var arm = SIMD3<Double>.zero, depth = 0.0
            for corner in corners {
                let point = turn.act(corner), over = simd_dot(point, floor) + place.y * floor.y
                if over < depth { (arm, depth) = (point, over) }
            }
            guard depth < 0 else { return 0 }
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
            spin *= exp(-5 * step)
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

    /// Rays from the hit crossed by rings, all of it uneven.
    private static func web(around hit: SIMD2<Double>, size: Double, rays count: Int, rings radii: [Double]) -> [[SIMD2<Double>]] {
        let up = atan2(-hit.y, -hit.x), step = (Double.pi + 0.5) / Double(count), first = up - .pi / 2 - 0.25
        let rays = (0...count).map { first + (Double($0) + ($0 == 0 || $0 == count ? 0 : .random(in: -0.3...0.3))) * step }
        func at(_ angle: Double, _ radius: Double) -> SIMD2<Double> { hit + SIMD2(cos(angle), sin(angle)) * radius * size }
        let rings = radii.map { radius in rays.map { at($0, radius * .random(in: 0.76...1.24)) } } + [rays.map { at($0, 2.6) }]
        var cells: [[SIMD2<Double>]] = []
        for ray in 0..<count {
            let next = ray + 1
            // Not every ring goes through: between some rays there are long blades.
            let own = rings.indices.filter { $0 == 0 || $0 == rings.count - 1 || Double.random(in: 0...1) < 0.62 }.map { rings[$0] }
            cells.append([hit, own[0][ray], own[0][next]])
            for (inner, outer) in zip(own, own.dropFirst()) {
                let corners = [inner[ray], outer[ray], outer[next], inner[next]]
                switch Int.random(in: 0..<7) {
                case 0, 1: cells.append(corners)
                case 2, 3, 4: cells += [[corners[0], corners[1], corners[2]], [corners[0], corners[2], corners[3]]]
                default: cells += [[corners[0], corners[1], corners[3]], [corners[1], corners[2], corners[3]]]
                }
            }
        }
        return cells
    }

    /// What of the shape is inside the outline, side by side.
    private static func cut(_ shape: [SIMD2<Double>], by outline: [SIMD2<Double>]) -> [SIMD2<Double>]? {
        var shape = shape
        for (from, to) in zip(outline, outline.dropFirst() + outline.prefix(1)) {
            let along = to - from, inward = SIMD2(-along.y, along.x)
            func depth(_ point: SIMD2<Double>) -> Double { simd_dot(point - from, inward) }
            guard shape.contains(where: { depth($0) < 0 }) else { continue }
            shape = zip(shape, shape.dropFirst() + shape.prefix(1)).flatMap { a, b -> [SIMD2<Double>] in
                let (x, y) = (depth(a), depth(b))
                return (x >= 0 ? [a] : []) + ((x >= 0) != (y >= 0) ? [a + (b - a) * (x / (x - y))] : [])
            }
            if shape.count < 3 { return nil }
        }
        // Points that fell together make no side.
        shape = zip(shape, shape.dropFirst() + shape.prefix(1)).filter { simd_length($0 - $1) > 0.02 }.map(\.0)
        return shape.count > 2 ? shape : nil
    }

    private static func width(_ shape: [SIMD2<Double>], _ axis: Int) -> Double { shape.map { $0[axis] }.max()! - shape.map { $0[axis] }.min()! }

    /// A plate of glass in this shape: two faces and the sides between them.
    private static func build(_ shape: [SIMD2<Double>], middle: SIMD2<Double>, thickness: Double, outline: [SIMD2<Double>], index: UInt32, into corners: inout [Corner]) {
        let area = zip(shape, shape.dropFirst() + shape.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        let shape = area < 0 ? shape.reversed() : shape
        func add(_ point: SIMD2<Double>, _ z: Double, _ normal: SIMD3<Double>, _ edge: SIMD2<Double>, _ distance: Double, _ rim: Bool, _ kind: Float) {
            let place = point - middle
            corners.append(Corner(place: (Float(place.x), Float(place.y), Float(z)), normal: (Float(normal.x), Float(normal.y), Float(normal.z)), flat: (Float(point.x), Float(point.y)),
                                  edge: (Float(edge.x), Float(edge.y), Float(distance)), rim: rim ? 1 : 0, kind: kind, piece: index))
        }
        for (a, b) in zip(shape, shape.dropFirst() + shape.prefix(1)) {
            let along = simd_normalize(b - a), out = SIMD2(along.y, -along.x), distance = abs(simd_dot(middle - a, out)), half = thickness / 2
            let rim = depth((a + b) / 2, outline) < 0.03
            for (z, kind) in [(half, Float(0)), (-half, Float(1))] {
                let normal = SIMD3(0, 0, z > 0 ? 1.0 : -1.0)
                add(middle, z, normal, out, distance, rim, kind)
                add(z > 0 ? a : b, z, normal, out, 0, rim, kind)
                add(z > 0 ? b : a, z, normal, out, 0, rim, kind)
            }
            let (first, second) = rim ? (Self.normal(at: a, outline), Self.normal(at: b, outline)) : (out, out)
            for (point, z, side) in [(a, half, first), (a, -half, first), (b, half, second), (b, half, second), (a, -half, first), (b, -half, second)] {
                add(point, z, SIMD3(side.x, side.y, 0), out, half - abs(z), rim, 2)
            }
        }
    }

    private static func depth(_ point: SIMD2<Double>, _ outline: [SIMD2<Double>]) -> Double {
        zip(outline, outline.dropFirst() + outline.prefix(1)).map { a, b in abs(simd_dot(point - a, simd_normalize(SIMD2(-(b - a).y, (b - a).x)))) }.min()!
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

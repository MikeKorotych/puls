import CoreGraphics
import Metal
import simd
import Testing
@testable import Puls

private let room = CGSize(width: 1440, height: 900)
/// A square with round corners, like the icons of macOS.
private let square: [SIMD2<Double>] = (0..<72).map {
    let angle = Double($0) / 72 * 2 * .pi, (x, y) = (cos(angle), sin(angle))
    return SIMD2(x, y) * 0.40 / pow(pow(abs(x), 5) + pow(abs(y), 5), 0.2)
}

private func fall(from start: CGPoint = CGPoint(x: 700, y: 430), speed: CGVector = .zero, memory: Double = 2) -> GlassFall {
    GlassFall(outline: square, side: 80, from: start, speed: speed, tilt: 0.1, memory: memory, room: room)
}

private func area(_ shape: [SIMD2<Double>]) -> Double {
    zip(shape, shape.dropFirst() + shape.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y } / 2
}

@Suite("An app falls") struct FallTests {
    @Test("Let go calmly, it falls straight down from where the hand was") func calm() {
        let fall = fall(), first = fall.icon(at: 0), soon = fall.icon(at: 0.1)
        #expect(first.place.x == 700 && first.place.y == 430)
        #expect(soon.place.x == 700 && (412.0..<430).contains(soon.place.y))
        #expect((0.4...0.65).contains(fall.hit))
    }

    @Test("Let go right at the edge, it breaks there and then") func low() {
        let fall = fall(from: CGPoint(x: 700, y: 12))
        #expect(fall.hit == 0 && fall.icon(at: 0).place.y > 20)
        #expect(GlassScene(fall).poses(at: 0.5, isWhole: false).allSatisfy { $0.place.x.isFinite && $0.place.y.isFinite })
    }

    @Test("Thrown, it flies on at once") func thrown() {
        let fall = fall(speed: CGVector(dx: 1200, dy: 300))
        #expect(fall.icon(at: 0.1).place.x > 790)
        #expect(fall.hit < 0.8)
    }

    @Test("It hits the edge of the screen with its lowest corner", arguments: [0.05, 2, 9]) func hit(memory: Double) {
        let fall = fall(memory: memory), icon = fall.icon(at: fall.hit)
        let lowest = fall.around.map { icon.turn.act(SIMD3($0.x, $0.y, 0)).y + icon.place.y }.min()!
        #expect(abs(lowest) < 0.5)
    }

    @Test("It stays on the screen, however hard it is thrown", arguments: [-6000.0, 6000]) func edge(speed: Double) {
        let fall = fall(from: CGPoint(x: speed < 0 ? 90 : 1350, y: 800), speed: CGVector(dx: speed, dy: 0))
        for time in stride(from: 0, through: fall.hit, by: 0.02) { #expect((20.0...1420).contains(fall.icon(at: time).place.x)) }
    }

    @Test("What held more memory breaks harder and longer") func weight() {
        let light = GlassScene(fall(memory: 0.1)), heavy = GlassScene(fall(memory: 8))
        #expect(light.weight < 0.2 && heavy.weight == 1)
        #expect(heavy.rest > light.rest && heavy.force > light.force && heavy.pieces.count > light.pieces.count)
    }
}

@Suite("It breaks like glass") struct SceneTests {
    @Test("The slowed time only goes forward, and it can be turned back", arguments: [0.0, 0.5, 1]) func clock(weight: Double) {
        let clock = GlassScene.Clock(weight: weight), times = stride(from: 0, to: 2, by: 0.01).map(clock.slowed)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(clock.cracked(clock.still) == 0 && clock.cracked(clock.snap) == 1 && clock.slowed(clock.snap) == 0)
        for slowed in [0.01, 0.1, 0.7] { #expect(abs(clock.slowed(clock.real(slowed)) - slowed) < 1e-6) }
    }

    @Test("It bursts at full speed, hangs in the air, and falls at full speed", arguments: [0.0, 0.5, 1]) func hanging(weight: Double) {
        let clock = GlassScene.Clock(weight: weight), hanging = clock.snap + clock.burst + clock.brake
        #expect(clock.pace(clock.snap + 0.03) == 1 && clock.pace(hanging + clock.hang / 2) < 0.12 && clock.pace(clock.over + 0.01) == 1)
        // The heavier the app, the longer it is.
        #expect(clock.hang > (weight == 1 ? 0.3 : 0.1) && clock.over < 0.8)
    }

    @Test("The pieces are the whole icon, nothing is missing and nothing is twice") func pieces() {
        let scene = GlassScene(fall())
        for (glass, count) in [(scene.whole, 1), (scene.broken, scene.pieces.count)] {
            // The front of every plate: triangles from its middle, one after the other.
            let fronts = stride(from: 0, to: glass.corners.count, by: 3).filter { glass.corners[$0].kind == 0 }.map { first in
                abs(area(glass.corners[first..<first + 3].map { SIMD2(Double($0.flat.0), Double($0.flat.1)) }))
            }
            #expect(glass.plates.count == count && abs(fronts.reduce(0, +) / area(scene.fall.around) - 1) < 0.01)
        }
    }

    @Test("The largest piece shows the middle of the icon: there everybody sees what it was") func main() throws {
        for _ in 0..<8 {
            let scene = GlassScene(fall(memory: .random(in: 0.05...9)))
            let sizes = scene.broken.plates.map { plate in
                plate.sides.indices.reduce(0) { sum, side in sum + abs(area(scene.broken.corners[plate.first + side * 12..<plate.first + side * 12 + 3].map { SIMD2(Double($0.flat.0), Double($0.flat.1)) })) }
            }
            let middle = try #require(scene.pieces.indices.min { simd_length(scene.pieces[$0].middle) < simd_length(scene.pieces[$1].middle) })
            #expect(sizes[middle] > scene.fall.side * scene.fall.side * 0.03 && sizes.count > 15)
        }
    }

    @Test("Every side of every piece is drawn once, and the nearest piece last") func order() throws {
        let scene = GlassScene(fall()), eye = SIMD3<Float>(0, 180, 900)
        for time in [0, scene.hit, scene.hit + scene.clock.snap + 0.1, scene.hit + scene.rest] {
            let isWhole = scene.isWhole(at: time), glass = isWhole ? scene.whole : scene.broken, order = scene.order(at: time, eye: eye)
            #expect(order.sorted() == (0..<UInt32(glass.corners.count)).map(\.self))
            let far = scene.poses(at: time, isWhole: isWhole).map { simd_length(SIMD3($0.place.x, $0.place.y, $0.place.z) - eye) }
            #expect(far[Int(glass.corners[Int(try #require(order.last))].piece)] == far.min())
        }
    }

    @Test("Before the cracks it is one plate, then every piece goes its own way") func poses() {
        let scene = GlassScene(fall())
        #expect(scene.isWhole(at: 0) && scene.isWhole(at: scene.hit) && !scene.isWhole(at: scene.hit + scene.clock.still + 0.001))
        #expect(scene.poses(at: 0, isWhole: true).count == 1 && scene.poses(at: scene.hit + scene.clock.still + 0.001, isWhole: false).count == scene.pieces.count)
        #expect(scene.poses(at: scene.hit + scene.rest, isWhole: false).allSatisfy { $0.place.x.isFinite && $0.turn.x.isFinite })
    }

    @Test("At the end the pieces lie on the edge of the screen") func lying() {
        let scene = GlassScene(fall()), last = scene.poses(at: scene.hit + scene.rest - GlassScene.ending, isWhole: false)
        // What comes at the viewer falls past the edge, and that is only a small part.
        let low = last.filter { $0.place.z < 40 && $0.place.y < 60 && $0.place.y > -8 }
        #expect(Double(low.count) > Double(last.count) * 0.65)
    }

    @Test("Every hit that is heard is seen") func hits() {
        let scene = GlassScene(fall(memory: 8)), end = scene.rest - GlassScene.ending
        #expect(scene.hits.count > 40)
        #expect(scene.hits.allSatisfy { scene.clock.real($0.time) < end + scene.pieces[$0.piece].gone + 0.01 })
    }

    @Test("When the graphics are busy, a frame gets simpler until it comes in time, and then better again") func effort() {
        // Six times slower than it should be, a frame of full quality takes 24 of the 16.7 ms it has.
        var effort = 1.0, took = 0.0, late = 0
        for index in 0..<120 {
            effort = GlassShow.effort(effort, took: took, of: 1 / 60)
            took = (0.001 + 0.023 * effort) * (index < 60 ? 1 : 1.0 / 6)
            if index > 2, took > 1.0 / 60 { late += 1 }
        }
        #expect(late == 0 && effort == 1)
        #expect(GlassShow.effort(1, took: 0.004, of: 1 / 60) == 1 && GlassShow.effort(0.2, took: 1, of: 1 / 60) == 0.2)
    }

    @Test("The outline of a picture goes around it") func outline() throws {
        let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.fillEllipse(in: CGRect(x: 40, y: 40, width: 120, height: 120))
        let outline = GlassScene.outline(of: try #require(context.makeImage()))
        #expect(abs(area(outline) - .pi * 0.3 * 0.3) < 0.004)
        #expect(outline.allSatisfy { abs(simd_length($0) - 0.3) < 0.01 })
    }

    @Test("The shader is understood by the graphics of this Mac", .enabled(if: MTLCreateSystemDefaultDevice() != nil)) func shader() throws {
        _ = try GlassRenderer(device: try #require(MTLCreateSystemDefaultDevice()), output: .rgba16Float)
    }
}

@Suite("It is afraid of heights") struct FearTests {
    /// Held for a while at this height.
    private func held(_ height: Double, isOut: Bool = true, speed: Double = 0) -> (fear: Fear, shake: Double) {
        var fear = Fear(), most = 0.0
        for index in 0..<240 {
            fear.step(1.0 / 60, at: SIMD2(400 + speed * Double(index) / 60, height), height: height, isOut: isOut)
            if index > 120 { most = max(most, abs(fear.shake.x)) }
        }
        return (fear, most)
    }

    @Test("Over the panel it is calm") func calm() {
        let (fear, shake) = held(600, isOut: false)
        #expect(shake == 0 && fear.lift == 0 && fear.tilt == 0)
    }

    @Test("Over the edge it trembles, high up more than down there") func height() {
        let much = held(800).shake, little = held(60).shake
        #expect(much > 1 && much < 4 && little < much * 0.5)
    }

    @Test("Taken over the edge it flinches: it pulls itself up at once, and only a little") func flinch() {
        var fear = Fear(), most = 0.0
        for index in 0..<60 {
            fear.step(1.0 / 60, at: SIMD2(400, 700), height: 700, isOut: index >= 30)
            if index < 30 { #expect(fear.lift == 0) } else if index < 40 { most = max(most, fear.lift) }
        }
        #expect(most > 3 && most < 12)
    }

    @Test("High up it rattles now and then, low down it is silent") func rattle() {
        func heard(_ height: Double) -> [(at: Double, long: Double)] {
            var fear = Fear(), heard: [(at: Double, long: Double)] = []
            for index in 0..<1200 {
                fear.step(1.0 / 60, at: SIMD2(400, height), height: height, isOut: true)
                if let (wait, long) = fear.rattle { heard.append((Double(index) / 60 + wait, long)) }
            }
            return heard
        }
        let high = heard(800)
        #expect((6...20).contains(high.count) && heard(120).isEmpty)
        for (first, second) in zip(high, high.dropFirst()) { #expect(second.at - first.at - first.long > 0.45) }
    }

    @Test("High up it leans over to look down, stops dead and starts back") func look() {
        var fear = Fear(), before = SIMD2(0.0, 0.0), looks = 0, isLooking = false, isStill = false
        for index in 0..<1200 {
            fear.step(1.0 / 60, at: SIMD2(400, 800), height: 800, isOut: true)
            if fear.nod > 0.3 { (looks, isLooking) = (looks + (isLooking ? 0 : 1), true) } else if fear.nod < 0 { isLooking = false }
            if isLooking, simd_length(fear.shake) < 0.02, simd_length(before) < 0.02 { isStill = true }
            #expect(abs(fear.nod) < 0.8)
            before = fear.shake
        }
        #expect((5...25).contains(looks) && isStill)
    }

    @Test("In a fast hand it has no time to be afraid") func fast() {
        let (fear, shake) = held(800, speed: 1500)
        #expect(shake < 0.05 && abs(fear.nod) < 0.02)
    }
}

@Suite("It is heard") struct SoundTests {
    @Test("The hit is where it should be, and a light app is quieter") func loudness() {
        func most(_ samples: ArraySlice<Int16>) -> Int { samples.reduce(0) { max($0, abs(Int($1))) } }
        let light = GlassScene(fall(memory: 0.1)), heavy = GlassScene(fall(memory: 8)), quiet = GlassSound(light).samples, loud = GlassSound(heavy).samples
        #expect(quiet.count == Int((GlassSound.lead + light.rest + 0.3) * 44100) * 2)
        #expect(most(quiet[...]) < most(loud[...]) && most(loud[...]) < 32767)
        let hit = Int(GlassSound.lead * 44100) * 2
        #expect(most(loud[..<(hit - 200)]) * 4 < most(loud[hit...]))
    }

    @Test("It is asked for as much earlier as the output is late. When there is no time for that, the hit is not lost") func plan() {
        #expect(GlassSound.plan(for: 11, now: 10, delay: 0.25, sparing: 0.4) == (10.75, 0))
        let short = GlassSound.plan(for: 10.1, now: 10, delay: 0.25, sparing: 0.4), late = GlassSound.plan(for: 9.7, now: 10, delay: 0.25, sparing: 0.4)
        #expect(short.start == 10.03 && abs(short.skipped - 0.18) < 1e-9)
        #expect(late == (10.03, 0.4))
    }
}

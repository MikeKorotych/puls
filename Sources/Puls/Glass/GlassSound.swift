import AudioToolbox
import AVFAudio
import CoreAudio
import QuartzCore

/// The sound of one fall. It is made for exactly this fall: every piece that is seen to land is heard to land, there and then.
///
/// Nothing is recorded, so there is nobody to ask for a licence. A piece is a short dry click and a few tones that are not in
/// harmony: one clean tone alone sounds like a bell. How it should sound has been found by listening, see `Tools/glass`.
struct GlassSound: Sendable {
    private static let rate = 44100.0
    /// Seconds before the hit: there the air is heard.
    static let lead = 0.45

    /// Left and right, one after the other, from `lead` before the hit on.
    let samples: [Int16]

    init(_ scene: GlassScene) {
        let clock = scene.clock, weight = scene.weight, zero = Self.lead, count = Int((Self.lead + scene.rest + 0.3) * Self.rate)
        func between(_ from: Double, _ to: Double) -> Double { .random(in: from...to) }

        // The air on the way down, most of it right before the hit.
        var air = Track(count)
        air.wind(until: zero) { time in
            let at = scene.hit + time, step = 0.01, way = scene.fall.icon(at: at).place - scene.fall.icon(at: at - step).place, near = max(0, 1 + time / 0.14)
            return at < step ? 0 : (way.x * way.x + way.y * way.y).squareRoot() / step * (0.55 + 0.45 * near * near)
        }

        // The hit: dry, and under a heavy one there is a low push.
        var hit = Track(count)
        for _ in 0..<2 { hit.tone(zero, between(650, 1300) * (1 - 0.35 * weight), between(0.004, 0.006), 0.4, 0) }
        for _ in 0..<4 { hit.tone(zero + between(0, 0.003), between(2100, 4300), between(0.003, 0.006), 0.35, 0) }
        hit.noise(zero, 3600, 0.0022, 0.9, 0, 1.8)
        hit.noise(zero, between(700, 1000), 0.0035, 0.5, 0, 0.5)
        hit.push(zero, from: 230, to: 92, 0.012 + 0.040 * weight, 1.5 * weight)

        // For a moment the glass holds. This is how it sounds under strain, until it gives in.
        let snap = zero + clock.still + clock.cracks * 0.85
        var strain = Track(count)
        for (pitch, loud) in [(1180.0, 1.0), (1870, 0.7), (3090, 0.45)] { strain.strain(from: zero, to: snap, pitch * between(0.92, 1.08) * pow(2, -4 * weight / 12), rising: between(1.04, 1.06), loud) }

        // The cracks: like thin ice, in little groups, thicker and louder towards the end.
        var cracks = Track(count)
        for _ in 0..<(6 + Int(9 * weight)) {
            let part = pow(between(0, 1), 0.6), start = zero + clock.still + clock.cracks * 0.92 * part
            for _ in 0..<Int.random(in: 3...5) {
                let at = min(zero + clock.still + clock.cracks, start + between(0, 0.012))
                cracks.noise(at, between(1800, 8500), between(0.0006, 0.002), Self.gain(between(-6, 0) + 5 * part), between(-0.1, 0.1), 1.2)
                if between(0, 1) < 0.4 { cracks.tone(at, between(2400, 6000), between(0.002, 0.005), 0.16, between(-0.1, 0.1)) }
            }
        }
        for part in [0.55, 0.76, 0.96] { cracks.noise(zero + clock.still + clock.cracks * part, between(4000, 8000), between(0.0010, 0.0022), Self.gain(3 + 3 * part), between(-0.15, 0.15), 0.8) }

        // It breaks. The first moment is sharp. Then the time goes slowly, so the rest is drawn out and deep, and gets fast and bright
        // together with the picture. It comes in handfuls: evenly spread it would only rustle.
        var crash = Track(count)
        let handfuls = (0..<(6 + Int(6 * weight))).map { _ in 0.010 + 0.095 * pow(between(0, 1), 1.3) }
        for index in 0..<(48 + Int(44 * weight)) {
            let isFirst = index % 3 == 0, slowed = index % 4 == 1 ? between(0.004, 0.100) : handfuls.randomElement()! + between(-0.003, 0.003)
            let at = isFirst ? snap + between(0, 0.018) : zero + clock.real(slowed), slow = isFirst ? 1 : pow(clock.pace(at - zero), 0.28)
            let loud = Self.gain(between(-14, 0)), pan = between(-0.35, 0.35), quiet = (0.23...0.42).contains(at - zero) ? Self.gain(-2 * weight) : 1
            crash.noise(at, (index % 5 == 0 ? between(5800, 9500) : between(1600, 5800)) * slow, between(0.004, 0.011 + 0.007 * weight) / slow, loud * 0.7 * quiet, pan, 1.1)
            crash.contact(at, between(1600, 4200) * slow, between(0.012, 0.038) / slow, loud * 0.8, pan, 0.3)
        }

        // Every piece that lands, the loudest of them. The small ones are high. The largest has a voice of its own: the ear can follow it.
        var falling = Track(count)
        func pitch(_ size: Double) -> Double { max(1700, min(7200, 5200 * pow(size / scene.fall.side * 20, -0.42))) }
        let heard = scene.hits.sorted { $0.speed * $0.size > $1.speed * $1.size }.prefix(46 + Int(34 * weight)).sorted { $0.time < $1.time }
        let largest = heard.max { $0.size < $1.size }?.piece, voice = [1, 1.41, 1.87, 2.53, 3.24].map { $0 * between(0.96, 1.04) }
        var turns = 0.0
        for (index, landed) in heard.enumerated() {
            let at = zero + clock.real(landed.time), isLast = index == heard.count - 1, pan = max(-0.7, min(0.7, landed.side / 420))
            let loud = Self.gain(isLast ? -5 : max(-20, 20 * log10(landed.speed / 900) + between(-5, 0)))
            if landed.piece == largest {
                for ratio in voice { falling.tone(at, pitch(landed.size) * 0.8 * ratio, max(0.035, 0.14 - 0.03 * turns) / pow(ratio, 0.7), loud * Self.gain(between(-6, 0) - 5 * (ratio - 1)) * 0.5, pan) }
                falling.noise(at, pitch(landed.size) * 1.4, between(0.0015, 0.004), loud * 1.4, pan, 1.4)
                turns += 1
            } else {
                falling.contact(at, pitch(landed.size) * between(0.9, 1.1), between(0.020, 0.075) * (between(0, 1) < 0.3 ? 1 : 0.5), loud, pan, isLast ? 0.4 : between(0.48, 0.66),
                                dull: between(0, 1) < 0.35 ? between(0.45, 0.65) : 1, first: isLast ? Self.gain(-3) : 1)
            }
        }

        // The light that takes the pieces away, from the middle to both sides.
        var light = Track(count)
        for index in 0..<22 {
            let part = Double(index) / 21, at = zero + scene.rest - GlassScene.ending + 0.02 + (GlassScene.sweep + 0.12) * part + between(0, 0.02), pitch = 5200 + 3600 * part + between(-500, 500)
            light.tone(at, pitch, between(0.030, 0.080), Self.gain(between(-9, 0) - (pitch > 6500 ? 2 : 0)) * (1 - 0.6 * part), (index % 2 == 0 ? 0.75 : -0.75) * part)
        }

        // How loud the layers are against the break.
        let whole = crash.loudness(snap, snap + 0.09)
        hit.set(whole * Self.gain(-7 + 5 * weight), from: zero, to: zero + 0.015)
        strain.set(whole * Self.gain(-26 + 5 * weight), from: zero + 0.01, to: snap)
        cracks.set(whole * Self.gain(-10), from: zero + clock.still + clock.cracks * 0.2, to: zero + clock.still + clock.cracks)
        falling.set(whole * Self.gain(-13), from: zero + clock.real(0.12), to: zero + clock.real(0.62))
        air.set(whole * Self.gain(-24), from: zero - 0.06, to: zero)
        light.set(whole * Self.gain(-31.5), from: zero + scene.rest - GlassScene.ending, to: zero + scene.rest - GlassScene.ending + GlassScene.sweep)
        samples = Self.master([air, hit, strain, cracks, crash, falling, light], peak: Self.gain(-9 + 6 * weight))
    }

    /// A fit of trembling: like glasses in a cupboard when a lorry drives by. So quiet that it is rather felt than heard.
    init(trembling seconds: Double) {
        var rattle = Track(Int((seconds + 0.2) * Self.rate)), at = 0.004
        // It is one plate, so its tones are always the same.
        let voice = [1, 1.52, 2.31, 3.08].map { $0 * Double.random(in: 0.97...1.03) }
        while at < seconds {
            let loud = Self.gain(.random(in: -8...0)) * sin(.pi * (0.12 + 0.80 * at / seconds)), pan = Double.random(in: -0.12...0.12)
            for ratio in voice { rattle.tone(at, 2300 * ratio * .random(in: 0.995...1.005), .random(in: 0.010...0.022) / pow(ratio, 0.6), loud * Self.gain(.random(in: -5...0) - 4 * (ratio - 1)) * 0.5, pan) }
            rattle.noise(at, .random(in: 3500...6500), .random(in: 0.0008...0.0018), loud * 0.8, pan, 1.3)
            at += 0.040 * .random(in: 0.70...1.35)
        }
        samples = Self.master([rattle], peak: Self.gain(.random(in: -30 ... -24)))
    }

    /// `time` is when it should be heard. Whoever calls does not wait. It is silent when the sounds of the interface are off.
    func play(at time: CFTimeInterval, sparing most: Double) {
        Self.player.async {
            let (start, skipped) = Self.plan(for: time, now: CACurrentMediaTime(), delay: Self.delay, sparing: most)
            let file = FileManager.default.temporaryDirectory.appending(path: "glass-\(UUID().uuidString).caf")
            guard let sound = Self.load(samples.dropFirst(Int(skipped * Self.rate) * 2), through: file) else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: Self.player)
            timer.schedule(deadline: .now() + max(0, start - CACurrentMediaTime()), leeway: .nanoseconds(0))
            timer.setEventHandler {
                timer.cancel()
                AudioServicesPlaySystemSoundWithCompletion(sound) {
                    AudioServicesDisposeSystemSoundID(sound)
                    try? FileManager.default.removeItem(at: file)
                }
            }
            timer.resume()
        }
    }

    /// A sound has to be asked for earlier than it should be heard. When it is too late for that, its beginning is left out, `most`
    /// seconds of it and not more: a hit that comes late is still better than none.
    static func plan(for time: Double, now: Double, delay: Double, sparing most: Double) -> (start: Double, skipped: Double) {
        let start = max(time - delay, now + 0.03)
        return (start, min(most, start - time + delay))
    }

    /// Seconds from asking for a sound to hearing it. macOS needs some hundredths, and wireless headphones a quarter of a second more.
    private static var delay: Double {
        func read<Value: Numeric & BitwiseCopyable>(_ what: AudioObjectPropertySelector, of id: AudioObjectID, _ scope: AudioObjectPropertyScope, _ kind: Value.Type) -> Value {
            var address = AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<Value>.size), value = Value.zero
            return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : .zero
        }
        let output = read(kAudioHardwarePropertyDefaultSystemOutputDevice, of: AudioObjectID(kAudioObjectSystemObject), kAudioObjectPropertyScopeGlobal, AudioObjectID.self)
        let frames = [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset].map { Double(read($0, of: output, kAudioObjectPropertyScopeOutput, UInt32.self)) }.reduce(0, +)
        return 0.04 + min(0.45, frames / max(8000, read(kAudioDevicePropertyNominalSampleRate, of: output, kAudioObjectPropertyScopeGlobal, Double.self)))
    }

    private static let player = DispatchQueue(label: "Glass sound", qos: .userInteractive)

    private static func load(_ samples: ArraySlice<Int16>, through file: URL) -> SystemSoundID? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 2, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / 2)), let place = buffer.int16ChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        // Cut off in the middle, it must not begin with a click.
        for (index, sample) in samples.enumerated() { place[index] = index < 512 ? Int16(Int(sample) * index / 512) : sample }
        // The file is whole only when it has been closed.
        do { try AVAudioFile(forWriting: file, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true).write(from: buffer) } catch { return nil }
        var sound = SystemSoundID()
        return AudioServicesCreateSystemSoundID(file as CFURL, &sound) == noErr ? sound : nil
    }

    fileprivate static func gain(_ decibels: Double) -> Double { pow(10, decibels / 20) }

    /// All layers together in a very small room, softer at the top, and never louder than `peak`.
    private static func master(_ tracks: [Track], peak: Double) -> [Int16] {
        let sides = [\Track.left, \Track.right].enumerated().map { index, side -> [Float] in
            var dry = tracks[0][keyPath: side]
            for track in tracks.dropFirst() { for i in dry.indices { dry[i] += track[keyPath: side][i] } }
            var wet = [Float](repeating: 0, count: dry.count)
            for delay in [[0.0063, 0.0117, 0.0191, 0.0297, 0.0433, 0.0611], [0.0071, 0.0129, 0.0207, 0.0281, 0.0457, 0.0587]][index] {
                let shift = Int(delay * rate), share = Float(exp(-delay * 6.9 / 0.19))
                for i in shift..<dry.count { wet[i] += dry[i - shift] * share }
            }
            var low: Float = 0, body: Float = 0, soft: Float = 0
            // A little less of what cuts the ear, around 4200 Hz.
            let angle = 2 * Double.pi * 4200 / rate, level = gain(-1.25), alpha = sin(angle) / 2.2, a0 = 1 + alpha / level
            let b = SIMD3<Float>(SIMD3(1 + alpha * level, -2 * cos(angle), 1 - alpha * level) / a0), a = SIMD2<Float>(SIMD2(-2 * cos(angle), 1 - alpha / level) / a0)
            var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
            for i in dry.indices {
                low += (wet[i] - low) * 0.60
                body += (low - body) * 0.095
                let mixed = dry[i] + (low - body) * 0.16
                soft += (mixed - soft) * 0.68
                let x = soft + (mixed - soft) * 0.7, y = b.x * x + b.y * x1 + b.z * x2 - a.x * y1 - a.y * y2
                (x2, x1, y2, y1) = (x1, x, y1, y)
                dry[i] = y
            }
            return dry
        }
        let most = max(1e-6, sides.map { $0.reduce(0) { max($0, abs($1)) } }.max()!), count = sides[0].count, tail = Int(0.2 * rate), full = Float(32767 * peak) / tanhf(1.5)
        var samples = [Int16](repeating: 0, count: count * 2)
        for i in 0..<count {
            let right = i < count - tail ? 1 : 0.5 + 0.5 * cosf(.pi * Float(i - count + tail) / Float(tail))
            for side in 0..<2 { samples[i * 2 + side] = Int16(full * tanhf(sides[side][i] / most * 1.5) * right) }
        }
        return samples
    }

    /// One layer of the sound, so that the layers can be set against each other.
    private struct Track {
        var left: [Float], right: [Float]
        private var seed = UInt32.random(in: 1...UInt32.max)

        init(_ count: Int) { (left, right) = ([Float](repeating: 0, count: count), [Float](repeating: 0, count: count)) }

        private mutating func hiss() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(Int32(bitPattern: seed)) / 2_147_483_648
        }

        private mutating func add(_ value: Double, _ index: Int, _ sides: SIMD2<Double>) {
            left[index] += Float(value * sides.x)
            right[index] += Float(value * sides.y)
        }

        private func sides(_ pan: Double) -> SIMD2<Double> { SIMD2(cos((pan + 1) * .pi / 4), sin((pan + 1) * .pi / 4)) }

        private func range(_ at: Double, _ decay: Double) -> Range<Int> {
            let start = min(left.count, max(0, Int(at * rate)))
            return start..<min(left.count, start + Int(decay * rate * 7))
        }

        /// `decay` is seconds to a third.
        mutating func tone(_ at: Double, _ pitch: Double, _ decay: Double, _ loud: Double, _ pan: Double) {
            let step = 2 * Double.pi * pitch / rate, fall = exp(-1 / (decay * rate)), phase = Double.random(in: 0...(2 * .pi)), sides = sides(pan), range = range(at, decay)
            let first = 2 * fall * cos(step), second = -fall * fall
            var before = sin(phase - step) / fall * loud, now = sin(phase) * loud
            for i in range {
                add(now * min(1, Double(i - range.lowerBound) / 10), i, sides)
                (before, now) = (now, first * now + second * before)
            }
        }

        /// Noise around one pitch.
        mutating func noise(_ at: Double, _ middle: Double, _ decay: Double, _ loud: Double, _ pan: Double, _ width: Double) {
            let angle = 2 * Double.pi * middle / rate, alpha = sin(angle) * width / 2, a0 = 1 + alpha, a1 = -2 * cos(angle) / a0, a2 = (1 - alpha) / a0, share = alpha / a0
            let fall = exp(-1 / (decay * rate)), sides = sides(pan)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0, level = loud * 2.2
            for i in range(at, decay) {
                let x = hiss(), y = share * (x - x2) - a1 * y1 - a2 * y2
                (x2, x1, y2, y1) = (x1, x, y1, y)
                add(y * level, i, sides)
                level *= fall
            }
        }

        /// A piece touches something. `dry` is the share of the click in its energy, `dull` how long the high tones last, `first` how
        /// loud the lowest is.
        mutating func contact(_ at: Double, _ pitch: Double, _ decay: Double, _ loud: Double, _ pan: Double, _ dry: Double, dull: Double = 1, first: Double = 1) {
            noise(at, pitch * .random(in: 1.0...1.7), .random(in: 0.0015...0.004), loud * dry.squareRoot() * 2.2, pan, 1.4)
            for (ratio, level) in zip([1, 1.37, 1.83, 2.46, 3.17], [0.0, -4, -8, -12, -17]) {
                let own = pitch * ratio * .random(in: 0.92...1.08)
                if own < 10500 { tone(at, own, decay / pow(ratio, 0.6) * (ratio > 1 ? dull : 1), loud * (1 - dry).squareRoot() * gain(level) * 0.6 * (ratio > 1 ? 1 : first), pan) }
            }
        }

        /// A low tone that sinks.
        mutating func push(_ at: Double, from high: Double, to low: Double, _ decay: Double, _ loud: Double) {
            var phase = 0.0
            let range = range(at, decay)
            for i in range {
                let time = Double(i - range.lowerBound) / rate
                phase += 2 * .pi * (low + (high - low) * exp(-time / 0.022)) / rate
                add(sin(phase) * loud * exp(-time / decay) * min(1, time / 0.0015), i, SIMD2(0.707, 0.707))
            }
        }

        /// A tone that grows and rises until it is cut off. It creaks: a steady one sounds like a machine.
        mutating func strain(from start: Double, to end: Double, _ pitch: Double, rising: Double, _ loud: Double) {
            var phase = Double.random(in: 0...(2 * .pi)), grip = 0.5, goal = 0.5, change = 0
            let first = Int(start * rate), count = Int((end - start) * rate)
            for i in 0..<max(0, min(count, left.count - first)) {
                if i == change { (goal, change) = (.random(in: 0.05...1), i + Int(.random(in: 0.0025...0.009) * rate)) }
                grip += (goal - grip) * 0.03
                let part = Double(i) / Double(count), last = Double(count - i) / rate
                phase += 2 * .pi * pitch * (1 + (rising - 1) * part + 0.03 * (grip - 0.5)) / rate
                add(sin(phase) * loud * grip * (0.35 + 0.65 * part) * min(1, Double(i) / rate / 0.004) * min(1, last / 0.002), first + i, SIMD2(0.707, 0.707))
            }
        }

        /// Air around something fast. `speed` knows how fast it is, in points a second, `time` is seconds to the hit, below zero.
        mutating func wind(until end: Double, speed: (Double) -> Double) {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0, a1 = 0.0, a2 = 0.0, share = 0.0, level = 0.0, goal = 0.0
            for i in 0..<Int(end * rate) {
                if i % 64 == 0 {
                    let fast = min(1.3, speed(Double(i) / rate - end) / 1600), angle = 2 * Double.pi * (260 + 1500 * fast) / rate, alpha = sin(angle) * 0.45, a0 = 1 + alpha
                    (a1, a2, share, goal) = (-2 * cos(angle) / a0, (1 - alpha) / a0, alpha / a0, fast * fast)
                }
                level += (goal - level) * 0.002
                let x = hiss(), y = share * (x - x2) - a1 * y1 - a2 * y2
                (x2, x1, y2, y1) = (x1, x, y1, y)
                add(y * level, i, SIMD2(0.707, 0.707))
            }
        }

        func loudness(_ start: Double, _ end: Double) -> Double {
            let range = max(0, Int(start * rate))..<min(left.count, max(1, Int(end * rate)))
            var sum = 0.0
            for i in range { sum += Double(left[i] * left[i] + right[i] * right[i]) }
            return (sum / Double(max(1, range.count)) / 2).squareRoot()
        }

        mutating func set(_ goal: Double, from start: Double, to end: Double) {
            let now = loudness(start, end)
            guard now > 1e-9 else { return }
            let level = Float(goal / now)
            for i in left.indices { (left[i], right[i]) = (left[i] * level, right[i] * level) }
        }
    }
}

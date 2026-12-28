import Foundation

/// Makes the camera's sounds from nothing: small metal parts that are struck, ring for a few thousandths of a second, and sit in a body that
/// answers. No audio files. The times come from `WindOn`, so the ratchet that's heard is the one that's felt.
struct SoundWorkshop {
    static let rate = 44_100.0

    /// A part being struck. Small bits of metal ring in many places at once, none in tune with another, the high ones dying first: that's what makes a
    /// click a click and not a note.
    private struct Part {
        /// Where it rings: lowest, loudest and highest.
        let low: Double, main: Double, high: Double
        /// How long 1 kHz takes to die to a third, and the longest anything does.
        let dies: Double, longest: Double
        /// The scrape of the contact itself, and how long that lasts.
        let contact: Double, touches: Double
        var rings = 11
    }

    // Heavier parts ring lower and longer.
    private static let pawl = Part(low: 1050, main: 3300, high: 8600, dies: 0.0068, longest: 0.0050, contact: 0.55, touches: 0.0008)
    private static let lever = Part(low: 520, main: 1500, high: 6200, dies: 0.0075, longest: 0.0080, contact: 0.50, touches: 0.0016)
    private static let stop = Part(low: 310, main: 780, high: 5200, dies: 0.0080, longest: 0.0095, contact: 0.75, touches: 0.0032)
    private static let spring = Part(low: 900, main: 2300, high: 7000, dies: 0.0085, longest: 0.0075, contact: 0.45, touches: 0.0012)
    private static let detent = Part(low: 1300, main: 3000, high: 7600, dies: 0.0050, longest: 0.0035, contact: 0.45, touches: 0.0006, rings: 8)

    private var out: [Double]
    private var seed: UInt64 = 0x9E3779B97F4A7C15

    /// The sound of `feel`, or nil if it's only felt.
    static func sound(of feel: Feel) -> [Float]? {
        switch feel {
        case .advance: windOn()
        case .third, .selection: click(level: 0.10, pitch: 1.12)
        case .thirdFast: click(level: 0.055, pitch: 1.12)
        case .whole: click(level: 0.17, pitch: 0.94)
        case .rest: click(level: 0.24, pitch: 0.72)
        case .stop: knock(level: 0.22)
        default: nil
        }
    }

    private init(seconds: Double) { out = [Double](repeating: 0, count: Int(seconds * Self.rate)) }

    private static func click(level: Double, pitch: Double) -> [Float] {
        var w = SoundWorkshop(seconds: 0.035)
        w.strike(detent, at: 0.0005, level: 1, pitch: pitch)
        return w.finished(peak: level)
    }

    private static func knock(level: Double) -> [Float] {
        var w = SoundWorkshop(seconds: 0.09)
        w.strike(stop, at: 0.0005, level: 1, pitch: 0.9)
        return w.finished(peak: level)
    }

    private static func windOn() -> [Float] {
        var w = SoundWorkshop(seconds: 0.56)
        w.strike(lever, at: WindOn.lever, level: 0.55, pitch: 1)
        for (i, t) in WindOn.teeth.enumerated() {
            // The pawl rides up a tooth, then drops off it: a faint tick ahead of the real one. No two teeth are cut quite alike.
            let level = 0.34 + 0.022 * Double(i) + 0.05 * w.random()
            w.strike(pawl, at: t - 0.0060, level: level * 0.22, pitch: 1.18 + 0.03 * w.random())
            w.strike(pawl, at: t, level: level, pitch: 1 + 0.03 * w.random())
        }
        w.whirr(from: 0.03, to: WindOn.end, level: 0.055)
        w.strike(stop, at: WindOn.end, level: 1, pitch: 1)
        w.whirr(from: WindOn.end + 0.035, to: WindOn.home, level: 0.028)
        w.strike(spring, at: WindOn.home, level: 0.42, pitch: 1)
        return w.finished(peak: 0.5)
    }

    /// -1…1, the same every time the app runs.
    private mutating func random() -> Double {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Double(Int64(bitPattern: seed)) / Double(Int64.max)
    }

    private mutating func strike(_ part: Part, at time: Double, level: Double, pitch: Double) {
        let start = max(0, Int(time * Self.rate))
        for k in 0..<part.rings {
            let place = Double(k) / Double(part.rings - 1)
            let hz = part.low * pow(part.high / part.low, place) * pitch * (1 + 0.06 * random())
            let away = log2(hz / (part.main * pitch))                       // octaves from where it's loudest
            var loud = exp(-away * away / 2.4) * level * (0.8 + 0.2 * random()) * 0.45
            if random() < 0 { loud = -loud }                                // else they all push the same way at first: one spike and no ring
            let dies = min(part.longest, part.dies * pow(1000 / hz, 0.8))
            let step = 2 * Double.pi * hz / Self.rate, fade = exp(-1 / (dies * Self.rate))
            for i in 0..<min(Int(dies * 8 * Self.rate), out.count - start) {
                out[start + i] += sin(step * Double(i)) * loud
                loud *= fade
            }
        }
        var soft = 0.0, loud = part.contact * level
        let fade = exp(-1 / (part.touches * Self.rate))
        for i in 0..<min(Int(part.touches * 8 * Self.rate), out.count - start) {
            soft += (random() - soft) * 0.5                                 // up to about 5 kHz: a knock, not hiss
            out[start + i] += soft * loud * min(1, Double(i + 1) / 6)
            loud *= fade
        }
    }

    /// Gears and film sliding by, louder as they speed up.
    private mutating func whirr(from: Double, to: Double, level: Double) {
        let start = Int(from * Self.rate), n = Int((to - from) * Self.rate)
        var low = 0.0, high = 0.0
        for i in 0..<n where start + i < out.count {
            let x = random()
            low += (x - low) * 0.45; high += (low - high) * 0.12     // about 0.9 to 4 kHz
            let p = Double(i) / Double(n)
            out[start + i] += (low - high) * level * (0.35 + 0.65 * p) * min(1, (1 - p) * 12)
        }
    }

    /// Puts the parts in a body (short echoes off its walls, then off the hands round it), takes out the rumble no phone can play, and sets the loudness.
    private func finished(peak: Double) -> [Float] {
        var s = out
        for (delay, back) in [(0.0007, 0.34), (0.0016, -0.22), (0.0029, 0.14), (0.0047, -0.09), (0.0071, 0.065), (0.0103, -0.045),
                              (0.0149, 0.030), (0.0211, -0.018)] {
            let d = Int(delay * Self.rate)
            for i in d..<max(d, s.count) { s[i] += out[i - d] * back }
        }
        var before = 0.0, y = 0.0
        for i in s.indices { let x = s[i]; y = 0.972 * (y + x - before); before = x; s[i] = y }      // above about 200 Hz
        let top = s.reduce(0) { max($0, abs($1)) }
        guard top > 0 else { return s.map { Float($0) } }
        let tail = Int(0.004 * Self.rate)
        return s.enumerated().map { i, x in Float(x / top * peak * min(1, Double(s.count - 1 - i) / Double(tail))) }
    }
}

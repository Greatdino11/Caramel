import Foundation

/// A custom stock's sliders for the films its curve settings can't reach. Physical Gold and the camera profiles (Street, Memory)
/// have their own way from light to print and never look at `FilmStock.contrast`, `black` or `white` (nor Physical Gold at
/// `temperature`, `tint`, `saturation`, `grain` or `halation`), so those sliders did nothing there.
///
/// They act on the finished print, like the keys on a lab's printer: put on the light instead, Physical Gold's lab correction would
/// take most of it back out. The maths is the curve stocks' own, seen from the print's side: their curve is a sigmoid in stops of
/// light, so warmer light moves a channel along it and contrast makes it steeper, about the same middle grey. Black stays black and
/// white stays white, and a slider does about as much on every film.
struct PrintControls: Equatable {
    var warmth = 0.0            // as FilmStock.temperature
    var tint = 0.0              // as FilmStock.tint
    var contrast = 1.0          // × the film's own
    var fade = 0.0              // 0…1
    var saturation = 1.0        // × the film's own
    var grain = 1.0             // × the film's own
    var halation = 1.0          // × the film's own
    var darker = 0.0            // stops: the exposure dial turned down, on Physical Gold

    /// Whether the print itself changes (grain and halation belong to the film's development).
    var changesPrint: Bool { warmth != 0 || tint != 0 || contrast != 1 || fade != 0 || saturation != 1 || darker != 0 }

    /// All of it, on an sRGB-encoded print.
    func apply(_ print: RGB) -> RGB { faded(saturated(contrasted(darkened(print)))) }

    /// Printed darker: middle tones and shadows by `darker` stops, less toward white, so a bright window stays bright instead of going
    /// grey. Every colour keeps its hue and strength, and black stays black.
    func darkened(_ y: RGB) -> RGB {
        guard darker != 0 else { return y }
        let c = Self.linear(y), g = pow(2, -darker), k = g / (1 - (1 - g) * min(1, LUT.luma(c)))
        return RGB(LUT.linearToSrgb(c.x * k), LUT.linearToSrgb(c.y * k), LUT.linearToSrgb(c.z * k))
    }

    /// Colour balance and contrast. A sigmoid's value y sits at ln(y / (1 − y)) along its slope; the balance shifts that and the
    /// contrast stretches it from the middle, which comes down to powers of y and 1 − y.
    func contrasted(_ y: RGB) -> RGB {
        guard warmth != 0 || tint != 0 || contrast != 1 else { return y }
        func sigmoid(_ v: Double, light: Double = 1, _ power: Double = 1) -> Double {
            let v = min(1, max(0, v)), up = pow(v * pow(light, Self.slope), power), down = pow(1 - v, power)
            return up / (up + down)
        }
        let balanced = RGB(sigmoid(y.x, light: 1 + 0.12 * warmth), sigmoid(y.y, light: 1 - 0.06 * tint),
                           sigmoid(y.z, light: 1 - 0.12 * warmth))                      // as LUT.transform
        guard contrast != 1 else { return balanced }
        // Contrast goes on the brightness, with the colour carried along: channel by channel, a finished print's orange sky turned
        // pink and its near-blacks purple when it was turned down.
        let c = Self.linear(balanced), lab = ProfileModel.oklab(c)
        let light = LUT.luma(c), toned = LUT.srgbToLinear(sigmoid(LUT.linearToSrgb(light), contrast))
        let l = max(0, lab.x + cbrt(toned) - cbrt(light))
        let k = contrast.squareRoot() * min(1, l / max(lab.x, 1e-6))                     // darker tones hold less colour
        return Self.print(l, RGB(0, lab.y * k, lab.z * k))
    }

    /// How far along the sigmoid one stop of light goes on a typical curve stock (natural log units, per ln 2).
    private static let slope = 0.75 / 0.6931

    /// Colour strength, in Oklab so hues and lightness hold. The deepest shadows get no more: what colour there is, is mostly noise.
    func saturated(_ y: RGB) -> RGB {
        guard saturation != 1 else { return y }
        let lab = ProfileModel.oklab(Self.linear(y))
        let k = saturation <= 1 ? max(0, saturation) : 1 + (saturation - 1) * LUT.smoothstep(0.12, 0.4, lab.x)
        return Self.print(lab.x, RGB(0, lab.y * k, lab.z * k))
    }

    private static func linear(_ y: RGB) -> RGB { RGB(LUT.srgbToLinear(y.x), LUT.srgbToLinear(y.y), LUT.srgbToLinear(y.z)) }

    /// An Oklab lightness and colour as sRGB-encoded print values. Colour stops at what the print can show, instead of clipping to
    /// another hue.
    private static func print(_ l: Double, _ colour: RGB) -> RGB {
        func with(_ k: Double) -> RGB { ProfileModel.fromOklab(RGB(l, colour.y * k, colour.z * k)) }
        func fits(_ c: RGB) -> Bool { max(c.x, c.y, c.z) <= 1.0001 && min(c.x, c.y, c.z) > 0 }      // fromOklab stops at 0
        var c = with(1)
        if !fits(c), l > 0, l < 1 {
            var low = 0.0, high = 1.0
            for _ in 0..<10 { let mid = (low + high) / 2; if fits(with(mid)) { low = mid } else { high = mid } }
            c = with(low)
        }
        return LUT.clamp(RGB(LUT.linearToSrgb(c.x), LUT.linearToSrgb(c.y), LUT.linearToSrgb(c.z)))
    }

    /// Lifts the blacks to a matte grey and takes a little off the whites.
    func faded(_ y: RGB) -> RGB {
        guard fade != 0 else { return y }
        let black = 0.08 * fade, white = 1 - 0.03 * fade
        return RGB(repeating: black) + y * (white - black)
    }

    /// `apply` as a colour cube, sRGB-encoded print in and out.
    func cube(dimension n: Int = 33) -> Data {
        var out = [Float](repeating: 1, count: n * n * n * 4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = apply(RGB(Double(r), Double(g), Double(b)) / Double(n - 1)), o = ((b * n + g) * n + r) * 4
            out[o] = Float(c.x); out[o + 1] = Float(c.y); out[o + 2] = Float(c.z)
        } } }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

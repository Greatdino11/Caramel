import SwiftUI

extension View {
    /// The picture part-way through developing: 0 nothing yet, 1 the finished print. Animate it with `Motion.develop`.
    /// Put it on the picture itself, before it's clipped: it draws it more than once until it's done.
    func develop(_ progress: Double) -> some View { modifier(DevelopEffect(progress: progress)) }
}

/// A print coming up under the darkroom's lamp: the brightest parts glow through the dark first, red, then amber; the grain seethes and settles;
/// the mid-tones follow, the shadows last, and the colour late.
struct DevelopEffect: ViewModifier, Animatable {
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let bath = Bath(reduceMotion ? 1 : p)
        content
            .saturation(bath.colour)
            .colorMultiply(bath.lamp)
            .overlay {
                if bath.working {
                    ZStack {
                        // What has come up so far, as a grey the print is multiplied by.
                        content.grayscale(1)
                            .overlay { Grain(step: Int(p * 60)).opacity(bath.grain) }
                            .clipped()
                            .compositingGroup()
                            .brightness(bath.brightness)
                            .contrast(bath.contrast)
                            .opacity(bath.cover)
                            .blendMode(.multiply)
                        // The light around lamps and windows.
                        if bath.glow > 0 {
                            content.grayscale(1)
                                .brightness(bath.glowBrightness)
                                .contrast(bath.glowContrast)
                                .colorMultiply(bath.lamp)
                                .visualEffect { picture, g in picture.blur(radius: min(g.size.width, g.size.height) * 0.05) }
                                .clipped()
                                .opacity(bath.glow)
                                .blendMode(.plusLighter)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .opacity(reduceMotion ? p : 1)
    }
}

/// How far each part of a print has come at a moment in the tray.
struct Bath {
    let working: Bool
    /// The lamp's light on the paper, and how much of the photo's own colour there is.
    let lamp: Color, colour: Double
    /// What's still to come up, drawn as a grey picture with this brightness and contrast, `cover` strong.
    let brightness, contrast, cover: Double
    let grain: Double
    let glow, glowBrightness, glowContrast: Double

    /// Nothing darker than this has come up. Above it the tones are spread out up to white, so none is ever brighter than in the photo.
    let threshold: Double

    init(_ p: Double) {
        working = p < 1
        let light = Self.ramp(p, 0, 0.2)
        let c = Self.lampColour(p)
        lamp = Color(red: c.x * light, green: c.y * light, blue: c.z * light)
        colour = Self.ramp(p, 0.46, 0.96)
        grain = 0.85 * (1 - Self.ramp(p, 0.2, 0.92))
        threshold = 0.62 * (1 - Self.ramp(p, -0.10, 0.66))
        contrast = 1 / (1 - threshold)
        brightness = 0.5 - 0.5 / contrast - threshold
        // Ends by fading rather than by arriving at white, so that nothing moves in the last frame.
        cover = 1 - Self.ramp(p, 0.36, 1)
        glow = 0.7 * Self.ramp(p, 0, 0.2) * (1 - Self.ramp(p, 0.3, 0.8))
        glowContrast = 2.6
        glowBrightness = 0.5 - 0.5 / glowContrast - 0.66
    }

    /// From the safelight's red through amber to daylight. Blue comes last and green keeps close behind red, or it turns pink on the way.
    static func lampColour(_ p: Double) -> SIMD3<Double> {
        let stops: [(at: Double, colour: SIMD3<Double>)] = [
            (0.00, [0.78, 0.14, 0.04]), (0.18, [0.90, 0.27, 0.07]), (0.36, [0.99, 0.60, 0.22]), (0.50, [1.00, 0.80, 0.48]), (0.66, [1.00, 0.93, 0.78]), (0.85, [1, 1, 1]),
        ]
        guard let next = stops.firstIndex(where: { $0.at > p }) else { return [1, 1, 1] }
        guard next > 0 else { return stops[0].colour }
        let a = stops[next - 1], b = stops[next]
        let x = (p - a.at) / (b.at - a.at)
        return a.colour + (b.colour - a.colour) * x
    }

    static func ramp(_ p: Double, _ from: Double, _ to: Double) -> Double {
        let x = min(1, max(0, (p - from) / (to - from)))
        return x * x * (3 - 2 * x)
    }
}

/// Fine grain that jumps to a new place with every step. One picture stretched over the photo and a little beyond, so it's finer on a small photo.
private struct Grain: View {
    private static let spare = 96.0
    let step: Int

    var body: some View {
        Image(uiImage: Self.picture)
            .resizable()
            .aspectRatio(1, contentMode: .fill)
            .padding(-Self.spare)
            .offset(x: Self.jump(step, 0.618), y: Self.jump(step, 0.755))
            .blendMode(.overlay)                // leaves the average, black and white where they are
    }

    private static func jump(_ step: Int, _ k: Double) -> Double {
        ((Double(step) * k).truncatingRemainder(dividingBy: 1) * 2 - 1) * spare
    }

    private static let picture: UIImage = {
        let n = 1024
        var state: UInt64 = 0x9E3779B97F4A7C15
        var bytes = Data(count: n * n)
        bytes.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            for i in 0..<n * n {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                out[i] = UInt8(((state & 0xFF) + (state >> 20 & 0xFF)) / 2)         // two dice: mostly near the middle
            }
        }
        guard let data = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: image)
    }()
}

import SwiftUI

/// A film the way it looks in a drawer of films: a small printed box. The box is the colour of what that film does best, the mark is its family's,
/// printed in the film's own colours, and the number is its speed.
struct FilmLabel: View {
    enum Size { case strip, row }

    let film: FilmStock
    var on = false
    var size = Size.strip
    /// In the camera, so that all of them fit side by side. Nil: its usual width.
    var width: CGFloat?
    /// It isn't to hop when it's picked: it was picked somewhere else, and is on its way back.
    var still = false
    /// Only the box: no room round it, no shade, no frame.
    var bare = false
    /// What's printed, kept apart from `film`: two versions of a film you made count as equal, and a changed one has to be drawn again.
    private let face: FilmFace
    /// Of a box 64 high.
    static let corner: CGFloat = 12
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption2) private var type = 1.0
    /// Counts the times it was picked: it hops, and a wave goes through its mark.
    @State private var picks = 0.0
    @State private var jumps = 0

    init(film: FilmStock, on: Bool = false, size: Size = .strip, width: CGFloat? = nil, still: Bool = false, bare: Bool = false) {
        self.film = film; self.on = on; self.size = size; self.width = width; self.still = still; self.bare = bare
        face = FilmFace.of(film)
    }

    /// The whole label, with the room its edge needs when it's on.
    private var frame: CGSize {
        let k = max(1, min(type, size == .strip ? 1.25 : 1.6))
        switch size {
        case .strip: return CGSize(width: width ?? 98 * k, height: 72 * k)
        case .row: return CGSize(width: 58 * k, height: 44 * k)
        }
    }

    var body: some View {
        let edge = size == .strip ? 4.0 : 0, w = frame.width - edge * 2, h = frame.height - edge * 2, u = h / 64
        let corner = size == .row ? 9 : Self.corner * u, shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        // In the strip, films that aren't on sit back in the shade; the one that's on is lifted out into the light.
        let shaded = !on && size != .row && !bare, back = size == .strip && !on
        let box = ZStack(alignment: .topLeading) {
            FilmArt(face: face, small: size == .row, times: picks)
            Color.black.opacity(shaded ? 1 - FilmFace.unlit : 0)
            if size != .row { print(u, w).foregroundStyle(Color(face.ink)) }
        }
        .frame(width: w, height: h)
        .overlay(LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom))
        .overlay { if on, size == .strip { BoxShine() } }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: contrast == .increased ? [Theme.cream.opacity(0.6)] : [.white.opacity(0.34), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        if bare { box } else { box
        .scaleEffect(back ? 0.95 : 1).offset(y: back ? 1.5 : 0)
        .frame(width: frame.width, height: frame.height)
        .overlay {
            RoundedRectangle(cornerRadius: corner + edge, style: .continuous).strokeBorder(Theme.caramel, lineWidth: 2)
                .opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.94)
        }
        .animation(Motion.quiet, value: on)
        .modifier(Rocking(times: jumps))
        .onChange(of: on) {
            guard on, !still, size == .strip, !Motion.isReduced else { return }
            jumps += 1
            withAnimation(.linear(duration: Hop.lasts)) { picks += 1 }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }

    private func print(_ u: CGFloat, _ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // A single word is never broken in two.
            Text(face.name).font(Theme.mono(12.5 * u, .bold)).lineLimit(face.name.contains(" ") ? 2 : 1).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text(face.speed).font(Theme.mono(min(w * 0.25, (face.speed.count > 3 ? 15.5 : 21) * u), .bold)).tracking(-0.8 * u).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 8.5 * u).padding(.top, 6 * u).padding(.bottom, 4 * u)
    }

    private var spoken: String { "\(film.name), ISO \(film.iso). \(film.blurb)" }
}

/// Light that slides over the box that's on as the phone is tilted. Held straight there's none.
private struct BoxShine: View {
    @Environment(AppModel.self) private var model: AppModel?
    var body: some View {
        let lean = model?.level.lean ?? .zero, much = min(1, hypot(lean.x, lean.y) * 1.4), at = 0.5 - 0.75 * lean.x + 0.35 * lean.y
        LinearGradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.42 * much), location: 0.5), .init(color: .white.opacity(0), location: 1)],
                       startPoint: UnitPoint(x: at - 0.38, y: 0), endPoint: UnitPoint(x: at + 0.38, y: 0.55))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The box's colour and its mark.
private struct FilmArt: View, Animatable {
    let face: FilmFace
    let small: Bool
    var times: Double
    var animatableData: Double { get { times } set { times = newValue } }

    var body: some View {
        Canvas { [face, small, times] c, s in
            let side = small ? s.height * 0.92 : min(s.height * 0.64, s.width * 0.40)         // clear of the number
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(face.ground)))
            face.mark.draw(in: CGRect(x: s.width - side, y: s.height - side, width: side, height: side), colours: face.colours, ground: face.ground, swaying: times, &c)
        }
    }
}

extension Color {
    /// A colour as a film prints it.
    init(_ c: RGB) { self.init(.sRGB, red: c.x, green: c.y, blue: c.z) }
}

// MARK: - What's printed

/// The colours and words of a film's box.
struct FilmFace: Equatable {
    var name: String, speed: String
    var ground: RGB, ink: RGB
    var colours: [RGB]
    var mark: FilmMark

    /// How bright a box is while its film isn't on.
    static let unlit = 0.76
    @MainActor private static var kept: [String: FilmFace] = [:]

    @MainActor static func of(_ film: FilmStock) -> FilmFace {
        if let face = kept[film.id] { return face }
        let face = FilmFace(film)
        if FilmStock.builtIn(id: film.id) != nil { kept[film.id] = face }        // one you made can change
        return face
    }

    private init(name: String, speed: String, ground: RGB, ink: RGB, colours: [RGB], mark: FilmMark) {
        self.name = name; self.speed = speed; self.ground = ground; self.ink = ink; self.colours = colours; self.mark = mark
    }

    init(_ film: FilmStock) {
        var prints = LUT.chart.map { Self.inked(LUT.preview($0, film)) }
        if film.isMonochrome { prints.sort { LUT.luma($0) < LUT.luma($1) } } else { prints = [1, 2, 4, 0, 3].map { prints[$0] } }
        let ground = Self.inked(LUT.preview(Self.lead(film.id), film))
        let dark = Self.inked(LUT.preview(.zero, film)) * 0.7, light = Self.inked(LUT.preview(RGB(repeating: 1), film))
        // Printed in whichever ink the colour already suits better; then the colour gives way until the name is easy to read, lit or not.
        let (a, b) = (Self.settled(ground, under: dark), Self.settled(ground, under: light))
        let isLight = abs(LUT.luma(a) - LUT.luma(ground)) <= abs(LUT.luma(b) - LUT.luma(ground))
        self.init(name: film.name, speed: "\(film.iso)", ground: isLight ? a : b, ink: isLight ? dark : light, colours: prints, mark: .of(film.id))
    }

    /// The hardest it gets to read the name on the box.
    var legibility: Double { min(Self.contrast(ground, ink), Self.contrast(ground * Self.unlit, ink)) }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (LUT.luma(linear(a)), LUT.luma(linear(b)))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func settled(_ ground: RGB, under ink: RGB) -> RGB {
        var lab = ProfileModel.oklab(linear(ground)), g = ground
        let step = LUT.luma(ink) < 0.4 ? 0.01 : -0.01
        for _ in 0..<90 where min(contrast(g, ink), contrast(g * unlit, ink)) < 4.6 { lab.x += step; g = shown(lab) }
        return g
    }

    /// Ink on card is never as strong as light on a screen.
    private static func inked(_ c: RGB) -> RGB {
        var lab = ProfileModel.oklab(linear(c))
        let strength = (lab.y * lab.y + lab.z * lab.z).squareRoot(), k = 1 / pow(1 + pow(strength / 0.155, 4), 0.25)
        lab = RGB(0.06 + lab.x * 0.93, lab.y * k, lab.z * k)
        return shown(lab)
    }

    private static func linear(_ c: RGB) -> RGB { RGB(LUT.srgbToLinear(c.x), LUT.srgbToLinear(c.y), LUT.srgbToLinear(c.z)) }
    private static func shown(_ lab: RGB) -> RGB {
        let l = ProfileModel.fromOklab(lab)
        return LUT.clamp(RGB(LUT.linearToSrgb(l.x), LUT.linearToSrgb(l.y), LUT.linearToSrgb(l.z)))
    }

    /// What a film is known for, as a colour in front of the camera. The box is how that film prints it.
    private static func lead(_ id: String) -> RGB {
        if let known = leads[id] { return known }
        // A film someone made gets a colour of its own, always the same one.
        return own[id.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % own.count]
    }
    private static let own = [RGB(0.62, 0.30, 0.22), RGB(0.20, 0.44, 0.46), RGB(0.80, 0.62, 0.24), RGB(0.46, 0.56, 0.38), RGB(0.28, 0.36, 0.52),
                              RGB(0.84, 0.70, 0.54), RGB(0.30, 0.24, 0.20), RGB(0.56, 0.66, 0.70)]
    private static let leads: [String: RGB] = [
        "gold-physical": RGB(0.92, 0.66, 0.16), "gold": RGB(0.95, 0.76, 0.28), "portrait": RGB(0.88, 0.68, 0.58), "vivid": RGB(0.84, 0.16, 0.12),
        "memory": RGB(0.40, 0.66, 0.86), "street": RGB(0.62, 0.26, 0.20), "verde": RGB(0.10, 0.36, 0.18), "mint": RGB(0.62, 0.86, 0.74), "slide": RGB(0.10, 0.24, 0.62),
        "clear": RGB(0.90, 0.90, 0.88), "honey": RGB(0.92, 0.72, 0.36), "valley": RGB(0.62, 0.68, 0.24), "sunny": RGB(0.94, 0.46, 0.14), "peach": RGB(0.98, 0.66, 0.50),
        "cream": RGB(0.92, 0.84, 0.68), "coast": RGB(0.36, 0.68, 0.76), "pine": RGB(0.12, 0.28, 0.20), "dusk": RGB(0.72, 0.48, 0.52), "twilight": RGB(0.16, 0.26, 0.56),
        "night": RGB(0.06, 0.12, 0.20), "reel": RGB(0.10, 0.36, 0.42), "cross": RGB(0.76, 0.84, 0.20), "bypass": RGB(0.50, 0.55, 0.60),
        "press": RGB(0.86, 0.86, 0.86), "noir": RGB(0.04, 0.04, 0.04), "silver": RGB(0.62, 0.62, 0.62), "umber": RGB(0.30, 0.24, 0.18),
    ]
}

/// A family's mark: the film's five colours, in a shape of their own.
enum FilmMark: Equatable {
    case stripes, stairs, sunrise, moon, zigzag, wedge, flower

    static func of(_ id: String) -> FilmMark { FilmFamily.allCases.first { $0.films.contains(id) }?.mark ?? .flower }

    /// Drawn against the lower right corner of `r`, a square. `swaying`: as in `Hop`; a whole number is at rest.
    func draw(in r: CGRect, colours: [RGB], ground: RGB, swaying times: Double = 0, _ c: inout GraphicsContext) {
        guard colours.count == 5 else { return }
        let s = r.width, moves = times != times.rounded(.down)
        func sway(_ i: Int) -> CGFloat { moves ? CGFloat(Hop.sway(times, i)) : 0 }
        func fill(_ p: Path, _ i: Int) { c.fill(p, with: .color(Color(i < 5 ? colours[i] : ground))) }
        func disc(_ x: CGFloat, _ y: CGFloat, _ q: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - q, y: y - q, width: q * 2, height: q * 2)) }
        switch self {
        case .stripes:
            c.clip(to: Path(r))
            for i in 0..<5 {
                let a = r.minX + s * (0.2 * CGFloat(i) + 0.13 * sway(4 - i))
                fill(Path { $0.addLines([CGPoint(x: a, y: r.maxY), CGPoint(x: a + s * 0.204, y: r.maxY),
                                         CGPoint(x: a + s * 1.204, y: r.minY), CGPoint(x: a + s, y: r.minY)]); $0.closeSubpath() }, i)
            }
        case .stairs:
            for i in 0..<5 {
                let h = s * 0.184, x = s * (0.62 - 0.155 * CGFloat(i) - 0.16 * sway(i))
                fill(Path(CGRect(x: r.minX + x, y: r.maxY - h * CGFloat(5 - i), width: s - x, height: h + 0.3)), i)
            }
        case .sunrise:
            c.clip(to: Path(r))
            for i in 0..<5 { fill(disc(r.maxX, r.maxY, s * max(0.05, 1 - 0.19 * CGFloat(i) + 0.12 * sway(4 - i))), i) }
        case .moon:
            // Discs that all touch at the upper right, the last one in the box's own colour: a crescent. Moving, it rolls once round.
            if moves {
                let t = times - times.rounded(.down), x = 1 - pow(1 - min(1, t * 1.25), 3)
                c.translateBy(x: r.maxX - s * 0.5, y: r.minY + s * 0.5); c.rotate(by: .radians(2 * .pi * x)); c.translateBy(x: -(r.maxX - s * 0.5), y: -(r.minY + s * 0.5))
            }
            for i in 0..<6 {
                let q = s * (0.44 - 0.052 * CGFloat(i))
                fill(disc(r.maxX - s * 0.16 - 0.8 * q, r.minY + s * 0.24 + 0.6 * q, q), i)
            }
        case .zigzag:
            c.clip(to: Path(r))
            for i in 0..<5 {
                let d = s * 0.2 * (1 + 0.7 * sway(i)), y = r.minY + s * (0.02 + 0.2 * CGFloat(i))
                let edge = (0...4).map { CGPoint(x: r.minX + s * CGFloat($0) / 4, y: y + ($0 % 2 == 0 ? d : 0)) }
                fill(Path { $0.addLines(edge + edge.reversed().map { CGPoint(x: $0.x, y: $0.y + d + 0.3) }); $0.closeSubpath() }, i)
            }
        case .wedge:
            for i in 0..<5 {
                let w = s * 0.184, h = s * (0.3 + 0.155 * CGFloat(i) + 0.20 * sway(4 - i))
                fill(Path(CGRect(x: r.maxX - w * CGFloat(5 - i), y: r.maxY - h, width: w + 0.3, height: h)), i)
            }
        case .flower:
            for i in 0..<5 {
                let a = Double(i) / 5 * 2 * .pi - .pi / 2 + 1.1 * Double(sway(0))
                fill(disc(r.maxX - s * 0.46 + cos(a) * s * 0.23, r.maxY - s * 0.44 + sin(a) * s * 0.23, s * 0.19), i)
            }
        }
    }
}

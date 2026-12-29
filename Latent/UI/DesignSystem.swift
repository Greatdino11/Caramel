import SwiftUI

// How Caramel looks, moves and feels, in one place. The screens use these and nothing of their own, so that a change here is a change everywhere.

// MARK: - Colour and type

/// The app is the icon's world: a dark camera, one piece of caramel, a cream wrapper that flares into film. Everything here is taken from it.
enum Theme {
    /// The one accent: what's on, what's chosen, what to press. Never decoration.
    static let caramel = Color(red: 0.96, green: 0.67, blue: 0.29)
    /// The piece of caramel itself, lit from above as on the icon: the shutter and the one main button of a screen.
    static let candy = LinearGradient(colors: [Color(red: 1, green: 0.77, blue: 0.42), Color(red: 0.90, green: 0.56, blue: 0.21)], startPoint: .top, endPoint: .bottom)
    /// What's written on caramel or cream.
    static let cocoa = Color(red: 0.17, green: 0.08, blue: 0.04)
    /// The wrapper: the ring round the shutter, a slip of paper. Lit from above too.
    static let cream = Color(red: 1, green: 0.95, blue: 0.87)
    static let paper = LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.91), Color(red: 0.96, green: 0.86, blue: 0.71)], startPoint: .top, endPoint: .bottom)
    /// The darkroom's lamp: only ever light (a glow behind something that's developing), never text or a control.
    static let safelight = Color(red: 0.78, green: 0.22, blue: 0.10)

    /// The camera's body, what's set into it, and what's pressed or lifted out of it.
    static let body = Color(red: 0.069, green: 0.063, blue: 0.059)
    /// The camera's own front, and the first page: dark grey with a trace of warmth (the user found brown too bright), light falling from above.
    static let shell = LinearGradient(colors: [Color(red: 0.090, green: 0.082, blue: 0.076), Color(red: 0.062, green: 0.057, blue: 0.053)], startPoint: .top, endPoint: .bottom)
    /// A sheet lies over the body: a shade nearer, with the light on its upper edge (`asSheet`).
    static let sheet = Color(red: 0.088, green: 0.081, blue: 0.076)
    static let panel = Color(red: 0.121, green: 0.111, blue: 0.104)
    static let raised = Color(red: 0.188, green: 0.173, blue: 0.162)
    static let line = Color(red: 1, green: 0.95, blue: 0.89).opacity(0.12)
    /// Round a photo that's being looked at or worked on. Almost no colour of its own: next to a tint, a photo's own warmth can't be judged.
    static let surround = Color(red: 0.050, green: 0.043, blue: 0.039)

    /// Text: what matters, what explains it, and what only labels it. All readable on `body`, `panel` and `raised` (at least 4.5 to 1).
    static let label = Color(red: 0.965, green: 0.935, blue: 0.890)
    static let soft = Color(red: 0.735, green: 0.695, blue: 0.650)
    static let dim = Color(red: 0.620, green: 0.580, blue: 0.535)

    // Text styles, so they grow with the text size set on the iPhone. Nothing is set smaller than `small`.
    /// Names, values and buttons are round, like the candy; sentences are the iPhone's own letters.
    static let title = Font.system(.title3, design: .rounded, weight: .bold)
    static let heading = Font.system(.subheadline, design: .rounded, weight: .bold)
    static let button = Font.system(.footnote, design: .rounded, weight: .bold)
    static let value = Font.system(.caption, design: .rounded, weight: .bold).monospacedDigit()
    static let small = Font.system(.caption, design: .rounded, weight: .bold)
    static let text = Font.subheadline
    static let note = Font.footnote

    /// A fixed size, for what's drawn rather than read (a numeral on a dial). Text uses the styles above.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// Distances, in steps of four.
enum Space {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 36
    /// From the side of the screen to what's on it.
    static let edge: CGFloat = 18
    /// The smallest thing a finger should be asked to hit.
    static let target: CGFloat = 44
}

enum Radius {
    /// `print`: a whole photo, as it lies on a table. The others are for pieces of the camera and small pictures.
    static let print: CGFloat = 3, s: CGFloat = 8, m: CGFloat = 14, l: CGFloat = 20, sheet: CGFloat = 30
    /// The icon's piece of caramel: its corner, for a side this long. Always `.continuous`.
    static func candy(_ side: CGFloat) -> CGFloat { side * 0.285 }
}

// MARK: - Motion

/// How long things take and how they stop. It follows from what they are: a control is there at once, the camera's body is heavy, a photo glides. None of
/// them goes past its place; what does is loose or soft, and says so where it's made (`Rocking`, `Splat`, the meter's needle).
enum Motion {
    /// Under the finger.
    static let press = Animation.easeOut(duration: 0.05)
    /// A choice changing, a row making room: there, and nothing more. What moves with Reduce Motion moves on this.
    static let quiet = Animation.spring(duration: 0.22, bounce: 0)
    /// A photo, or a page of them: it glides, and lies down.
    static let glide = Animation.spring(duration: 0.40, bounce: 0)
    /// Parts of the camera with some weight (the drum, the finder's blades, the other camera): slow to set off, braked to a stop.
    static var heavy: Animation { isReduced ? quiet : .timingCurve(0.55, 0, 0.12, 1, duration: 0.36) }
    /// A drop of caramel falling from the island: see `Splat`.
    static let drop = Animation.spring(duration: 0.34, bounce: 0.18)
    /// A new photo growing out of its slot: like something that's filled, not thrown.
    static let swell = Animation.spring(duration: 0.55, bounce: 0.12)
    /// Leaving for good: faster and faster.
    static let away = Animation.easeIn(duration: 0.15)
    /// Appearing and disappearing without going anywhere.
    static let fade = Animation.easeOut(duration: 0.18)
    /// One set of controls making way for another in the same place: the first is gone before the second is there to read.
    static let swapOut = Animation.easeOut(duration: 0.08), swapIn = Animation.easeOut(duration: 0.16).delay(0.10)
    /// A print coming up in the tray.
    static let develop = Animation.timingCurve(0.22, 0.4, 0.3, 1, duration: 2.6)

    static var isReduced: Bool {
        #if DEBUG
        if let pretended { return pretended }
        #endif
        return isReducedByPhone && !anyway
    }
    /// Reduce Motion is on in the iPhone's settings.
    static var isReducedByPhone: Bool { UIAccessibility.isReduceMotionEnabled }
    /// `Preferences.fullMotion`: they want it calm everywhere else, and Caramel moving.
    nonisolated(unsafe) static var anyway = UserDefaults.standard.bool(forKey: "fullMotion")
    #if DEBUG
    /// For the tests, which can't change the setting.
    nonisolated(unsafe) static var pretended: Bool?
    #endif

    /// How much further something thrown at `velocity` (points a second) would coast: decide where it lands from there, not from where it was let go.
    static func coast(_ velocity: CGFloat, rate: CGFloat = UIScrollView.DecelerationRate.fast.rawValue) -> CGFloat {
        velocity / 1000 * rate / (1 - rate)
    }

    /// When something on this spring is seen to arrive. It goes on settling for as long again, so what's felt can't wait for the end of it.
    static func contact(_ spring: Spring) -> Double {
        (1...240).lazy.map { Double($0) / 240 }.first { spring.value(fromValue: 0, toValue: 1, initialVelocity: 0, time: $0) >= 0.985 } ?? spring.duration
    }

    /// Past the end of its travel, something still follows the finger, less and less, up to `limit`.
    static func rubber(_ over: CGFloat, limit: CGFloat) -> CGFloat {
        let x = abs(over)
        return (over < 0 ? -1 : 1) * limit * (1 - 1 / (x * 0.55 / limit + 1))
    }
}

extension AnyTransition {
    /// Takes the place of something, or gives it up: see `Motion.swapOut`.
    static var swap: AnyTransition { .asymmetric(insertion: .opacity.animation(Motion.swapIn), removal: .opacity.animation(Motion.swapOut)) }
}

extension View {
    /// The ground every sheet has.
    func asSheet() -> some View {
        overlay(alignment: .top) { SheetEdge() }.presentationBackground(Theme.sheet).presentationCornerRadius(Radius.sheet)
    }

    /// The frame round a picture that's the chosen one: always this one. `radius` is the picture's own.
    func chosenRing(_ on: Bool, radius: CGFloat) -> some View {
        overlay { RoundedRectangle(cornerRadius: radius + 2.5, style: .continuous).stroke(Theme.caramel, lineWidth: 2).padding(-2.5).opacity(on ? 1 : 0) }
    }
}

/// The light along the upper edge of a sheet.
struct SheetEdge: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous)
            .strokeBorder(Theme.cream.opacity(0.20), lineWidth: 0.75)
            .frame(height: 120)
            .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.5)))
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// The main thing to do on a sheet.
struct PrimaryButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    init(_ title: String, busy: Bool = false, action: @escaping () -> Void) { self.title = title; self.busy = busy; self.action = action }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                if busy { ProgressView().tint(Theme.cocoa) }
                Text(title).font(Theme.heading)
            }
            .foregroundStyle(Theme.cocoa)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Capsule())
        }
        .buttonStyle(ToffeeStyle(fill: Theme.candy.shadow(.inner(color: .white.opacity(0.45), radius: 1, y: 1.5)).shadow(.inner(color: Theme.cocoa.opacity(0.25), radius: 3, y: -2))))
        .disabled(busy)
    }
}

extension View {
    /// A control that floats over something that shows through it (the viewfinder, a photo, photos scrolling by): clear glass where the iPhone has it,
    /// smoked toffee where it doesn't. Caramel glass means on. Never on the camera's body, where there's nothing to see through it, never on a photo's
    /// own content, and never one on top of another. The app is always dark, so words on glass stay light: it's smoked just enough for them to be read over a
    /// white sky. Several together go in a `GlassGroup`.
    /// `soft`: it gives and springs under the finger, as iOS has it. Only what the camera says does; on every button it was the same jelly everywhere.
    @ViewBuilder func floating(in shape: some Shape = Capsule(), on: Bool = false, soft: Bool = false) -> some View {
        if #available(iOS 26, *) {
            let glass = on ? Glass.regular.tint(Theme.caramel.opacity(0.9)) : Glass.regular.tint(.black.opacity(0.36))
            glassEffect(soft ? glass.interactive() : glass, in: shape)
        } else {
            background(on ? AnyShapeStyle(Theme.caramel) : AnyShapeStyle(Theme.body.opacity(0.72)), in: shape)
                .overlay(shape.stroke(.white.opacity(on ? 0 : 0.10), lineWidth: 0.5))
        }
    }

    /// In a `GlassGroup`: the same piece of glass before and after a change, so that it flows from one shape to the other.
    @ViewBuilder func samePiece(_ id: some Hashable & Sendable, in space: Namespace.ID) -> some View {
        if #available(iOS 26, *) { glassEffectID(id, in: space) } else { self }
    }

    /// At least a fingertip to aim at, whatever it looks like.
    func fingertip(_ side: CGFloat = Space.target) -> some View {
        frame(minWidth: side, minHeight: side).contentShape(Rectangle())
    }

    /// On the camera's body there's only so much room: text grows, but not without end.
    func deckType() -> some View { dynamicTypeSize(...DynamicTypeSize.xxLarge) }
    /// The lines of words there: they have the width of the screen, so they go on growing to where it's full.
    func deckLine() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility2) }

    /// Turns what's on the camera's body the right way up when the phone is held sideways.
    func upright(_ angle: Angle) -> some View { rotationEffect(angle).animation(Motion.quiet, value: angle) }
}

/// Pieces of glass near each other are drawn as one, so they look alike and can flow together. `spacing`: how near before they do.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26, *) { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}

/// "Can't now": a quick shake that dies away, once for every whole number `times` goes up by.
struct Shake: ViewModifier, Animatable {
    var times: CGFloat
    var animatableData: CGFloat { get { times } set { times = newValue } }
    func body(content: Content) -> some View {
        let t = times - times.rounded(.down)
        content.offset(x: 6 * sin(t * .pi * 6) * (1 - t))
    }
}

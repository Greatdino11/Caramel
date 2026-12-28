import SwiftUI

/// The first thing anyone sees: the icon, as large as life. The wrapper comes off, and the piece of caramel drops into the ring where it's the shutter.
/// One clock runs all of it, so that a touch can hurry it from wherever it is.
struct Unwrapping: View, Animatable {
    /// Seconds in, up to `length`.
    var time: Double
    /// The middle of the shutter, and the page it's on.
    let shutter: CGPoint
    let page: CGSize
    var animatableData: Double { get { time } set { time = newValue } }

    static let length = 1.34
    /// The caramel is in the ring: the real shutter comes in underneath, and the drawn one stays on it until it's surely there.
    static let landed = 1.1
    private static let fallsAt = 0.56
    private static let fall = Spring(duration: 0.46, bounce: 0.09)
    /// The cap of the shutter, as `ShutterButton` draws it.
    private static let cap = ShutterCap.side, eye = ShutterCap.lens

    /// 0 up to `a`, 1 from `b`, eased between.
    static func ease(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = min(1, max(0, (t - a) / (b - a)))
        return x * x * (3 - 2 * x)
    }

    var body: some View {
        if time < Self.length {
            let width = min(page.width * 0.84, page.height * 0.46, 420), big = width * 436 / 836
            let from = CGPoint(x: page.width / 2, y: page.height * 0.40)
            let ring = Self.ease(time, 0.62, 0.90)
            ZStack {
                Text("Caramel")
                    .font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Theme.label)
                    .opacity(1 - Self.ease(time, 0.24, 0.46))
                    .position(x: from.x, y: from.y + width * 0.56)
                ShutterWell().overlay(Circle().strokeBorder(Theme.paper, lineWidth: 4))
                    .frame(width: ShutterButton.size, height: ShutterButton.size)
                    .scaleEffect(0.8 + 0.2 * ring).opacity(ring)
                    .position(shutter)
                if time < Self.fallsAt {
                    CaramelMark(width: width, opened: Self.ease(time, 0.22, Self.fallsAt))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 9)
                        .position(from)
                } else {
                    candy(big).position(x: from.x + (shutter.x - from.x) * way, y: from.y + (shutter.y - from.y) * way)
                }
            }
            .frame(width: page.width, height: page.height)
            .accessibilityHidden(true)
        }
    }

    /// 0 where it's unwrapped, 1 in the ring.
    private var way: Double { Self.fall.value(fromValue: 0, toValue: 1, initialVelocity: 0, time: time - Self.fallsAt) }

    /// On its way it straightens up and its corners round off: what lands in the ring is the shutter's round cap.
    private func candy(_ big: CGFloat) -> some View {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * way }
        let side = mix(big, Self.cap), high = side * mix(0.936, 1)
        // Round well before it's there, so that nothing square is ever seen in the ring.
        let corner = Radius.candy(side) + (high / 2 - Radius.candy(side)) * Self.ease(way, 0, 0.5)
        // Down in the ring, the lens blinks: it's awake.
        let blink = Self.ease(time, 0.96, 1.02) * (1 - Self.ease(time, 1.04, 1.2))
        return ZStack {
            RoundedRectangle(cornerRadius: corner, style: .circular)
                .fill(Theme.candy.shadow(.inner(color: .white.opacity(0.6), radius: mix(side * 0.012, 1), y: mix(side * 0.018, 1.5)))
                    .shadow(.inner(color: Theme.cocoa.opacity(0.35), radius: mix(side * 0.04, 3), y: -mix(side * 0.03, 2.5))))
            CandyLens(side: mix(big * 0.633, Self.eye), open: 1 + 0.35 * blink)
        }
        .frame(width: side, height: high)
        .rotationEffect(.degrees(-22 * (1 - way)))
        .shadow(color: .black.opacity(mix(0.4, 0.7)), radius: max(0, mix(14, 2.5)), y: mix(9, 2))
    }
}

/// What's behind it: the page comes up while the caramel falls, and the real shutter is there from the moment it has landed.
struct ComesUp: ViewModifier, Animatable {
    var time: Double
    var shutter = false
    var animatableData: Double { get { time } set { time = newValue } }
    func body(content: Content) -> some View {
        content.opacity(shutter ? time < Unwrapping.landed ? 0 : 1 : Unwrapping.ease(time, 0.62, 1.1))
    }
}

/// Where the shutter is on the page.
struct ShutterPlace: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) { value = value ?? nextValue() }
}

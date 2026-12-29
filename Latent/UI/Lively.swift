import SwiftUI

// How things move by themselves. Each is made of something, and moves as that does: a box is stiff and rocks on its corners, film goes on by its teeth,
// syrup runs, a stamp comes down hard. Only what the camera says is soft. Each answers something that was done, is over in a moment, never holds anything
// up, and leaves everything exactly where it was. None of them with Reduce Motion.

/// How wide and how tall something is just now, of itself.
struct Squash: Equatable, Animatable {
    var x = 1.0, y = 1.0
    static let none = Squash()
    var animatableData: AnimatablePair<Double, Double> { get { .init(x, y) } set { x = newValue.first; y = newValue.second } }
}

/// A drop of caramel that has come down: drawn out by its fall, it spreads and settles. The one soft thing in the app.
struct Splat: ViewModifier {
    let times: Int
    static let flat = Squash(x: 1.05, y: 0.89), tall = Squash(x: 0.98, y: 1.05)
    private static let settling = Spring(duration: 0.28, bounce: 0.32)

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Squash.none, trigger: times) { v, s in
            v.scaleEffect(x: s.x, y: s.y, anchor: .top)
        } keyframes: { _ in
            let still = Motion.isReduced, flat = still ? Squash.none : Self.flat, tall = still ? Squash.none : Self.tall
            KeyframeTrack(\.x) { CubicKeyframe(flat.x, duration: 0.06); CubicKeyframe(tall.x, duration: 0.09); SpringKeyframe(1, duration: 0.3, spring: Self.settling) }
            KeyframeTrack(\.y) { CubicKeyframe(flat.y, duration: 0.06); CubicKeyframe(tall.y, duration: 0.09); SpringKeyframe(1, duration: 0.3, spring: Self.settling) }
        }
    }
}

// MARK: - Cardboard

/// A box that's been picked hops, tilted, comes down on one corner and rocks flat. It keeps its shape: it's cardboard. With `up` at 0 it's only put down.
struct Rocking: ViewModifier {
    let times: Int
    var up = 12.0
    /// When it comes down on its corner, from the start; when it's flat again.
    static let lands = 0.24, rests = 0.42

    struct Pose { var up = 0.0, tilt = 0.0 }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Pose(), trigger: times) { v, p in
            // Whichever way it leans, it stands on that corner.
            v.rotationEffect(.degrees(p.tilt), anchor: p.tilt > 0 ? .bottomTrailing : .bottomLeading).offset(y: -p.up)
        } keyframes: { [up] _ in
            let up = Motion.isReduced ? 0 : up, tilt = Motion.isReduced ? 0.0 : 1
            // Up it slows down, down it goes faster and faster.
            KeyframeTrack(\.up) { LinearKeyframe(up, duration: 0.13, timingCurve: .easeOut); LinearKeyframe(0, duration: Self.lands - 0.13, timingCurve: .easeIn) }
            KeyframeTrack(\.tilt) {
                LinearKeyframe(-6 * tilt, duration: 0.12, timingCurve: .easeOut); LinearKeyframe(5 * tilt, duration: Self.lands - 0.12, timingCurve: .easeInOut)
                LinearKeyframe(-1.8 * tilt, duration: 0.10, timingCurve: .easeInOut); LinearKeyframe(0, duration: Self.rests - Self.lands - 0.10, timingCurve: .easeIn)
            }
        }
    }
}

/// The boxes beside it are knocked as it lands: they tip away on their far corner, and fall back.
struct Knocked: ViewModifier {
    let times: Int
    /// Which side of the one that hopped, and how near: only -1 and 1 are touched.
    let place: Int
    func body(content: Content) -> some View {
        let way = abs(place) != 1 || Motion.isReduced ? 0 : 3.5 * Double(place)
        content.keyframeAnimator(initialValue: 0.0, trigger: times) { v, tilt in
            v.rotationEffect(.degrees(tilt), anchor: tilt > 0 ? .bottomTrailing : .bottomLeading)
        } keyframes: { _ in
            LinearKeyframe(0, duration: Rocking.lands - 0.02)
            LinearKeyframe(way, duration: 0.07, timingCurve: .easeOut)
            LinearKeyframe(0, duration: 0.10, timingCurve: .easeIn)
        }
    }
}

/// What's printed on a film's box moves once as the box is picked: a wave goes through it. Counted in picks: a whole number is at rest.
enum Hop {
    /// How long the whole of it takes.
    static let lasts = 0.6

    /// How far part `i` is moved, each a little after the one before: 0…1, and 0 at both ends.
    static func sway(_ times: Double, _ i: Int) -> Double {
        let t = min(1, max(0, (times - times.rounded(.down)) * 1.5 - 0.11 * Double(i)))
        return pow(sin(t * .pi), 2)
    }
}

/// The boxes are pushed into the row one after another, the first time the camera is seen: each stops hard against the one before.
struct Dealt: ViewModifier {
    let order: Int
    @State private var here = Motion.isReduced
    func body(content: Content) -> some View {
        content.offset(x: here ? 0 : 46).opacity(here ? 1 : 0)
            .onAppear {
                guard !here else { return }
                withAnimation(.timingCurve(0.4, 0, 0.9, 0.6, duration: 0.15).delay(0.05 + 0.055 * Double(order))) { here = true }
            }
    }
}

// MARK: - Film and machinery

/// Something with weight has dropped into it: it gives by a hair, straight down, and comes back.
struct Weighed: ViewModifier {
    let times: Int
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: times) { v, y in v.offset(y: y) } keyframes: { _ in
            LinearKeyframe(Motion.isReduced ? 0 : 3, duration: 0.035)
            LinearKeyframe(0, duration: 0.15, timingCurve: .easeOut)
        }
    }
}

/// The roll goes on by one frame, tooth by tooth, with the ratchet that's felt (`WindOn`): the last frame leaves at the bottom as the new one comes in.
/// Counted in frames: a whole number is at rest.
struct Winding<Last: View>: ViewModifier, Animatable {
    var frames: Double
    let height: CGFloat
    @ViewBuilder let last: Last
    var animatableData: Double { get { frames } set { frames = newValue } }
    /// Between two frames of a film there's a dark bar.
    private static var bar: CGFloat { 5 }

    func body(content: Content) -> some View {
        let t = frames - frames.rounded(.down), way = height + Self.bar, gone = way * WindOn.far(t * WindOn.end)
        content.clipped()          // a tall photo fills its square and more: the rest would show in the bar
            .offset(y: t == 0 ? 0 : gone - way)
            .overlay { if t > 0 { last.offset(y: gone) } }
            .background { if t > 0 { Color.black } }
    }
}

extension WindOn {
    /// How much of a frame has gone by after so many seconds, 0…1: a tooth at a time, each over at once.
    static func far(_ seconds: Double) -> Double {
        let steps = teeth + [end]
        return steps.reduce(0.0) { $0 + min(1, max(0, (seconds - $1) / 0.018 + 1)) } / Double(steps.count)
    }
}

/// What takes turns in one slot of the camera's body is on a drum: one side rolls away as the other comes round. 0: facing us. -1: gone over the top. 1: still below.
struct DrumFace: ViewModifier, Animatable {
    var turn: Double
    var animatableData: Double { get { turn } set { turn = newValue } }
    func body(content: Content) -> some View {
        let t = min(1.2, max(-1.2, turn)), seen = max(0, cos(t * .pi / 2))
        content
            .rotation3DEffect(.degrees(Motion.isReduced ? 0 : -t * 80), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
            .visualEffect { v, g in v.offset(y: Motion.isReduced ? 0 : sin(t * .pi / 2) * g.size.height * 0.52) }
            .opacity(turn == 0 ? 1 : pow(seen, 0.7))
    }
}

/// A marker that runs from one place to another: the end in front sets off first and the one behind follows, so that it's longer while it's on its way. It never
/// goes past its place. A line of syrup under a word is drawn far out; `thick`, it's one solid piece that only leans into its way and gets a little lower for it.
/// It has no waist: with one it looked like two circles.
struct Syrup<S: ShapeStyle>: View {
    /// Its two ends, in points from the left.
    let left: CGFloat, right: CGFloat
    let fill: S
    /// Put there, not poured.
    var still = false
    var thick = false
    /// Where its left end was: that says which end is in front.
    @State private var was: CGFloat?

    var body: some View {
        // Each end has a spring of its own, so each is in a view of its own.
        let goesRight = left >= was ?? left
        return LeftEnd(left: left, right: right, rightSpring: still ? nil : spring(front: goesRight), rest: right - left, fill: fill)
            .animation(still ? nil : spring(front: !goesRight), value: left)
            .onChange(of: left, initial: true) { was = left }
    }

    private func spring(front: Bool) -> Animation {
        Motion.isReduced ? Motion.quiet : .spring(duration: thick ? front ? 0.23 : 0.31 : front ? 0.20 : 0.44, bounce: 0)
    }

    private struct LeftEnd: View, Animatable {
        var left: CGFloat
        let right: CGFloat, rightSpring: Animation?, rest: CGFloat, fill: S
        var animatableData: CGFloat { get { left } set { left = newValue } }
        var body: some View { RightEnd(left: left, right: right, rest: rest, fill: fill).animation(rightSpring, value: right) }
    }

    private struct RightEnd: View, Animatable {
        var left: CGFloat
        var right: CGFloat
        let rest: CGFloat, fill: S
        var animatableData: CGFloat { get { right } set { right = newValue } }
        var body: some View { Marker(left: left, right: right, rest: rest).fill(fill) }
    }

    private struct Marker: Shape {
        let left: CGFloat, right: CGFloat, rest: CGFloat
        private let least: CGFloat = 6
        func path(in r: CGRect) -> Path {
            // As much of it as there was: what it gains in length it loses in height, all along.
            let w = max(least, right - left), h = r.height * min(1, max(0.7, (rest / w).squareRoot()))
            return Path(roundedRect: CGRect(x: min(left, right - least), y: r.midY - h / 2, width: w, height: h), cornerRadius: min(w, h) / 2)
        }
    }
}

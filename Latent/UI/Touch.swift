import SwiftUI

// What a finger does to things. It depends on what they're made of: words only dim, a key sinks, a print goes back a little as a whole, a box tips.
// Only a button of solid caramel is soft (`ToffeeStyle`): what gives is rare here, so that it means something.

/// Whether something is down, as it's to be seen: the shortest tap still shows.
struct Pressing<Content: View>: View {
    let pressed: Bool
    @ViewBuilder let content: (Bool) -> Content

    private static var least: Double { 0.08 }
    @State private var down = false
    @State private var since = Date.distantPast

    var body: some View {
        content(pressed || down)
            .onChange(of: pressed, initial: true) { _, now in
                if now { since = Date(); down = true; return }
                guard down else { return }
                let left = Self.least - Date().timeIntervalSince(since), mine = since
                guard left > 0 else { down = false; return }
                // Pressed again in the meantime: that press lets it up.
                Task { try? await Task.sleep(for: .seconds(left)); if since == mine { down = false } }
            }
    }
}

/// What it's made of, for a finger.
enum Touch {
    /// Words and rows: nothing to push.
    case words
    /// Something round or long to press: a short, straight travel.
    case key
    /// A picture, or a card with one on it: stiff.
    case print
    /// A film's box, standing on its row.
    case box

    /// How much light it keeps while it's down. With Reduce Motion that's all there is.
    var light: Double { Motion.isReduced ? 0.6 : self == .words ? 0.5 : self == .key ? 0.8 : 1 }
}

struct Touched: ViewModifier {
    let down: Bool
    var touch = Touch.words

    func body(content: Content) -> some View {
        let moves = down && !Motion.isReduced
        content
            .rotation3DEffect(.degrees(moves && touch == .box ? 13 : 0), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
            .scaleEffect(moves && touch == .print ? 0.97 : 1)
            .offset(y: moves && touch == .key ? 1.5 : 0)
            .opacity(down ? touch.light : 1)
            .animation(down ? Motion.press : .easeOut(duration: touch == .words ? 0.22 : 0.13), value: down)
    }
}

/// Every button.
struct PressStyle: ButtonStyle {
    var touch = Touch.words
    func makeBody(configuration: Configuration) -> some View {
        Pressing(pressed: configuration.isPressed) { configuration.label.modifier(Touched(down: $0, touch: touch)) }
    }
}

/// A button that is a piece of caramel gives like one: it sinks where it's pressed, its ends are squeezed out, and it takes its time to come back, with one slow
/// swell past flat. Thick, never a jiggle. Only what's solid caramel does.
struct ToffeeStyle<Fill: ShapeStyle>: ButtonStyle {
    let fill: Fill

    private static var sinking: Animation { .timingCurve(0.2, 0.7, 0.3, 1, duration: 0.16) }
    private static var swelling: Animation { .timingCurve(0.35, 0.2, 0.3, 2, duration: 0.6) }          // past its place once: the curve goes over 1

    func makeBody(configuration: Configuration) -> some View {
        Pressing(pressed: configuration.isPressed) { down in
            let gives = down && !Motion.isReduced
            configuration.label
                .visualEffect { v, g in v.offset(y: gives ? Toffee.depth(g.size) * 0.7 : 0) }
                .background { Toffee(sunk: gives ? 1 : 0).fill(fill) }
                .opacity(down ? Motion.isReduced ? 0.6 : 0.92 : 1)
                .animation(down ? Self.sinking : Self.swelling, value: gives)
                .animation(Motion.fade, value: down)
        }
    }
}

/// A bar of caramel lying down. 0: at rest, a capsule. 1: pressed in the middle.
struct Toffee: Shape {
    var sunk: Double
    var animatableData: Double { get { sunk } set { sunk = newValue } }

    /// How far the middle goes in: a short one less, or it would look bitten.
    static func depth(_ size: CGSize) -> CGFloat { min(size.height * 0.13, max(0, size.width - size.height) * 0.05) }

    func path(in r: CGRect) -> Path {
        let end = r.height / 2, deep = Self.depth(r.size) * sunk, out = deep * 0.6
        let a = r.minX - out + end, b = r.maxX + out - end, mid = r.midX, reach = (b - a) / 4
        return Path { p in
            p.move(to: CGPoint(x: a, y: r.minY))
            p.addCurve(to: CGPoint(x: mid, y: r.minY + deep), control1: CGPoint(x: a + reach, y: r.minY), control2: CGPoint(x: mid - reach, y: r.minY + deep))
            p.addCurve(to: CGPoint(x: b, y: r.minY), control1: CGPoint(x: mid + reach, y: r.minY + deep), control2: CGPoint(x: b - reach, y: r.minY))
            p.addArc(center: CGPoint(x: b, y: r.midY), radius: end, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: a, y: r.maxY))
            p.addArc(center: CGPoint(x: a, y: r.midY), radius: end, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        }
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
    static func press(_ touch: Touch) -> PressStyle { PressStyle(touch: touch) }
}

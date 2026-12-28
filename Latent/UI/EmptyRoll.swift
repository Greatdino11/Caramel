import SwiftUI

/// The roll before the first photo: the icon, with its film pulled out and nothing on it yet, and where to press.
struct EmptyRoll: View {
    @State private var pulled = Motion.isReduced
    @State private var nudge = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            PulledCandy(out: pulled ? 1 : 0)
                .frame(minHeight: 110, idealHeight: 250, maxHeight: 250)
                .accessibilityHidden(true)
            VStack(spacing: Space.s) {
                Text("Nothing on the roll yet").font(Theme.title).foregroundStyle(Theme.label)
                Text("Take a photo and it comes up here.").font(Theme.text).foregroundStyle(Theme.soft)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.xl)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.l)
            // Down to where the shutter is.
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.caramel)
                .offset(y: nudge ? 7 : 0)
                .padding(.bottom, Space.l)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            guard !Motion.isReduced else { return }
            withAnimation(.spring(duration: 0.95, bounce: 0.14).delay(0.2)) { pulled = true }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { nudge = true }
        }
    }
}

/// The icon. At 0 it's wrapped; at 1 the film on the right has been pulled out past the side of the screen.
private struct PulledCandy: View, Animatable {
    var out: Double
    var animatableData: Double { get { out } set { out = newValue } }

    var body: some View {
        GeometryReader { g in
            // The icon's own units, as in `CaramelMark`: the candy is 436 across, an end of the wrapper 340 high.
            let u = min(g.size.width * 0.30, g.size.height * 0.48) / 436
            ZStack {
                film(u).scaleEffect(x: -1)
                film(u, pulled: Film.pull * out)
                CandyCamera(side: 436 * u)
                    .shadow(color: Theme.cocoa.opacity(0.55), radius: 26 * u, y: 14 * u)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.35), radius: 60 * u, y: 40 * u)
            .rotationEffect(.degrees(-22 - 5 * (1 - out)))
            .position(x: g.size.width * 0.37, y: g.size.height * 0.60)
        }
    }

    private func film(_ u: CGFloat, pulled: CGFloat = 0) -> some View {
        Film(pulled: pulled, part: .base).fill(Theme.paper)
            .overlay { Film(pulled: pulled, part: .holes).fill(Theme.cocoa) }
            .overlay { Film(pulled: pulled, part: .frames).fill(LinearGradient(colors: [Theme.cocoa, Color(red: 0.25, green: 0.125, blue: 0.07)], startPoint: .top, endPoint: .bottom)) }
            .frame(width: 2 * Film.reach * u, height: 340 * u)
    }
}

/// The wrapper's right end, `pulled` that much further out of the pinch: its last edge is the icon's, and film with empty frames comes after it.
/// Measured in the icon's units from the middle of the candy, which is the middle of `rect`.
private struct Film: Shape {
    enum Part { case base, holes, frames }
    var pulled: CGFloat
    let part: Part
    var animatableData: CGFloat { get { pulled } set { pulled = newValue } }

    static let reach: CGFloat = 1700, pull: CGFloat = 1066
    private static let pinch: CGFloat = 196, flare: CGFloat = 196

    /// Half as high as the film is this far from the pinch: the icon's curve, or, once there's film after it, one that runs into the film without a corner.
    private func half(_ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, x / Self.flare)), out = min(1, max(0, pulled / 260))
        return 44 + 126 * (pow(t, 1.45) * (1 - out) + t * t * (3 - 2 * t) * out)
    }

    func path(in rect: CGRect) -> Path {
        let u = rect.height / 340, end = Self.flare + pulled
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (Self.pinch + x) * u, y: rect.midY + y * u) }
        /// Something printed on the film: gathered up with it in the pinch.
        func piece(_ x: CGFloat, _ y: CGFloat, _ size: CGSize, corner: CGFloat, turn: Double = 0, _ p: inout Path) {
            let k = half(x) / 170, middle = at(x, y * k)
            guard x > 100 else { return }
            let box = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            p.addPath(Path(roundedRect: box, cornerRadius: corner, style: .continuous),
                      transform: CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: turn * .pi / 180).scaledBy(x: u, y: u * k))
        }
        return Path { p in
            switch part {
            case .base:
                p.move(to: at(0, -44))
                for i in 1...24 { let x = Self.flare * CGFloat(i) / 24; p.addLine(to: at(x, -half(x))) }
                p.addLine(to: at(end, -170))
                p.addCurve(to: at(end, 170), control1: at(end + 34, -78), control2: at(end + 34, 78))
                p.addLine(to: at(Self.flare, 170))
                for i in (0..<24).reversed() { let x = Self.flare * CGFloat(i) / 24; p.addLine(to: at(x, half(x))) }
                p.closeSubpath()
            case .holes:
                for (x, y, turn) in [(-30.0, -105.0, -32.0), (-20, -37, -12), (-20, 37, 12), (-30, 105, 32)] {
                    piece(end + x, y, CGSize(width: 34, height: 34), corner: 9, turn: turn, &p)
                }
                for i in 0..<15 { for y in [-137.0, 137] { piece(end - 103 - CGFloat(i) * 66, y, CGSize(width: 34, height: 30), corner: 9, &p) } }
            case .frames:
                for i in 0..<3 { piece(end - 235 - CGFloat(i) * 330, 0, CGSize(width: 300, height: 204), corner: 22, &p) }
            }
        }
    }
}

#Preview { EmptyRoll().background(Theme.body) }

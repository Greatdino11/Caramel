import SwiftUI

/// The app's icon, drawn: a piece of caramel that is a camera, in a wrapper that flares into film. In its own units: the candy is 436 wide, the whole
/// thing 836. Decoration, so hidden from VoiceOver.
struct CaramelMark: View {
    var width: CGFloat = 160
    /// 0: wrapped, as on the icon. 1: the wrapper is off and gone.
    var opened: Double = 0
    /// How wide the lens is open, 1 as on the icon.
    var lens: Double = 1
    var tilt: Angle = .degrees(-22)

    var body: some View {
        let u = width / 836
        ZStack {
            HStack(spacing: 0) {
                WrapperEnd().scaleEffect(x: -1)
                Spacer(minLength: 0)
                WrapperEnd()
            }
            .frame(width: 836 * u, height: 340 * u)
            .modifier(Unwrap(by: opened, width: width))
            CandyCamera(side: 436 * u, lens: lens)
        }
        .frame(width: width, height: 408 * u)
        .rotationEffect(tilt)
        .accessibilityHidden(true)
    }

    private struct WrapperEnd: View {
        var body: some View {
            GeometryReader { geo in
                let u = geo.size.height / 340
                Wrapper().fill(Theme.paper)
                    .overlay {
                        ForEach(0..<4, id: \.self) { i in
                            let at = [(362.0, -105.0, -32.0), (372, -37, -12), (372, 37, 12), (362, 105, 32)][i]
                            RoundedRectangle(cornerRadius: 9 * u, style: .continuous).fill(Theme.cocoa).frame(width: 34 * u, height: 34 * u)
                                .rotationEffect(.degrees(at.2)).position(x: (at.0 - 196) * u, y: (at.1 + 170) * u)
                        }
                    }
            }
            .aspectRatio(222 / 340, contentMode: .fit)
        }
    }

    /// The two ends slide off sideways and fade.
    private struct Unwrap: ViewModifier, Animatable {
        var by: Double
        let width: CGFloat
        var animatableData: Double { get { by } set { by = newValue } }
        func body(content: Content) -> some View { content.scaleEffect(x: 1 + 0.55 * by, y: 1 + 0.12 * by).opacity(1 - min(1, max(0, by * 1.6 - 0.6))) }
    }
}

/// One end of the wrapper: pinched at the candy (left), flaring to a gently bowed edge of film.
struct Wrapper: Shape {
    func path(in rect: CGRect) -> Path {
        let u = rect.height / 340, mid = rect.midY
        func half(_ t: Double) -> Double { 44 + 126 * pow(t, 1.45) }
        return Path { p in
            p.move(to: CGPoint(x: rect.minX, y: mid - 44 * u))
            for i in 1...24 { let t = Double(i) / 24; p.addLine(to: CGPoint(x: rect.minX + 196 * t * u, y: mid - half(t) * u)) }
            p.addCurve(to: CGPoint(x: rect.minX + 196 * u, y: mid + 170 * u), control1: CGPoint(x: rect.minX + 230 * u, y: mid - 78 * u),
                       control2: CGPoint(x: rect.minX + 230 * u, y: mid + 78 * u))
            for i in (0..<24).reversed() { let t = Double(i) / 24; p.addLine(to: CGPoint(x: rect.minX + 196 * t * u, y: mid + half(t) * u)) }
            p.closeSubpath()
        }
    }
}

/// The candy alone: a soft square of caramel with the lens in it. The shutter is one of these.
struct CandyCamera: View {
    let side: CGFloat
    var lens: Double = 1

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.candy(side), style: .continuous)
                .fill(Theme.candy.shadow(.inner(color: .white.opacity(0.6), radius: side * 0.012, y: side * 0.018))
                    .shadow(.inner(color: Theme.cocoa.opacity(0.35), radius: side * 0.04, y: -side * 0.03)))
            CandyLens(side: side * 0.633, open: lens)
        }
        .frame(width: side, height: side * 0.936)
    }
}

/// Dark glass with the light in it.
struct CandyLens: View {
    let side: CGFloat
    var open: Double = 1

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(red: 0.29, green: 0.14, blue: 0.07), Color(red: 0.10, green: 0.04, blue: 0.016)], startPoint: .top, endPoint: .bottom)
                .shadow(.inner(color: .black.opacity(0.5), radius: side * 0.03, y: side * 0.03)))
            Circle().fill(Theme.paper).frame(width: side * 0.478, height: side * 0.478).scaleEffect(open)
        }
        .frame(width: side, height: side)
    }
}

#Preview { CaramelMark(width: 300).padding(80).background(Theme.body) }

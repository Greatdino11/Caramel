import SwiftUI

/// A small drawn view (evening, a lake, a house with its lamp on) for the pictures in Settings and Help.
/// `film`: 0 is the plain scene the viewfinder shows, 1 is a print of it.
enum SceneArt {
    private static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ k: Double) -> Color {
        Color(red: a.0 + (b.0 - a.0) * k, green: a.1 + (b.1 - a.1) * k, blue: a.2 + (b.2 - a.2) * k)
    }

    static func draw(_ ctx: GraphicsContext, in r: CGRect, film k: Double = 0) {
        var ctx = ctx
        ctx.clip(to: Path(r))
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        func fill(_ path: Path, _ top: Color, _ bottom: Color, _ y0: Double, _ y1: Double) {
            ctx.fill(path, with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: at(0, y0), endPoint: at(0, y1)))
        }
        // Sky
        ctx.fill(Path(r), with: .linearGradient(Gradient(stops: [
            .init(color: mix((0.40, 0.48, 0.60), (0.17, 0.31, 0.38), k), location: 0),
            .init(color: mix((0.62, 0.66, 0.72), (0.62, 0.52, 0.42), k), location: 0.55),
            .init(color: mix((0.80, 0.76, 0.70), (0.98, 0.72, 0.42), k), location: 1)]), startPoint: at(0, 0), endPoint: at(0, 0.58)))
        // Sun, with the glow film gives it
        let sun = at(0.70, 0.40), size = r.width * 0.055
        ctx.fill(Path(r), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.86, blue: 0.62).opacity(0.35 + 0.55 * k), .clear]),
                                                center: sun, startRadius: 0, endRadius: r.width * (0.24 + 0.24 * k)))
        ctx.fill(Path(ellipseIn: CGRect(x: sun.x - size, y: sun.y - size, width: size * 2, height: size * 2)),
                 with: .color(mix((0.98, 0.95, 0.88), (1, 0.93, 0.78), k)))
        // Far hills
        var far = Path()
        far.move(to: at(0, 0.53)); far.addCurve(to: at(0.55, 0.555), control1: at(0.16, 0.44), control2: at(0.34, 0.60))
        far.addCurve(to: at(1, 0.51), control1: at(0.72, 0.52), control2: at(0.86, 0.45)); far.addLine(to: at(1, 0.62)); far.addLine(to: at(0, 0.62)); far.closeSubpath()
        fill(far, mix((0.45, 0.51, 0.57), (0.36, 0.38, 0.38), k), mix((0.55, 0.58, 0.60), (0.55, 0.44, 0.34), k), 0.46, 0.62)
        // Lake, with the sun on it
        let lake = Path(CGRect(x: r.minX, y: at(0, 0.60).y, width: r.width, height: r.height * 0.4))
        fill(lake, mix((0.66, 0.67, 0.68), (0.80, 0.58, 0.38), k), mix((0.34, 0.41, 0.48), (0.12, 0.20, 0.23), k), 0.60, 0.94)
        for i in 0..<7 {
            let y = 0.618 + Double(i * i) * 0.0046 + Double(i) * 0.014, w = 0.05 + Double(i) * 0.022
            ctx.fill(Path(roundedRect: CGRect(x: at(0.70 - w / 2 + (i % 2 == 0 ? 0.012 : -0.014), 0).x, y: at(0, y).y, width: r.width * w, height: max(0.6, r.height * 0.0055)),
                          cornerRadius: 1), with: .color(Color(red: 1, green: 0.92, blue: 0.76).opacity(0.75 - Double(i) * 0.08)))
        }
        // Near bank, with the house
        var bank = Path()
        bank.move(to: at(0, 0.68)); bank.addCurve(to: at(0.62, 0.80), control1: at(0.22, 0.655), control2: at(0.46, 0.70))
        bank.addCurve(to: at(1, 0.90), control1: at(0.76, 0.88), control2: at(0.9, 0.89)); bank.addLine(to: at(1, 1)); bank.addLine(to: at(0, 1)); bank.closeSubpath()
        fill(bank, mix((0.27, 0.31, 0.29), (0.13, 0.16, 0.14), k), mix((0.15, 0.18, 0.17), (0.05, 0.06, 0.055), k), 0.66, 1)
        let dark = mix((0.20, 0.21, 0.22), (0.09, 0.09, 0.09), k)
        ctx.fill(Path(CGRect(origin: at(0.15, 0.565), size: CGSize(width: r.width * 0.23, height: r.height * 0.125))), with: .color(dark))
        var roof = Path()
        roof.move(to: at(0.115, 0.572)); roof.addLine(to: at(0.265, 0.495)); roof.addLine(to: at(0.415, 0.572)); roof.closeSubpath()
        ctx.fill(roof, with: .color(mix((0.15, 0.15, 0.16), (0.06, 0.06, 0.06), k)))
        let lamp = CGRect(origin: at(0.225, 0.60), size: CGSize(width: r.width * 0.075, height: r.width * 0.085))
        ctx.fill(Path(lamp.insetBy(dx: -r.width * 0.09, dy: -r.width * 0.09)),
                 with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.72, blue: 0.36).opacity(0.15 + 0.4 * k), .clear]),
                                       center: CGPoint(x: lamp.midX, y: lamp.midY), startRadius: 0, endRadius: r.width * 0.125))
        ctx.fill(Path(lamp), with: .color(mix((1, 0.90, 0.70), (1, 0.80, 0.46), k)))
        // Reeds
        for (x, h) in [(0.80, 0.10), (0.835, 0.14), (0.86, 0.09), (0.90, 0.12)] {
            var reed = Path(); reed.move(to: at(x, 0.93)); reed.addQuadCurve(to: at(x + 0.012, 0.90 - h), control: at(x - 0.006, 0.88 - h * 0.4))
            ctx.stroke(reed, with: .color(mix((0.18, 0.20, 0.19), (0.07, 0.08, 0.07), k)), lineWidth: max(0.8, r.width * 0.009))
        }
    }
}

/// The view, still.
struct ScenePicture: View {
    var film = 0.0
    var body: some View { Canvas { ctx, size in SceneArt.draw(ctx, in: CGRect(origin: .zero, size: size), film: film) }.accessibilityHidden(true) }
}

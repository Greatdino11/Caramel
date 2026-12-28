import SwiftUI
import WidgetKit

// What the widgets look like. Here and not in the widget extension so that the app can show them too (debug: -open widgets).

/// The camera's own colours: the widgets can't see the app's `Theme`.
enum WidgetInk {
    static let caramel = Color(red: 0.96, green: 0.67, blue: 0.29)
    static let candy = LinearGradient(colors: [Color(red: 1, green: 0.77, blue: 0.42), Color(red: 0.90, green: 0.56, blue: 0.21)], startPoint: .top, endPoint: .bottom)
    static let paper = LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.91), Color(red: 0.96, green: 0.86, blue: 0.71)], startPoint: .top, endPoint: .bottom)
    static let body = Color(red: 0.069, green: 0.063, blue: 0.059)
    /// The camera's front, light falling from above.
    static let shell = LinearGradient(colors: [Color(red: 0.090, green: 0.082, blue: 0.076), Color(red: 0.062, green: 0.057, blue: 0.053)], startPoint: .top, endPoint: .bottom)
    static let label = Color(red: 0.965, green: 0.935, blue: 0.890)
    static let soft = Color(red: 0.735, green: 0.695, blue: 0.650)
}

private extension Image {
    /// Where the Home Screen is tinted or clear, everything in a widget becomes one colour, except pictures that ask not to.
    @ViewBuilder func inItsOwnColours() -> some View {
        if #available(iOS 18, macOS 15, *) { widgetAccentedRenderingMode(.fullColor) } else { self }
    }
}

/// The photo, edge to edge, and in its corner the film it's on.
struct PhotoFace: View {
    let image: CGImage?
    let film: String
    /// Only where there's room for it.
    var taken: Date?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().inItsOwnColours().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) { if !film.isEmpty { FilmTab(film: film, taken: taken) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }

    private var spoken: String {
        var s = film.isEmpty ? "Photo" : "Photo on \(film)"
        if let taken { s += ", " + taken.formatted(.dateTime.day().month(.wide)) }
        return s
    }
}

/// A corner of the camera's body, with the film's name on it: readable whatever the photo is, and nothing over the rest of it.
struct FilmTab: View {
    let film: String
    var taken: Date?

    var body: some View {
        HStack(spacing: 7) {
            Text(film).foregroundStyle(WidgetInk.caramel).widgetAccentable()
            if let taken { Text(taken.formatted(.dateTime.day().month(.abbreviated))).foregroundStyle(WidgetInk.soft) }
        }
        .font(.system(.caption2, design: .rounded, weight: .bold))
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 8, trailing: 11))
        .background {
            // A picture and not a colour, so that it stays dark where the Home Screen is tinted: there every colour turns white.
            if let dark = Self.dark {
                Image(decorative: dark, scale: 1).resizable().inItsOwnColours()
                    .clipShape(UnevenRoundedRectangle(topTrailingRadius: 13, style: .continuous))
            }
        }
    }

    private static let dark: CGImage? = {
        let c = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        c?.setFillColor(red: 0.069, green: 0.063, blue: 0.059, alpha: 1)
        c?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return c?.makeImage()
    }()
}

/// Before there's a photo.
struct EmptyFace: View {
    var body: some View {
        VStack(spacing: 10) {
            WidgetMark(width: 104).padding(.vertical, 4)
            Text("Your photos\ncome up here")
                .font(.system(.caption, design: .rounded, weight: .semibold)).foregroundStyle(WidgetInk.label)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("No photos yet. Opens the camera.")
    }
}

/// The app's icon, drawn (`CaramelMark` in the app, which a widget can't see). The lens and the holes in the film are really cut out, so that it's still
/// a camera in a wrapper where the Home Screen paints everything one colour.
struct WidgetMark: View {
    var width: CGFloat = 104
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let u = width / 836
        ZStack {
            HStack(spacing: 0) {
                FilmEnd().fill(WidgetInk.paper, style: FillStyle(eoFill: true)).frame(width: 222 * u, height: 340 * u).scaleEffect(x: -1)
                Spacer(minLength: 0)
                FilmEnd().fill(WidgetInk.paper, style: FillStyle(eoFill: true)).frame(width: 222 * u, height: 340 * u)
            }
            if mode == .fullColor { Circle().fill(WidgetInk.body).frame(width: 280 * u, height: 280 * u) }
            CutCandy().fill(WidgetInk.candy, style: FillStyle(eoFill: true)).frame(width: 436 * u, height: 408 * u).widgetAccentable()
            Circle().fill(WidgetInk.paper).frame(width: 132 * u, height: 132 * u)
        }
        .frame(width: width, height: 408 * u)
        .rotationEffect(.degrees(-22))
        .accessibilityHidden(true)
    }

    private struct CutCandy: Shape {
        func path(in r: CGRect) -> Path {
            let lens = r.width * 276 / 436
            return Path { p in
                p.addRoundedRect(in: r, cornerSize: CGSize(width: r.width * 0.285, height: r.width * 0.285), style: .continuous)
                p.addEllipse(in: CGRect(x: r.midX - lens / 2, y: r.midY - lens / 2, width: lens, height: lens))
            }
        }
    }

    /// Pinched at the candy (left), flaring to a bowed edge of film with its four holes.
    private struct FilmEnd: Shape {
        func path(in r: CGRect) -> Path {
            let u = r.height / 340, mid = r.midY
            func edge(_ i: Int, _ side: CGFloat) -> CGPoint {
                let t = Double(i) / 24
                return CGPoint(x: r.minX + 196 * t * u, y: mid + side * (44 + 126 * pow(t, 1.45)) * u)
            }
            return Path { p in
                p.addLines((0...24).map { edge($0, -1) })
                p.addCurve(to: edge(24, 1), control1: CGPoint(x: r.minX + 230 * u, y: mid - 78 * u), control2: CGPoint(x: r.minX + 230 * u, y: mid + 78 * u))
                for i in (0..<24).reversed() { p.addLine(to: edge(i, 1)) }
                p.closeSubpath()
                for (x, y, turn) in [(166.0, -105.0, -32.0), (176, -37, -12), (176, 37, 12), (166, 105, 32)] {
                    p.addPath(Path(roundedRect: CGRect(x: -17, y: -17, width: 34, height: 34), cornerRadius: 9, style: .continuous),
                              transform: CGAffineTransform(translationX: r.minX + x * u, y: mid + y * u).scaledBy(x: u, y: u).rotated(by: turn * .pi / 180))
                }
            }
        }
    }
}

// MARK: - Lock Screen

/// The frame counter: the number, in a dial that fills up over a roll of 36.
struct CounterDial: View {
    let count: Int

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Canvas { ctx, size in
                let r = min(size.width, size.height) / 2 - 2, mid = CGPoint(x: size.width / 2, y: size.height / 2)
                let on = count == 0 ? 0 : (count - 1) % 36 + 1
                for i in 0..<36 {
                    let a = Double(i) / 36 * 2 * .pi - .pi / 2
                    var tick = Path()
                    tick.move(to: CGPoint(x: mid.x + cos(a) * r, y: mid.y + sin(a) * r))
                    tick.addLine(to: CGPoint(x: mid.x + cos(a) * (r - 5), y: mid.y + sin(a) * (r - 5)))
                    ctx.stroke(tick, with: .color(.white.opacity(i < on ? 1 : 0.35)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                }
            }
            .widgetAccentable()
            Text(verbatim: "\(count)").font(.system(size: 22, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 13)
        }
    }
}

/// A piece of film: the holes along its edges, and between them what's printed there.
struct FilmPiece: View {
    let film: String
    let count: Int

    var body: some View {
        VStack(spacing: 4) {
            Holes()
            VStack(alignment: .leading, spacing: 1) {
                Text(film).font(.system(.headline, design: .rounded, weight: .bold)).widgetAccentable()
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 5) {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 9))
                    Text(verbatim: String(format: "%03d", count)).font(.system(.callout, design: .rounded, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Holes()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Holes: View {
        var body: some View {
            Canvas { ctx, size in
                let step: CGFloat = 11, w: CGFloat = 6
                let n = Int((size.width + step - w) / step), left = (size.width - (CGFloat(n) * step - (step - w))) / 2
                for i in 0..<n {
                    ctx.fill(Path(roundedRect: CGRect(x: left + CGFloat(i) * step, y: 0, width: w, height: size.height), cornerRadius: 1.6), with: .color(.white.opacity(0.5)))
                }
            }
            .frame(height: 4.5)
        }
    }
}

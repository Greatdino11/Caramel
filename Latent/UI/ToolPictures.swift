import SwiftUI

/// A choice with a drawing of what it does. On: boxed in, and the drawing filled.
struct PictureChip<Picture: View>: View {
    let title: String
    let on: Bool
    /// The drawing beside the name instead of over it.
    var wide = false
    let action: () -> Void
    @ViewBuilder var picture: Picture

    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        Button {
            Feedback.selection(); action()
        } label: {
            Group {
                if wide {
                    HStack(spacing: 6) {
                        if type < .xLarge { drawing(18, 18) }                    // bigger words need the room
                        name.minimumScaleFactor(0.7)
                    }
                } else {
                    VStack(spacing: 4) { drawing(30, 26); name.minimumScaleFactor(0.7) }
                }
            }
            .foregroundStyle(on ? Theme.caramel : Theme.label)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? Theme.raised : Theme.panel, in: shape)
            .overlay(shape.strokeBorder(on ? Theme.caramel : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var name: some View { Text(title).font(Theme.small).lineLimit(1) }
    private func drawing(_ w: CGFloat, _ h: CGFloat) -> some View { picture.frame(width: w, height: h).accessibilityHidden(true) }
}

/// The negative, and what's cut from it.
struct CropPicture: View {
    let negative: CGSize
    let aspect: AspectRatio?
    let shift: Double
    let on: Bool

    var body: some View {
        Canvas { ctx, size in
            let k = min((size.width - 1) / negative.width, (size.height - 1) / negative.height)
            let n = CGRect(x: (size.width - negative.width * k) / 2, y: (size.height - negative.height * k) / 2, width: negative.width * k, height: negative.height * k)
            // Drawn a hundred times larger: the real crop is rounded to whole pixels.
            let r = FilmPipeline.cropRect(CGRect(x: 0, y: 0, width: n.width * 100, height: n.height * 100), to: aspect, shift: shift)
            let cut = CGRect(x: n.minX + r.minX / 100, y: n.maxY - r.maxY / 100, width: r.width / 100, height: r.height / 100)
            ctx.stroke(Path(roundedRect: n, cornerRadius: 1.5), with: .style(.foreground.opacity(aspect == nil ? 1 : 0.4)), lineWidth: 1)
            ctx.fill(Path(roundedRect: cut, cornerRadius: 1.5), with: .style(.foreground.opacity(on ? 1 : 0.55)))
        }
    }
}

/// A small landscape in each border.
struct BorderPicture: View {
    let border: FrameStyle

    var body: some View {
        Canvas { ctx, size in
            let whole = CGRect(x: (size.width - 20) / 2, y: 0, width: 20, height: size.height)
            var photo = whole
            switch border {
            case .none: break
            case .white, .black:
                ctx.fill(Path(whole), with: .color(Color(white: border == .white ? 0.96 : 0.02)))
                ctx.stroke(Path(whole.insetBy(dx: 0.25, dy: 0.25)), with: .color(Theme.cream.opacity(0.35)), lineWidth: 0.5)
                photo = CGRect(x: whole.minX + 2, y: 2, width: 16, height: size.height - 7)
            case .film:
                ctx.fill(Path(whole), with: .color(Color(red: 0.16, green: 0.10, blue: 0.07)))
                for x in [whole.minX + 1.2, whole.maxX - 3.2] {
                    for i in 0..<6 { ctx.fill(Path(roundedRect: CGRect(x: x, y: 1.6 + CGFloat(i) * 4.2, width: 2, height: 2.4), cornerRadius: 0.5), with: .color(Theme.cream.opacity(0.85))) }
                }
                photo = whole.insetBy(dx: 4.6, dy: 1.5)
            }
            ctx.fill(Path(photo), with: .linearGradient(Gradient(colors: [Color(red: 0.45, green: 0.60, blue: 0.72), Color(red: 0.80, green: 0.76, blue: 0.66)]),
                                                        startPoint: CGPoint(x: 0, y: photo.minY), endPoint: CGPoint(x: 0, y: photo.midY + 2)))
            var hill = Path()
            hill.move(to: CGPoint(x: photo.minX, y: photo.maxY)); hill.addLine(to: CGPoint(x: photo.minX, y: photo.midY + 4))
            hill.addQuadCurve(to: CGPoint(x: photo.maxX, y: photo.midY + 2), control: CGPoint(x: photo.midX, y: photo.midY - 3))
            hill.addLine(to: CGPoint(x: photo.maxX, y: photo.maxY)); hill.closeSubpath()
            ctx.fill(hill, with: .color(Color(red: 0.27, green: 0.34, blue: 0.22)))
        }
    }
}

/// How each lens draws a light that's out of focus. Nil: sharp.
struct BlurPicture: View {
    let lens: PortraitLens?

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            switch lens {
            case nil:
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .foreground)
                for i in 0..<4 {
                    let a = Double(i) * .pi / 2
                    var ray = Path()
                    ray.move(to: CGPoint(x: c.x + 4.5 * cos(a), y: c.y + 4.5 * sin(a))); ray.addLine(to: CGPoint(x: c.x + 7.5 * cos(a), y: c.y + 7.5 * sin(a)))
                    ctx.stroke(ray, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
            case .classic:
                let disc = Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16))
                ctx.clipToLayer { $0.fill(disc, with: .radialGradient(Gradient(colors: [.black, .black.opacity(0.05)]), center: c, startRadius: 0, endRadius: 8.5)) }
                ctx.fill(disc, with: .foreground)
            case .bubble:
                let disc = Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
                ctx.fill(disc, with: .style(.foreground.opacity(0.3)))
                ctx.stroke(disc, with: .foreground, lineWidth: 2)
            case .swirl:
                for i in 0..<6 {
                    var spot = ctx
                    spot.translateBy(x: c.x, y: c.y); spot.rotate(by: .degrees(Double(i) * 60))
                    spot.fill(Path(ellipseIn: CGRect(x: -3, y: -8.5, width: 6, height: 3)), with: .foreground)
                }
            }
        }
    }
}

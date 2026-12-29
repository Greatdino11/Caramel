import SwiftUI

/// What's drawn on the viewfinder, with a small one beside the switches that shows what each does.
struct ViewfinderPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: Space.l) {
            if typeSize.isAccessibilitySize {
                SmallViewfinder(prefs: model.prefs).frame(width: 150, height: 200)
                switches
            } else {
                HStack(spacing: Space.l) {
                    SmallViewfinder(prefs: model.prefs).frame(width: 114, height: 152)
                    switches
                }
            }
        }
        .padding(.vertical, Space.s)
    }

    private var switches: some View {
        @Bindable var prefs = model.prefs
        return VStack(spacing: Space.xs) {
            Toggle("Grid", isOn: $prefs.showGrid.animation(Motion.quiet)).frame(minHeight: 48)
            Toggle("Level", isOn: $prefs.showLevel.animation(Motion.quiet)).frame(minHeight: 48)
            Toggle("Light meter", isOn: $prefs.showMeter.animation(Motion.quiet)).frame(minHeight: 48)
        }
        .font(Theme.text).foregroundStyle(Theme.label)
    }
}

/// A viewfinder in little, with what the real one would show.
private struct SmallViewfinder: View {
    let prefs: Preferences
    /// The level's line and the meter's needle swing to rest when they come on.
    @State private var tilt = 0.0
    @State private var needle = 0.0

    var body: some View {
        GeometryReader { geo in
            let frame = Viewfinder.frameRect(in: geo.size, aspect: prefs.aspect)
            ZStack {
                ScenePicture()
                Mask(frame: frame.insetBy(dx: 0.5, dy: 0.5)).fill(.black.opacity(0.78), style: FillStyle(eoFill: true))
                Window(frame: frame.insetBy(dx: 0.5, dy: 0.5)).stroke(.white.opacity(0.45), lineWidth: 1)
                if prefs.showGrid {
                    Thirds(frame: frame).stroke(.white.opacity(0.7), lineWidth: 0.75).transition(.opacity)
                }
                if prefs.showLevel {
                    HStack(spacing: 4) {
                        Capsule().frame(width: 6, height: 1.5)
                        Capsule().frame(width: 24, height: 1.5).rotationEffect(.degrees(tilt))
                        Capsule().frame(width: 6, height: 1.5)
                    }
                    .foregroundStyle(Theme.caramel)
                    .shadow(color: .black.opacity(0.5), radius: 1)
                    .position(x: frame.midX, y: frame.midY)
                    .onAppear { swing($tilt, from: -16) }
                    .transition(.opacity)
                }
                if prefs.showMeter {
                    ZStack(alignment: .bottom) {
                        HStack(spacing: 4) {
                            ForEach(-2..<3) { i in Capsule().fill(Theme.cream.opacity(i == 0 ? 0.95 : 0.6)).frame(width: 1, height: i == 0 ? 7 : 4) }
                        }
                        .frame(height: 13, alignment: .top)
                        Triangle().fill(Theme.caramel).frame(width: 5, height: 4).offset(x: needle)
                    }
                    .padding(.horizontal, 5).padding(.vertical, 4)
                    .background(Theme.smoked, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .position(x: frame.maxX - (frame.width < 60 ? frame.width / 2 : 23), y: frame.minY + 15)
                    .onAppear { swing($needle, from: -9) }
                    .transition(.opacity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func swing(_ value: Binding<Double>, from: Double) {
        guard !Motion.isReduced else { return }
        value.wrappedValue = from
        withAnimation(.spring(duration: 0.6, bounce: 0.35)) { value.wrappedValue = 0 }
    }

    /// Shapes whose frame can move, so a new aspect slides into place.
    private struct Window: Shape {
        var frame: CGRect
        var animatableData: CGRect.AnimatableData { get { frame.animatableData } set { frame.animatableData = newValue } }
        func path(in rect: CGRect) -> Path { Path(frame) }
    }
    private struct Mask: Shape {
        var frame: CGRect
        var animatableData: CGRect.AnimatableData { get { frame.animatableData } set { frame.animatableData = newValue } }
        func path(in rect: CGRect) -> Path { var p = Path(rect.insetBy(dx: -2, dy: -2)); p.addRect(frame); return p }
    }
    private struct Thirds: Shape {
        var frame: CGRect
        var animatableData: CGRect.AnimatableData { get { frame.animatableData } set { frame.animatableData = newValue } }
        func path(in rect: CGRect) -> Path {
            Path { p in
                for i in 1...2 {
                    let x = frame.minX + frame.width * CGFloat(i) / 3, y = frame.minY + frame.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: frame.minY)); p.addLine(to: CGPoint(x: x, y: frame.maxY))
                    p.move(to: CGPoint(x: frame.minX, y: y)); p.addLine(to: CGPoint(x: frame.maxX, y: y))
                }
            }
        }
    }
    private struct Triangle: Shape {
        func path(in r: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: r.midX, y: r.minY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); $0.addLine(to: CGPoint(x: r.minX, y: r.maxY)); $0.closeSubpath() }
        }
    }
}

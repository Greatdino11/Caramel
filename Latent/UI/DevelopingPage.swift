import SwiftUI

/// The page of a photo that's still in the tray, and then the photo coming up in it.
@MainActor @Observable
final class TrayModel {
    /// Width by height of the photo expected, until it's there.
    var shape: CGFloat = 2.0 / 3
    private(set) var image: UIImage?
    private(set) var progress = 0.0
    private(set) var wet = 1.0

    func develop(_ image: UIImage) {
        withAnimation(Motion.isReduced ? nil : Motion.settle) { self.image = image }
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.3) : Motion.develop) { progress = 1 }
        withAnimation(.easeOut(duration: Motion.isReduced ? 0.3 : 1.8)) { wet = 0 }
    }
}

struct TrayView: View {
    let tray: TrayModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let shape = tray.image.map { $0.size.width / max($0.size.height, 1) } ?? tray.shape
        ZStack {
            Theme.surround.overlay(.black.opacity(0.45))
            if let image = tray.image {
                Image(uiImage: image).resizable().scaledToFill()
                    .develop(tray.progress)
                    .transition(.opacity)
            }
            lamp.opacity(tray.wet)
            WaitingLens(done: tray.image != nil)
        }
        .aspectRatio(shape, contentMode: .fit)
        .clipped()
        .overlay { Rectangle().strokeBorder(Theme.cream.opacity(0.07 * tray.wet), lineWidth: 1) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The safelight on the bath, swaying as the tray is rocked.
    @ViewBuilder private var lamp: some View {
        if still { glow(0) } else {
            Color.clear.phaseAnimator([-1.0, 1.0]) { _, side in glow(side) } animation: { _ in .easeInOut(duration: 2.2) }
        }
    }

    private func glow(_ side: Double) -> some View {
        GeometryReader { g in
            let long = max(g.size.width, g.size.height)
            ZStack {
                RadialGradient(colors: [Theme.safelight.opacity(0.62), Theme.safelight.opacity(0.18), .clear],
                               center: UnitPoint(x: 0.5 + side * 0.12, y: 0.42), startRadius: 0, endRadius: long * 0.62)
                // Its reflection, sliding over the surface the other way.
                Ellipse().fill(Theme.safelight.opacity(0.34)).blur(radius: 22)
                    .frame(width: g.size.width * 0.5, height: long * 0.035)
                    .rotationEffect(.degrees(-7 + side * 2))
                    .position(x: g.size.width * (0.5 - side * 0.10), y: g.size.height * (0.68 + side * 0.012))
            }
        }
        .blendMode(.plusLighter)
    }
}

/// Still developing: the camera's lens under the safelight, opening slowly. When the photo is there it opens all the way and is gone.
private struct WaitingLens: View {
    let done: Bool
    @State private var open = Motion.isReduced ? 1 : 0.14
    /// Cream, as it looks by a red lamp.
    private static let lamp = Color(red: 1, green: 0.74, blue: 0.46)

    var body: some View {
        VStack(spacing: Space.l) {
            CandyLens(side: 76, open: open)
                .overlay { Circle().strokeBorder(Theme.cream.opacity(0.14), lineWidth: 1) }
                .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                .scaleEffect(done && !Motion.isReduced ? 1.3 : 1)
            Text("Developing").font(Theme.heading).foregroundStyle(Theme.label)
        }
        .colorMultiply(Self.lamp)
        .opacity(done ? 0 : 1)
        .animation(.easeOut(duration: 0.3), value: done)
        .deckType()
        .onAppear { withAnimation(Motion.isReduced ? nil : .timingCurve(0.2, 0.5, 0.35, 1, duration: 7)) { open = 1 } }
        .accessibilityHidden(true)
    }
}

/// The tray inside UIKit's page.
final class TrayHolder: UIView {
    init(_ tray: TrayModel, frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let content = UIHostingConfiguration { TrayView(tray: tray) }.margins(.all, 0).makeContentView()
        content.frame = bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.backgroundColor = .clear
        addSubview(content)
    }
    required init?(coder: NSCoder) { nil }
}

/// A thin line that fills while a change is being developed: quickly at first, and never quite there before the print is.
struct DevelopLine: View {
    let busy: Bool
    /// About how long it takes, from the last time.
    let seconds: Double
    @State private var part = 0.0
    @State private var shown = false

    var body: some View {
        Capsule().fill(Theme.caramel)
            .frame(height: 2)
            .scaleEffect(x: part, anchor: .leading)
            .opacity(shown ? 1 : 0)
            .onChange(of: busy, initial: true) { _, busy in
                if busy {
                    part = 0.02; shown = true
                    withAnimation(.timingCurve(0.12, 0.6, 0.35, 1, duration: max(seconds, 0.8) * 1.6)) { part = 0.94 }
                } else if shown {
                    withAnimation(.easeOut(duration: 0.18)) { part = 1 }
                    withAnimation(.easeOut(duration: 0.3).delay(0.14)) { shown = false }
                }
            }
            .accessibilityHidden(true)
    }
}

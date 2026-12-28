import SwiftUI

/// The phone app's colours: a dark camera, one piece of caramel, a cream wrapper.
enum Ink {
    static let caramel = Color(red: 0.96, green: 0.67, blue: 0.29)
    static let candy = LinearGradient(colors: [Color(red: 1, green: 0.77, blue: 0.42), Color(red: 0.90, green: 0.56, blue: 0.21)], startPoint: .top, endPoint: .bottom)
    /// What's written on caramel.
    static let cocoa = Color(red: 0.17, green: 0.08, blue: 0.04)
    static let paper = LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.91), Color(red: 0.96, green: 0.86, blue: 0.71)], startPoint: .top, endPoint: .bottom)
    /// The camera's front, light falling from above.
    static let shell = LinearGradient(colors: [Color(red: 0.090, green: 0.082, blue: 0.076), Color(red: 0.062, green: 0.057, blue: 0.053)], startPoint: .top, endPoint: .bottom)
    static let body = Color(red: 0.069, green: 0.063, blue: 0.059)
    /// Round a photo, and the slot the shutter sits in: next to nothing.
    static let surround = Color(red: 0.050, green: 0.043, blue: 0.039)
    static let panel = Color(red: 0.150, green: 0.138, blue: 0.129)
    static let label = Color(red: 0.965, green: 0.935, blue: 0.890)
    static let soft = Color(red: 0.735, green: 0.695, blue: 0.650)
}

/// The camera's shutter on the wrist: the self-timer on its left and the last photo on its right.
struct ShutterPage: View {
    let camera: CameraState
    @Binding var timer: Int
    var touch: () -> Void = {}
    var press: () -> Void = {}
    var showPhoto: () -> Void = {}

    var body: some View {
        GeometryReader { room in
            let row = min(44, room.size.height * 0.27)
            VStack(spacing: 6) {
                ShutterLamp(camera: camera, touch: touch, press: press)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let trouble = camera.trouble {
                    Text(trouble.words).font(.footnote).foregroundStyle(Ink.label)
                        .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: row)
                        .padding(.horizontal, 6)
                } else {
                    HStack(spacing: 6) {
                        TimerButton(seconds: $timer, side: row)
                        Text(camera.film)
                            .font(.system(.footnote, design: .rounded, weight: .bold)).foregroundStyle(Ink.label)
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Film: \(camera.film)")
                        LastPhoto(photo: camera.photo, side: row, open: showPhoto)
                    }
                    .frame(height: row)
                }
            }
            .padding(.horizontal, room.size.width * 0.045)
            .animation(.spring(duration: 0.28, bounce: 0), value: camera.trouble)
        }
    }
}

private extension CameraState.Trouble {
    var words: String {
        switch self {
        case .away: "Your iPhone is out of reach"
        case .phone(let why): why
        }
    }
}

/// The same as on the phone: a round of caramel in a ring of cream. Dark, with a phone on it, when a press wouldn't take a photo.
struct ShutterLamp: View {
    let camera: CameraState
    var touch: () -> Void = {}
    var press: () -> Void = {}
    @State private var shake = 0.0
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        Button(action: press) {
            GeometryReader { g in
                let side = min(g.size.width, g.size.height, 124)
                ZStack {
                    Circle().fill(Ink.surround)
                    Circle().strokeBorder(Ink.paper, lineWidth: side * 0.05).opacity(camera.trouble == nil ? 1 : 0.4)
                    WatchCap(camera: camera, side: side * 0.8, dimmed: dimmed)
                }
                .frame(width: side, height: side)
                .position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }
        .buttonStyle(LampStyle(touch: touch))
        .doubleTapPresses()
        .offset(x: shake)
        .onChange(of: camera.refused) {
            guard !still else { return }
            withAnimation(.linear(duration: 0.05)) { shake = 5 } completion: { withAnimation(.spring(duration: 0.3, bounce: 0.6)) { shake = 0 } }
        }
        .accessibilityLabel(camera.countdown > 0 ? "Cancel the self-timer" : "Take photo")
        .accessibilityValue(camera.countdown > 0 ? "\(camera.countdown) seconds left" : "")
    }
}

private struct WatchCap: View {
    let camera: CameraState
    let side: CGFloat
    let dimmed: Bool
    @Environment(\.sunk) private var sunk

    var body: some View {
        let shape = Circle()
        ZStack {
            if let trouble = camera.trouble {
                shape.fill(Ink.panel.opacity(0.75))
                shape.strokeBorder(Ink.soft.opacity(0.7), lineWidth: 1.5)
                Image(systemName: trouble == .away ? "iphone.slash" : "iphone").font(.system(size: side * 0.36, weight: .medium)).foregroundStyle(Ink.soft)
            } else {
                if dimmed {
                    shape.strokeBorder(Ink.caramel, lineWidth: 2)
                } else {
                    shape.fill(Ink.candy.shadow(.inner(color: .white.opacity(0.6), radius: side * 0.015, y: side * 0.024))
                        .shadow(.inner(color: Ink.cocoa.opacity(0.35), radius: side * 0.05, y: -side * 0.04)))
                }
                if camera.countdown > 0 {
                    Text(verbatim: "\(camera.countdown)").font(.system(size: side * 0.57, weight: .bold, design: .rounded))
                        .foregroundStyle(dimmed ? Ink.caramel : Ink.cocoa)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.spring(duration: 0.28, bounce: 0), value: camera.countdown)
                } else if camera.waiting {
                    ProgressView().tint(Ink.cocoa)
                } else {
                    lens
                }
            }
        }
        .frame(width: side, height: side)
        .keyframeAnimator(initialValue: 0.0, trigger: camera.taken) { cap, light in
            cap.overlay(shape.fill(Ink.label.opacity(light)))
        } keyframes: { _ in
            LinearKeyframe(0.9, duration: 0.05)
            CubicKeyframe(0, duration: 0.45)
        }
        .scaleEffect(sunk ? 0.94 : 1)
        .brightness(sunk ? -0.12 : 0)
        .shadow(color: .black.opacity(sunk || dimmed ? 0 : 0.6), radius: 2.5, y: 2)
    }

    /// Dark glass with the light in it. It opens under the finger.
    @ViewBuilder private var lens: some View {
        let glass = side * 0.5625
        if dimmed {
            Circle().strokeBorder(Ink.caramel, lineWidth: 1.5).frame(width: glass, height: glass)
        } else {
            Circle().fill(LinearGradient(colors: [Color(red: 0.29, green: 0.14, blue: 0.07), Color(red: 0.10, green: 0.04, blue: 0.016)], startPoint: .top, endPoint: .bottom))
                .frame(width: glass, height: glass)
            Circle().fill(Ink.paper).frame(width: glass * 0.478, height: glass * 0.478).scaleEffect(sunk ? 1.35 : 1)
        }
    }
}

private struct Sunk: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    /// The shutter is under a finger.
    var sunk: Bool { get { self[Sunk.self] } set { self[Sunk.self] = newValue } }
}

private struct LampStyle: ButtonStyle {
    var touch: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Circle())
            .environment(\.sunk, configuration.isPressed)
            .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
            .animation(.spring(duration: 0.16, bounce: 0), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { touch() } }
    }
}

private extension View {
    /// Thumb and finger tapped together take the photo, on watches that can feel that.
    @ViewBuilder func doubleTapPresses() -> some View {
        #if os(watchOS)
        if #available(watchOS 11, *) { handGestureShortcut(.primaryAction) } else { self }
        #else
        self
        #endif
    }
}

/// Off, 3 or 10 seconds. On, it's lit and says how long.
private struct TimerButton: View {
    @Binding var seconds: Int
    let side: CGFloat

    var body: some View {
        Button { seconds = seconds == 0 ? 3 : seconds == 3 ? 10 : 0 } label: {
            Group {
                if seconds == 0 { Image(systemName: "timer").font(.system(size: side * 0.42, weight: .semibold)).foregroundStyle(Ink.label) }
                else { Text(verbatim: "\(seconds)s").font(.system(size: side * 0.36, weight: .bold, design: .rounded)).foregroundStyle(Ink.cocoa) }
            }
            .frame(width: side, height: side)
            .background(seconds == 0 ? Ink.panel : Ink.caramel, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: seconds)
        .accessibilityLabel("Self-timer")
        .accessibilityValue(seconds == 0 ? "Off" : "\(seconds) seconds")
    }
}

private struct LastPhoto: View {
    let photo: CameraState.Photo?
    let side: CGFloat
    var open: () -> Void

    var body: some View {
        if let photo {
            Button(action: open) {
                Color.clear.overlay { Developing(id: photo.id) { photo.image.resizable().scaledToFill() } }
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: side * 0.34, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Last photo, on \(photo.film)")
        } else {
            RoundedRectangle(cornerRadius: side * 0.34, style: .continuous).strokeBorder(Ink.soft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        }
    }
}

/// The last photo, all of it.
struct PhotoPage: View {
    let photo: CameraState.Photo

    var body: some View {
        Developing(id: photo.id) { photo.image.resizable().scaledToFit() }
            .overlay(alignment: .bottomLeading) {
                if !photo.film.isEmpty {
                    Text(photo.film)
                        .font(.system(.footnote, design: .rounded, weight: .bold)).foregroundStyle(Ink.caramel)
                        .padding(EdgeInsets(top: 4, leading: 7, bottom: 5, trailing: 8))
                        .background(Ink.body, in: UnevenRoundedRectangle(topTrailingRadius: 10, style: .continuous))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Last photo, on \(photo.film)")
    }
}

/// A new photo comes up as on the phone: dark, without colour, then all there.
private struct Developing<Picture: View>: View {
    let id: String
    @ViewBuilder let picture: Picture
    @State private var progress = 1.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        picture
            .saturation(still ? 1 : progress)
            .brightness(still ? 0 : (progress - 1) * 0.8)
            .opacity(still ? progress : 1)
            .onChange(of: id) {
                progress = 0
                withAnimation(.timingCurve(0.22, 0.4, 0.3, 1, duration: still ? 0.3 : 2.6)) { progress = 1 }
            }
    }
}

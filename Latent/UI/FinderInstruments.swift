import SwiftUI

// What's drawn over the picture in the finder. Each reads its own value, so that a needle moving doesn't redraw the finder.

extension Theme {
    /// Smoked glass, for what's read over the picture in the finder but isn't pressed.
    static let smoked = body.opacity(0.74)
}

// MARK: - Film gate

/// Everything but the picture: the film around it.
struct GateShape: Shape {
    var frame: CGRect
    var animatableData: CGRect.AnimatableData { get { frame.animatableData } set { frame.animatableData = newValue } }
    func path(in rect: CGRect) -> Path {
        Path { p in
            // A little past the edges: a fractional width otherwise leaves the last pixels half covered, and the picture shines through.
            p.addRect(rect.insetBy(dx: -4, dy: -4))
            p.addRoundedRect(in: frame, cornerSize: CGSize(width: 2, height: 2))
        }
    }
}

struct GridShape: Shape {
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

/// What's printed along the edge of the film: its name, and the number of the photo about to be taken. It winds on with the film.
struct EdgePrint: View, Animatable {
    /// Which photo is in the gate; between two of them while the film winds on.
    var position: Double
    /// How many of those turns were for changing the film, not for a photo.
    let loads: Int
    var frame: CGRect
    let film: String
    var animatableData: AnimatablePair<Double, CGRect.AnimatableData> {
        get { .init(position, frame.animatableData) }
        set { position = newValue.first; frame.animatableData = newValue.second }
    }

    var body: some View {
        Canvas { ctx, size in
            let side = frame.minX, top = frame.minY
            guard side >= 13 || top >= 40 else { return }
            let along = side >= 13 ? size.height : size.width          // the length of film in sight: one photo
            func print(_ text: String, at place: Double, left: Bool) {
                let t = (place - position) * along
                guard abs(t) < along * 0.5 + 60 else { return }
                let mark = ctx.resolve(Text(text).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(Self.ink))
                var c = ctx
                if side >= 13 {
                    let in_ = min(side / 2, 14)
                    c.translateBy(x: left ? frame.minX - in_ : frame.maxX + in_, y: size.height / 2 + t)
                    c.rotate(by: .degrees(-90))
                } else {
                    guard left else { return }
                    c.translateBy(x: size.width / 2 + t, y: frame.minY - 13)
                }
                c.draw(mark, at: .zero)
            }
            let n = Int(position.rounded(.down))
            for i in (n - 1)...(n + 2) where i > 0 {
                let number = max(1, i - loads), i = Double(i)
                if side >= 13 {
                    print("▸ \(number)", at: i + 0.26, left: true)
                    print("▸ \(number)A", at: i - 0.26, left: true)
                    print(film, at: i, left: false)
                } else {
                    print("▸ \(number)", at: i - 0.38, left: true)      // clear of the meter
                    print(film, at: i - 0.14, left: true)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The dull gold of a print on black film.
    private static let ink = Color(red: 0.60, green: 0.52, blue: 0.42)
}

/// The shutter: a curtain falls past the picture.
struct Curtain: View {
    let tick: Int
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if still {
            Color.black.keyframeAnimator(initialValue: 0.0, trigger: tick) { v, dark in v.opacity(dark) } keyframes: { _ in
                MoveKeyframe(0.75)
                LinearKeyframe(0, duration: 0.16)
            }
        } else {
            Color.black.keyframeAnimator(initialValue: -1.0, trigger: tick) { v, y in v.offset(y: y * (height + 2)) } keyframes: { _ in
                MoveKeyframe(-1)
                LinearKeyframe(0, duration: 0.042)
                LinearKeyframe(0, duration: 0.025)
                LinearKeyframe(1, duration: 0.042)
                MoveKeyframe(-1)
            }
        }
    }
}

// MARK: - Focus

/// Four soft corners round what's in focus. Locked, they close into the icon's square.
struct FocusReticle: View {
    var locked = false
    var body: some View {
        ReticleShape(closed: locked ? 1 : 0)
            .stroke(Theme.caramel, style: StrokeStyle(lineWidth: locked ? 2 : 1.5, lineCap: .round, lineJoin: .round))
            .frame(width: 72, height: 72)
            .shadow(color: .black.opacity(0.55), radius: 1.5)
            .accessibilityHidden(true)
    }
}

struct ReticleShape: Shape {
    /// 0: four corners. 1: a whole box.
    var closed: CGFloat
    var animatableData: CGFloat { get { closed } set { closed = newValue } }
    func path(in r: CGRect) -> Path {
        let c = r.width * 0.24, open = c + 5, arm = open + (r.width / 2 - open) * closed
        return Path { p in
            for (x, y) in [(r.minX, r.minY), (r.maxX, r.minY), (r.maxX, r.maxY), (r.minX, r.maxY)] {
                let dx: CGFloat = x == r.minX ? 1 : -1, dy: CGFloat = y == r.minY ? 1 : -1
                p.move(to: CGPoint(x: x, y: y + dy * arm))
                p.addLine(to: CGPoint(x: x, y: y + dy * c))
                p.addQuadCurve(to: CGPoint(x: x + dx * c, y: y), control: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x + dx * arm, y: y))
            }
        }
    }
}

/// Focus and exposure in two places: a square to focus, a sun to meter.
struct SplitMarker: View {
    enum Kind { case focus, exposure }
    let kind: Kind
    var body: some View {
        ZStack {
            switch kind {
            case .focus:
                ReticleShape(closed: 0).stroke(Theme.caramel, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).frame(width: 60, height: 60)
                Text("Focus").offset(y: 43)
            case .exposure:
                Circle().stroke(Theme.caramel, lineWidth: 1.5).frame(width: 60, height: 60)
                Image(systemName: "sun.max.fill").font(.system(size: 16, weight: .semibold))
                Text("Light").offset(y: 43)
            }
        }
        .font(Theme.small).foregroundStyle(Theme.caramel)
        .shadow(color: .black.opacity(0.7), radius: 2)
        .frame(width: 92, height: 104)           // a comfortable target to drag
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel(kind == .focus ? "Focus point" : "Light meter point")
        .accessibilityHint("Drag to move")
    }
}

// MARK: - Level

/// The horizon. Its three pieces join into one caramel line when the camera is level.
struct LevelLine: View {
    @Environment(AppModel.self) private var model
    /// Nobody's looking, or something else is said in the middle.
    let quiet: Bool
    @State private var latch = LevelLatch()
    @State private var settled = false

    var body: some View {
        let tilt = Self.tilt(model)
        let level = latch.isLevel == true
        HStack(spacing: level ? 0 : 10) {
            piece(20)
            piece(level ? 74 : 64).rotationEffect(.degrees(level ? 0 : -tilt))
            piece(20)
        }
        .foregroundStyle(level ? Theme.caramel : .white.opacity(0.85))
        .shadow(color: .black.opacity(0.45), radius: 1.5)
        .opacity(quiet || abs(tilt) > 20 ? 0 : settled ? 0.4 : 1)
        .animation(Motion.press, value: level)
        .animation(.easeInOut(duration: 0.4), value: settled)
        .animation(Motion.fade, value: quiet)
        .onChange(of: tilt, initial: true) {
            if latch.update(tilt), !quiet { Feedback.click(.rest) }
        }
        .task(id: level) {
            // Level for a while: it has said so, and steps back.
            settled = false
            guard level else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { settled = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func piece(_ width: CGFloat) -> some View { Capsule().frame(width: width, height: 1.5) }

    private static func tilt(_ model: AppModel) -> Double {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "tilt") != nil { return UserDefaults.standard.double(forKey: "tilt") }
        #endif
        return model.level.tilt
    }
}

// MARK: - Light meter

/// The meter, reading the camera.
struct FinderMeter: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        MatchNeedle(meter: model.camera.meter, manual: model.prefs.shutter > 0, simulated: model.camera.isSimulated)
    }
}

/// A match-needle light meter, like an old SLR's: the shutter and ISO in use, and a needle for how far the exposure is from what the meter reads as
/// right. With a manual shutter the needle shows over or under exposure.
struct MatchNeedle: View {
    let meter: CameraController.Meter
    let manual: Bool
    let simulated: Bool

    var body: some View {
        let off = Self.offset(meter, simulated: simulated)
        let good = abs(off) < 0.5
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                Text(Self.shutter(meter.shutter))
                Text("ISO \(meter.iso.isFinite ? String(Int(meter.iso.rounded())) : "—")")
            }
            .font(Theme.small).monospacedDigit().foregroundStyle(Theme.label).lineLimit(1).fixedSize()
            ZStack {
                MeterScale().stroke(Theme.cream.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                // It swings, and trembles a little before it rests.
                MeterNeedle(stops: min(2.4, max(-2.4, off)))
                    .stroke(good ? Theme.cream : Self.warning, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .animation(Motion.isReduced ? nil : .spring(duration: 0.5, bounce: 0.42), value: off)
                HStack {
                    Text("−"); Spacer(); Text("+")
                }
                .font(Theme.mono(12, .bold)).foregroundStyle(Theme.label)
                .offset(y: 3)
            }
            .frame(width: 88, height: 20)
            .clipped()
        }
        .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 4)
        .background(Theme.smoked, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .deckType()
        .accessibilityElement()
        .accessibilityLabel("Light meter")
        .accessibilityValue(Self.spoken(meter, off: off, manual: manual))
    }

    private static let warning = Color(red: 1, green: 0.42, blue: 0.32)

    private static func offset(_ meter: CameraController.Meter, simulated: Bool) -> Double {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "needle") != nil { return UserDefaults.standard.double(forKey: "needle") }
        #endif
        return simulated || !meter.offset.isFinite ? 0 : Double(meter.offset)
    }

    private static func spoken(_ meter: CameraController.Meter, off: Double, manual: Bool) -> String {
        let light = abs(off) < 0.5 ? "" : off > 0 ? ", too bright" : ", too dark"
        return "\(shutter(meter.shutter)), ISO \(meter.iso.isFinite ? String(Int(meter.iso.rounded())) : "unknown")\(light)"
    }

    static func shutter(_ s: Double) -> String {
        // While the camera is paused (or just restarting) the exposure reads as not-a-number: show a dash, never
        // convert it (Int(.nan) crashes).
        guard s.isFinite, s > 0 else { return "—" }
        if s >= 0.95 { return String(format: "%.0f\"", s.rounded()) }
        return "1/\(Int((1 / max(s, 1e-4)).rounded()))"
    }
}

/// The dial of the meter: an arc of a circle whose middle is far below the window, a mark for each stop.
private enum MeterArc {
    static let radius: CGFloat = 78, perStop = Double.pi / 180 * 11
    static func point(_ stops: Double, _ r: CGFloat, in rect: CGRect) -> CGPoint {
        let a = stops * perStop
        return CGPoint(x: rect.midX + r * sin(a), y: rect.minY + 1 + radius - r * cos(a))
    }
}

private struct MeterScale: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            for i in -4...4 {
                let stops = Double(i) / 2
                p.move(to: MeterArc.point(stops, MeterArc.radius, in: rect))
                p.addLine(to: MeterArc.point(stops, MeterArc.radius - (i == 0 ? 7 : i % 2 == 0 ? 5 : 2.5), in: rect))
            }
        }
    }
}

private struct MeterNeedle: Shape {
    var stops: Double
    var animatableData: Double { get { stops } set { stops = newValue } }
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: MeterArc.point(stops, MeterArc.radius - 5, in: rect))
            p.addLine(to: MeterArc.point(stops, MeterArc.radius - 40, in: rect))
        }
    }
}

// MARK: - Waiting

/// The self-timer, large enough to read from where the group is standing.
struct CountdownView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    let frame: CGRect

    var body: some View {
        ZStack {
            if let n = model.countdown {
                Text("\(n)")
                    .font(.system(size: min(240, frame.width * 0.9 / (n > 9 ? 1.25 : 0.8)), weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.cream)
                    .shadow(color: .black.opacity(0.55), radius: 14)
                    .rotationEffect(model.orientation.angle)
                    .transition(still ? .opacity : .asymmetric(insertion: .scale(scale: 1.35).combined(with: .opacity),
                                                              removal: .scale(scale: 0.8).combined(with: .opacity)))
                    .id(n)
                    .onAppear { AccessibilityNotification.Announcement("\(n)").post() }
            }
        }
        .animation(.spring(duration: 0.24, bounce: 0), value: model.countdown)
        .position(x: frame.midX, y: frame.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A long exposure is running: keep still, for this long.
struct ExposingView: View {
    @Environment(AppModel.self) private var model
    let frame: CGRect

    var body: some View {
        ZStack {
            if let p = model.exposing {
                let left = max(0, Int((model.exposingSeconds * (1 - p)).rounded(.up)))
                let side = min(168, frame.width * 0.62)
                VStack(spacing: Space.l) {
                    ZStack {
                        Circle().stroke(Theme.cream.opacity(0.18), lineWidth: 6)
                        Circle().trim(from: 0, to: p).stroke(Theme.caramel, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.2), value: p)
                        Text("\(left)")
                            .font(.system(size: side * 0.46, weight: .bold, design: .rounded)).foregroundStyle(Theme.cream)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(Motion.snap, value: left)
                    }
                    .frame(width: side, height: side)
                    Text("Hold still").font(Theme.heading).foregroundStyle(Theme.cream)
                }
                .padding(Space.xl)
                .background(Theme.smoked, in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
                .rotationEffect(model.orientation.angle)
                .transition(.opacity)
                .accessibilityElement()
                .accessibilityLabel("Exposing. Hold still. \(left) seconds left")
            }
        }
        .animation(Motion.fade, value: model.exposing == nil)
        .deckType()
        .position(x: frame.midX, y: frame.midY)
        .allowsHitTesting(false)
    }
}

// MARK: - Panorama

/// Panorama help: the last shot's right edge, faint, at the left so that the next one can overlap it.
struct PanoGuide: View {
    @Environment(AppModel.self) private var model
    let frame: CGRect

    var body: some View {
        ZStack {
            if let ghost = model.pano?.ghost {
                // The right third of the last shot, laid over the left third of the view.
                Image(uiImage: ghost).resizable().scaledToFill()
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: -frame.width * 0.67)
                    .frame(width: frame.width * 0.33, height: frame.height, alignment: .leading)
                    .clipped()
                    .opacity(0.45)
                    .position(x: frame.minX + frame.width * 0.165, y: frame.midY)
                Rectangle().fill(Theme.caramel).frame(width: 2, height: frame.height)
                    .position(x: frame.minX + frame.width * 0.33, y: frame.midY)
            }
            if model.pano?.capturing == true {
                ProgressView().tint(Theme.cream).position(x: frame.midX, y: frame.midY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// What to do next.
    static func word(_ model: AppModel) -> String {
        let n = model.pano?.scenes.count ?? 0
        return n == 0 ? "First shot sets the light" : "\(n) of \(Panorama.maxFrames) · Turn right, line up"
    }
}

// MARK: - No picture

/// In place of the picture when there's no camera: the shutter closed, why, and what to do.
struct NoPicture: View {
    let title: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: Space.xl) { words(iris: 116); key }
            VStack(spacing: Space.l) { words(iris: 0); key }
            VStack(spacing: Space.m) { ScrollView { words(iris: 0) }; key }       // very large text: the button stays in sight
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Space.l).padding(.vertical, Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Theme.body, Color(red: 0.035, green: 0.032, blue: 0.030)], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private var key: some View {
        if let button { PrimaryButton(button, action: action).frame(maxWidth: 240) }
    }

    private func words(iris: CGFloat) -> some View {
        VStack(spacing: Space.m) {
            if iris > 0 {
                ClosedIris().frame(width: iris, height: iris).padding(.bottom, Space.m).accessibilityHidden(true)
            }
            Text(title).font(Theme.heading).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
            Text(text).font(Theme.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 310)
    }
}

/// A lens with its blades shut, in a cream ring.
private struct ClosedIris: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), R = min(size.width, size.height) / 2 - 3
            let blades = 7, hole = R * 0.10, dark = RGB(0.205, 0.193, 0.182)
            func at(_ angle: Double, _ r: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle)) }
            let lens = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
            var inside = ctx
            inside.clip(to: lens)
            var lines = Path()
            for i in 0..<blades {
                let a = Double(i) / Double(blades) * 2 * .pi - .pi / 2, step = 2 * .pi / Double(blades)
                // From one corner of the hole, along its side and out to the rim; the next blade starts there.
                func edge(_ a: Double) -> (from: CGPoint, to: CGPoint) {
                    let from = at(a, hole), next = at(a + step, hole)
                    let d = CGPoint(x: next.x - from.x, y: next.y - from.y), l = hypot(d.x, d.y)
                    return (from, CGPoint(x: from.x + d.x / l * R * 1.2, y: from.y + d.y / l * R * 1.2))
                }
                let one = edge(a), two = edge(a + step)
                var blade = Path()
                blade.move(to: one.from); blade.addLine(to: one.to)
                blade.addLine(to: at(a + step * 1.4, R * 1.6)); blade.addLine(to: two.to); blade.addLine(to: two.from)
                blade.closeSubpath()
                let lit = 0.62 + 0.62 * (1 + sin(a - 0.6)) / 2
                inside.fill(blade, with: .linearGradient(Gradient(colors: [Color(dark * (lit + 0.35)), Color(dark * lit)]), startPoint: two.from, endPoint: one.to))
                lines.move(to: one.from); lines.addLine(to: one.to)
            }
            inside.stroke(lines, with: .color(.black.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            ctx.stroke(lens, with: .style(Theme.paper), lineWidth: 4)
        }
    }
}

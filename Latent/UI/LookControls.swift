import SwiftUI

// The controls every look is set with: a slider, a selector and a switch. They line up under each other, name on the left.

/// A name, and a few switches beside it.
struct LookRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) { LookName(title: title); content }.padding(.vertical, Space.xs)
        } else {
            HStack(spacing: Space.s) { LookName(title: title); content }
        }
    }
}

/// The names take the same room (more when the text is larger), so that what's under each other lines up.
struct LookName: View {
    let title: String
    @ScaledMetric(relativeTo: .caption2) private var width = 70.0
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        Text(title).font(Theme.small).foregroundStyle(Theme.soft).lineLimit(1).fixedSize()
            .frame(minWidth: type.isAccessibilitySize ? nil : width, alignment: .leading)       // there it has a line of its own
            .accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// Dug out of the body: what a handle slides in, or a name is written in. Darker inside, with light caught on its lower lip.
struct LookWell: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var radius = Radius.m
    static let floor = Color(red: 0.030, green: 0.027, blue: 0.025)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Self.floor.shadow(.inner(color: .black.opacity(0.6), radius: 2, y: 1.5)))
            .overlay {
                if contrast == .increased { shape.strokeBorder(Theme.soft, lineWidth: 1) }
                else { shape.strokeBorder(LinearGradient(colors: [Theme.cream.opacity(0.03), Theme.cream.opacity(0.17)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
            }
    }
}

/// A moulded piece, lit from above: something to press. `raised` stands further out, `on` has the caramel edge of what's chosen.
struct LookPiece: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var radius = Radius.m
    var raised = false, on = false

    private static let low = LinearGradient(colors: [Color(red: 0.150, green: 0.138, blue: 0.129), Color(red: 0.114, green: 0.105, blue: 0.098)], startPoint: .top, endPoint: .bottom)
    private static let high = LinearGradient(colors: [Color(red: 0.228, green: 0.210, blue: 0.196), Color(red: 0.174, green: 0.160, blue: 0.150)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill((raised || on ? Self.high : Self.low).shadow(.inner(color: Theme.cream.opacity(0.20), radius: 0.5, y: 1)))
            .shadow(color: .black.opacity(raised ? 0.45 : 0.25), radius: raised ? 2.5 : 1.5, y: 1)
            .overlay { if on { Lamplight().clipShape(shape).transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.14)))) } }
            .overlay {
                if on { shape.strokeBorder(Theme.caramel, lineWidth: contrast == .increased ? 2.5 : 2) }
                else if contrast == .increased { shape.strokeBorder(raised ? Theme.label : Theme.soft, lineWidth: 1) }
            }
    }
}

/// What's lit when something is on. The light comes on in the middle, runs to the edges and is a little too bright for a moment, as a lamp is; off, it's just gone.
struct Lamplight: View {
    @State private var out = Motion.isReduced
    @State private var flare = 0.0
    var body: some View {
        GeometryReader { g in
            Ellipse().fill(Theme.caramel.opacity(0.16 + flare))
                .frame(width: g.size.width * 1.45, height: g.size.height * 1.45)
                .scaleEffect(x: out ? 1 : 0.8 * g.size.height / max(1, g.size.width), y: out ? 1 : 0.8)          // round, to begin with
                .blur(radius: out ? 0 : 7)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .onAppear {
            guard !out, live else { out = true; return }
            flare = 0.42
            withAnimation(.easeOut(duration: 0.20)) { out = true }
            withAnimation(.easeIn(duration: 0.30)) { flare = 0 }
        }
    }
    /// Switched on now, not when the page it's on was opened.
    @Environment(\.lampsAreLive) private var live
}

extension EnvironmentValues { @Entry var lampsAreLive = false }

// MARK: - Switch

/// Something that's on or off, or a short thing to press. On has an edge and a tick, so it reads without seeing the colour.
struct LookChip: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityDifferentiateWithoutColor) private var plain
    let title: String
    let on: Bool
    /// As wide as there's room for, to line up with the rows above.
    var wide = false
    var action: () -> Void
    @State private var live = false

    var body: some View {
        let name = title.hasSuffix(" ✓") ? String(title.dropLast(2)) : title
        Button {
            Feedback.selection(); action()
        } label: {
            Text(name)
                .font(Theme.button)
                .lineLimit(1).fixedSize()
                .foregroundStyle(on ? Theme.caramel : isEnabled ? Theme.label : Theme.dim)
                .padding(.horizontal, 18).frame(maxWidth: wide ? .infinity : nil, minHeight: 36)
                .background { LookPiece(on: on).environment(\.lampsAreLive, live) }
                .overlay(alignment: .bottom) {
                    // For who doesn't go by colour: a drop under the name, where it leaves the name in the middle.
                    if plain, on { Circle().fill(Theme.caramel).frame(width: 5, height: 5).padding(.bottom, 3) }
                }
                .animation(Motion.fade, value: on)
                .fingertip()
                .task { live = true }
        }
        .buttonStyle(.press(.key))
        .accessibilityLabel(LookLabels.spoken(name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Selector

/// One solid piece behind a row of equal places, at one of them. It's the same piece wherever it is, so it slides rather than fading from one to the other,
/// except with Reduce Motion.
struct Plate<Piece: View>: View {
    let at: Int?, of: Int
    @ViewBuilder let piece: Piece
    var body: some View {
        if let at {
            GeometryReader { g in
                let w = g.size.width / CGFloat(max(1, of))
                piece.frame(width: w, height: g.size.height).offset(x: w * CGFloat(at)).id(Motion.isReduced ? at : 0).transition(.opacity)
            }
        }
    }
}

/// One of a few: a moulded piece slides along its slot to the one that's chosen, and stops dead. The drop of caramel on it runs after it.
struct LookChoice<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, name: String)]
    let chosen: Value
    let choose: (Value) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.isEnabled) private var isEnabled
    private var place: Int? { options.firstIndex { $0.value == chosen } }

    var body: some View {
        Group {
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xs) {
                    LookName(title: title)
                    VStack(spacing: 0) { ForEach(options, id: \.value) { cell($0, stacked: true) } }.background { LookWell() }
                }
                .padding(.vertical, Space.xs)
            } else {
                HStack(spacing: Space.s) {
                    if !title.isEmpty { LookName(title: title) }
                    HStack(spacing: 0) { ForEach(options, id: \.value) { cell($0, stacked: false) } }
                        .background { LookWell().padding(.vertical, 4); Plate(at: place, of: options.count) { LookPiece(radius: Radius.m - 2, raised: true).padding(.horizontal, 2).padding(.vertical, 6) } }
                        .overlay { drop }
                }
            }
        }
        .animation(Motion.isReduced ? Motion.fade : Motion.quiet, value: chosen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title.capitalized)
    }

    /// Under the one that's on.
    @ViewBuilder private var drop: some View {
        if isEnabled, let i = place {
            GeometryReader { g in
                let middle = g.size.width / CGFloat(options.count) * (CGFloat(i) + 0.5)
                Syrup(left: middle - 7, right: middle + 7, fill: Theme.caramel).frame(height: 2.5).offset(y: g.size.height - 11.5)
                    .id(Motion.isReduced ? i : 0).transition(.opacity)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func cell(_ option: (value: Value, name: String), stacked: Bool) -> some View {
        let on = option.value == chosen
        return Button {
            guard !on else { return }
            Feedback.selection(); choose(option.value)
        } label: {
            HStack {
                Text(option.name).font(Theme.button).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(on && isEnabled ? Theme.caramel : on || isEnabled ? Theme.soft : Theme.dim)
                if stacked { Spacer(); if on { Image(systemName: "checkmark").font(Theme.button).foregroundStyle(Theme.caramel) } }
            }
            .padding(.horizontal, stacked ? Space.m : Space.xs)
            .frame(maxWidth: .infinity, minHeight: Space.target)
            .background {
                if on, stacked { LookPiece(radius: Radius.m - 2, raised: true).padding(2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(LookLabels.spoken(option.name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Slider

/// What a slider does while a finger moves along it: the cap goes with the finger, the value goes in steps, and past an end it gives a little.
struct SliderTravel {
    enum Feel { case none, step, normal, end }
    let range: ClosedRange<Double>, step: Double, normal: Double?
    /// How far the cap can go, in points.
    let width: CGFloat
    private(set) var value: Double
    private(set) var cap: CGFloat
    private let start: CGFloat
    private var clicked: Int

    init(value: Double, range: ClosedRange<Double>, step: Double, normal: Double?, width: CGFloat) {
        self.range = range; self.step = step; self.normal = normal; self.width = max(1, width); self.value = value
        start = CGFloat(Self.share(value, of: range)) * max(1, width)
        cap = start
        clicked = 0
        clicked = click(value)
    }

    static func share(_ value: Double, of range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(1, max(0, (value - range.lowerBound) / span)) : 0
    }

    /// The nearest value the slider can have. The normal one and the ends are always among them, exactly.
    static func snapped(_ value: Double, range: ClosedRange<Double>, step: Double, normal: Double?) -> Double {
        let span = range.upperBound - range.lowerBound
        var v = min(range.upperBound, max(range.lowerBound, value))
        // A slider without steps still catches on its normal value.
        let catches = step > 0 ? step * 0.5 : span * 0.015
        if let normal, abs(v - normal) <= catches { return normal }
        guard step > 0 else { return v }
        v = range.lowerBound + ((v - range.lowerBound) / step).rounded() * step
        return min(range.upperBound, (v * 1e6).rounded() / 1e6)
    }

    /// The finger is now `dx` points from where it took hold.
    mutating func move(by dx: CGFloat) -> Feel {
        let asked = start + dx, inside = min(width, max(0, asked))
        cap = inside + (asked == inside ? 0 : Motion.rubber(asked - inside, limit: 10))
        let old = value
        let along = range.lowerBound + Double(inside / width) * (range.upperBound - range.lowerBound)
        value = Self.snapped(along, range: range, step: step, normal: normal)
        guard value != old else { return .none }
        let click = click(value)
        defer { clicked = click }
        if value == range.lowerBound || value == range.upperBound { return .end }
        if let normal, value == normal || (old - normal) * (value - normal) < 0 { return .normal }
        return click == clicked ? .none : .step
    }

    /// Where the cap is seen: heavy, it hangs in every step and then goes on to the next. Not where the steps are too close to be told apart.
    func held(_ step: Double) -> CGFloat {
        guard step > 0, !Motion.isReduced, cap >= 0, cap <= width else { return cap }
        let apart = width * CGFloat(step / (range.upperBound - range.lowerBound))
        return apart < 9 ? cap : min(width, CGFloat(Notch.caught(Double(cap / apart))) * apart)
    }

    /// Which click of its travel a value is at: one a step, but never so close together that they'd blur.
    private func click(_ value: Double) -> Int {
        guard step > 0 else { return 0 }
        let apart = width * CGFloat(step / (range.upperBound - range.lowerBound))
        return Int(((value - range.lowerBound) / step).rounded()) / max(1, Int((5 / max(apart, 0.01)).rounded(.up)))
    }
}

/// A slider of the camera's own: name, a cream piece in its slot, and what it's set to. Drag from anywhere on the row; tap either side of the cap for one step;
/// tap twice for its normal value, marked on the track.
struct LookSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: (Double) -> String
    let neutral: Double?
    let name: String
    let onRelease: () -> Void

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.isEnabled) private var isEnabled
    @State private var hand = SliderHand()
    @ScaledMetric(relativeTo: .caption) private var valueWidth = 58.0

    /// `neutral`: its normal value (nil: zero, on a slider that goes both ways, else none). `name`: for VoiceOver, when the title is empty or short for something.
    init(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double = 0.05, neutral: Double? = nil, name: String? = nil,
         label: @escaping (Double) -> String, onRelease: @escaping () -> Void = {}) {
        self.title = title; _value = value; self.range = range; self.step = step; self.label = label; self.onRelease = onRelease
        self.neutral = neutral ?? (range.lowerBound < 0 && range.upperBound > 0 ? 0 : nil)
        self.name = name ?? (title.isEmpty ? "Amount" : title.capitalized)
    }

    var body: some View {
        let track = SliderTrack(hand: hand, value: value, range: range, step: step, neutral: neutral, text: label(value))
        Group {
            if type.isAccessibilitySize || title.count > 12 {
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline) { LookName(title: title); Spacer(minLength: Space.s); valueText }
                    track.frame(height: 34)
                }
                .padding(.vertical, Space.xs)
            } else {
                HStack(spacing: Space.s) {
                    if !title.isEmpty { LookName(title: title) }
                    track
                    valueText.frame(minWidth: valueWidth, alignment: .trailing)
                }
                .frame(height: Space.target)
            }
        }
        .frame(minHeight: Space.target)
        .coordinateSpace(.named(SliderTrack.row))
        .overlay { SliderTouch(touched: touched, moved: moved, ended: ended, tapped: tapped) }
        .opacity(isEnabled ? 1 : 0.5)
        .onDisappear { if hand.travel != nil { ended() } }
        #if DEBUG
        // "-sliderHeld Flare": as if a finger were on it, for pictures.
        .task {
            guard UserDefaults.standard.string(forKey: "sliderHeld") == title else { return }
            try? await Task.sleep(for: .seconds(1)); touched(true); moved(0); moved(-31)
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(label(value).lowercased())
        .accessibilityAdjustableAction { direction in
            // Steps too small to matter one at a time go together: twenty swipes at most from end to end.
            let by = max(step, (range.upperBound - range.lowerBound) / 20)
            let next = SliderTravel.snapped(value + (direction == .increment ? by : -by), range: range, step: step, normal: neutral)
            if next != value { value = next; onRelease() }
        }
        .accessibilityActions {
            if let neutral, neutral != value { Button("Back to normal") { value = neutral; onRelease() } }
        }
    }

    private var valueText: some View {
        Text(label(value)).font(Theme.value).foregroundStyle(value == neutral ? Theme.soft : Theme.caramel).lineLimit(1).fixedSize()
            .contentTransition(.identity)
    }

    // MARK: The finger

    private func touched(_ down: Bool) { withAnimation(Motion.press) { hand.held = down } }

    private func moved(_ dx: CGFloat) {
        if hand.travel == nil {
            settle()                                      // a tap just before: its release is this drag's
            hand.travel = SliderTravel(value: value, range: range, step: step, normal: neutral, width: hand.width)
        }
        let feel = hand.travel?.move(by: dx)
        switch feel {
        case .step?: Feedback.click(.third)
        case .normal?: Feedback.click(.rest)
        case .end?: Feedback.stop()
        default: break
        }
        if let now = hand.travel?.value, now != value { value = now }
    }

    private func ended() {
        withAnimation(Motion.quiet) { hand.travel = nil; hand.held = false }
        settle()
        onRelease()
    }

    private func tapped(_ x: CGFloat, _ count: Int) {
        if count == 2 {
            guard let neutral else { return }
            settle()
            Feedback.click(.rest)
            value = neutral; onRelease()
            return
        }
        // One step towards the finger. Not on the cap itself, nor on the name or the number.
        let cap = hand.track.minX + SliderTrack.cap / 2 + hand.width * SliderTravel.share(value, of: range)
        guard hand.track.insetBy(dx: -Space.s, dy: 0).contains(CGPoint(x: x, y: hand.track.midY)), abs(x - cap) > SliderTrack.cap else { return }
        let by = step > 0 ? step : (range.upperBound - range.lowerBound) / 50
        let next = SliderTravel.snapped(value + (x > cap ? by : -by), range: range, step: step, normal: nil)
        guard next != value else { Feedback.stop(); return }
        if next == range.lowerBound || next == range.upperBound { Feedback.stop() } else { Feedback.click(next == neutral ? .rest : .third) }
        value = next
        // Waits to see whether a second tap follows: two taps are one change.
        hand.release?.cancel()
        hand.release = Task { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { hand.release = nil; onRelease() } }
    }

    private func settle() { hand.release?.cancel(); hand.release = nil }
}

/// What only the track needs to know, so that a drag redraws the track and nothing else.
@MainActor @Observable
private final class SliderHand {
    var held = false
    var travel: SliderTravel?
    @ObservationIgnored var track = CGRect.zero
    @ObservationIgnored var release: Task<Void, Never>?
    var width: CGFloat { max(1, track.width - SliderTrack.cap) }
}

private struct SliderTrack: View {
    /// `cap`: how much of the track the cap's travel leaves out. The piece itself is drawn a little wider.
    static let row = "slider row", cap: CGFloat = 14, slot: CGFloat = 6
    @Environment(\.colorSchemeContrast) private var contrast
    let hand: SliderHand
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let neutral: Double?
    let text: String

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - Self.cap), mid = geo.size.height / 2
            let at = hand.travel?.held(step) ?? width * SliderTravel.share(value, of: range)
            let zero = width * (range.lowerBound < 0 && range.upperBound > 0 ? SliderTravel.share(0, of: range) : 0)
            let lit = (from: max(0, min(at, zero)), to: min(width, max(at, zero)))
            let marks = SliderMarks(count: marks(width), neutral: neutral.map { SliderTravel.share($0, of: range) }, near: at, swell: hand.held && !Motion.isReduced ? 1 : 0)
            ZStack(alignment: .topLeading) {
                LookWell(radius: Self.slot / 2).frame(height: Self.slot).offset(y: mid - Self.slot / 2)
                marks.fill(contrast == .increased ? Theme.soft : Theme.dim).opacity(0.8).padding(.horizontal, Self.cap / 2)
                ZStack(alignment: .topLeading) {
                    // The caramel in the slot, up to the cap.
                    Capsule().frame(height: Self.slot - 2).padding(.horizontal, 1).offset(y: mid - Self.slot / 2 + 1)
                    marks.padding(.horizontal, Self.cap / 2)
                }
                .foregroundStyle(Theme.caramel)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: max(0, lit.to - lit.from + (lit.from == 0 ? Self.cap / 2 : 0)))
                        .offset(x: lit.from == 0 ? 0 : lit.from + Self.cap / 2)
                }
                if let neutral {
                    // A dot under the normal value: lit while it's there, or past it.
                    let x = width * SliderTravel.share(neutral, of: range)
                    Circle().fill(lit.from - 1 <= x && x <= lit.to + 1 ? Theme.caramel : Theme.soft).frame(width: 4, height: 4).position(x: x + Self.cap / 2, y: mid + 16)
                }
                SliderCap(held: hand.held).position(x: at + Self.cap / 2, y: mid)
                if hand.travel != nil {
                    // Above the cap, clear of the thumb.
                    Text(text).font(Theme.value).foregroundStyle(Theme.cocoa).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.paper, in: Capsule())
                        .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
                        .position(x: at + Self.cap / 2, y: mid - 40)
                        .transition(.scale(scale: 0.6, anchor: UnitPoint(x: (at + Self.cap / 2) / geo.size.width, y: 0.4)).combined(with: .opacity))
                }
            }
            .animation(hand.travel == nil ? Motion.quiet : nil, value: value)
        }
        .animation(Motion.press, value: hand.travel != nil)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.row)) } action: { hand.track = $0 }
    }

    /// A mark for every step, or for every few where they'd run together.
    private func marks(_ width: CGFloat) -> Int {
        guard step > 0 else { return 10 }
        var n = Int(((range.upperBound - range.lowerBound) / step).rounded())
        for k in [2, 5, 10, 20] where width / CGFloat(max(n, 1)) < 9 && n % k == 0 { n /= k }
        return width / CGFloat(max(n, 1)) < 6 ? 10 : n
    }
}

/// The marks under the slot, longer at the ends and at the normal value. While the slider is held, those round the cap (`near`) come out to meet it.
private struct SliderMarks: Shape {
    let count: Int, neutral: Double?
    let near: CGFloat
    var swell: CGFloat
    var animatableData: CGFloat { get { swell } set { swell = newValue } }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = r.midY + 7
        func mark(_ share: Double, _ length: CGFloat, _ w: CGFloat) { p.addRect(CGRect(x: r.minX + r.width * share - w / 2, y: top, width: w, height: length)) }
        for i in 0...max(1, count) {
            let share = Double(i) / Double(max(1, count))
            if let neutral, abs(share - neutral) < 0.001 { continue }
            let length: CGFloat = i == 0 || i == count ? 5 : 3
            let close = max(0, 1 - abs(r.width * share - near) / 34)
            mark(share, length + (7 - length) * swell * close * close * (3 - 2 * close), 1)
        }
        if let neutral {
            mark(neutral, 5, 1.5)
        }
        return p
    }
}

/// A block with some weight: held, it's lifted straight out of its slot; let go of, it's put back down.
private struct SliderCap: View {
    let held: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Theme.paper.shadow(.inner(color: .white.opacity(0.9), radius: 0.5, y: 1)).shadow(.inner(color: Theme.cocoa.opacity(0.3), radius: 1.5, y: -1.5)))
            // Where exactly it stands, pressed into it.
            .overlay(Capsule().fill(Theme.cocoa.opacity(0.6)).frame(width: 2, height: 10))
            .frame(width: 18, height: 26)
            .shadow(color: .black.opacity(held ? 0.55 : 0.45), radius: held ? 7 : 2.5, y: held ? 5 : 1.5)
            .scaleEffect(held && !Motion.isReduced ? 1.14 : 1)
            .offset(y: held && !Motion.isReduced ? -2 : 0)
            .animation(held ? .easeOut(duration: 0.10) : .easeIn(duration: 0.09), value: held)
    }
}

/// Something that turns or slides in steps is held in each of them.
enum Notch {
    /// Where it's seen when it's at `p`, in steps: slow round a whole one, quick between two.
    static func caught(_ p: Double) -> Double { p - 0.75 * sin(2 * .pi * p) / (2 * .pi) }
}

/// The finger on the row. Sideways it's the slider's; up or down it's left to whatever scrolls or closes.
private struct SliderTouch: UIViewRepresentable {
    let touched: (Bool) -> Void, moved: (CGFloat) -> Void, ended: () -> Void, tapped: (CGFloat, Int) -> Void

    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.addGestureRecognizer(context.coordinator); return v
    }
    func updateUIView(_ v: UIView, context: Context) {
        context.coordinator.act = self
        v.isUserInteractionEnabled = context.environment.isEnabled
    }
    func makeCoordinator() -> SidewaysDrag { SidewaysDrag() }
}

private final class SidewaysDrag: UIGestureRecognizer {
    var act: SliderTouch?
    private var finger: UITouch?
    private var from = CGPoint.zero, held: CGFloat = 0, dragging = false
    private var lift: DispatchWorkItem?

    init() { super.init(target: nil, action: nil) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard finger == nil, let touch = touches.first else { touches.forEach { ignore($0, for: event) }; return }
        finger = touch; from = touch.location(in: nil)
        // The cap lifts at once, but not under a finger that's only passing by to scroll.
        let up = DispatchWorkItem { [weak self] in self?.act?.touched(true) }
        lift = up
        if insideScroll { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: up) } else { up.perform() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let p = finger.location(in: nil), dx = p.x - from.x, dy = p.y - from.y
        if state == .possible {
            if abs(dy) > 8, abs(dy) > abs(dx) { state = .failed; return }
            guard abs(dx) > 3, abs(dx) > abs(dy) else { return }
            state = .began
            held = dx; dragging = true      // it moves from here: no jump
            lift?.cancel(); act?.touched(true)
        } else { state = .changed }
        act?.moved(dx - held)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        if state == .possible {
            let x = finger.location(in: view).x, count = finger.tapCount
            state = .failed
            act?.tapped(x, count)
        } else { letGo(); state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        if state == .possible { state = .failed } else { letGo(); state = .cancelled }
    }

    private func letGo() { if dragging { dragging = false; act?.ended() } }

    override func reset() {
        super.reset()
        lift?.cancel(); lift = nil
        letGo()
        if finger != nil { act?.touched(false) }
        finger = nil
    }

    private var insideScroll: Bool {
        var v = view?.superview
        while let here = v { if let s = here as? UIScrollView { return s.contentSize.height > s.bounds.height + 1 }; v = here.superview }
        return false
    }
}

// MARK: - Words

enum LookLabels {
    static func grain(_ v: Double) -> String {
        switch v {
        case 0: "Off"
        case ..<0.75: "Fine"
        case ..<1.25: "Light"
        case ..<1.75: "Normal"
        default: "Heavy"
        }
    }

    static func flare(_ v: Double) -> String {
        switch v {
        case ..<0.05: "Off"
        case ..<0.45: "Faint"
        case ..<0.75: "Soft"
        case ..<1.15: "Strong"
        default: "Heavy"
        }
    }

    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    /// A label as VoiceOver should read it: "White Border", "48 megapixels", "35 mm".
    static func spoken(_ words: String) -> String {
        if words.hasSuffix(" s"), let n = Int(words.dropLast(2)) { return "\(n) seconds" }
        return words.split(separator: " ").map { word in
            if let n = Int(word.dropLast(2)) {
                if word.uppercased().hasSuffix("MP") { return "\(n) megapixels" }
                if word.uppercased().hasSuffix("MM") { return "\(n) mm" }
            }
            return word.capitalized
        }.joined(separator: " ")
    }
}

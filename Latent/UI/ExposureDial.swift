import SwiftUI

// MARK: - Exposure dial

/// A milled wheel, seen edge-on through a slot in the camera's body. It turns with the finger, coasts, and comes to rest in a third of a stop. A
/// tap on either side turns it by one; two in the middle run it back to 0.
struct ExposureDial: View {
    @Environment(AppModel.self) private var model
    @Binding var value: Double
    /// In whole stops.
    var range: ClosedRange<Int> = -2...2
    var name = "Exposure"
    var unit = "EV"
    /// A finger is on it, or has left it.
    var touched: (Bool) -> Void = { _ in }

    @State private var wheel = DialWheel()
    @GestureState private var held = false
    /// Where the wheel was when the finger came down. nil: no finger.
    @State private var grabbed: Double?
    @State private var turned = false

    /// How far the finger goes for a third of a stop.
    private static let pitch: CGFloat = 20
    /// The middle of the wheel: two taps here run it back, and one either side of here turns it by one.
    private static let middle: CGFloat = 40

    var body: some View {
        HStack(spacing: Space.s) {
            Text(unit).font(Theme.small).foregroundStyle(Theme.dim)
                .frame(width: 52, alignment: .leading)
            WheelFace(wheel: wheel, held: held, pitch: Self.pitch)
                .frame(maxWidth: 300)
                .frame(maxWidth: .infinity)
            Text(Self.label(value))
                .font(Theme.value)
                .foregroundStyle(value == 0 ? Theme.soft : Theme.caramel)
                .fixedSize()
                .upright(model.orientation.angle)
                .frame(width: 52, alignment: .trailing)
        }
        .deckType()
        .padding(.horizontal, Space.edge)
        .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle()).gesture(turn(mid: geo.size.width / 2)) } }
        .onChange(of: value, initial: true) { old, new in
            connect()
            if old == new { wheel.set(new * 3) } else if new != wheel.sent { wheel.run(to: new * 3, quietly: true) }
        }
        .onChange(of: held) { touched(held) }
        .onChange(of: held) { if !held, grabbed != nil { grabbed = nil; wheel.release(speed: 0) } }     // taken away in the middle of a turn
        .onDisappear { wheel.stop() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Self.spoken(value))
        .accessibilityAdjustableAction { wheel.step($0 == .increment ? 1 : -1) }
        .accessibilityAction(named: "Back to 0") { wheel.run(to: 0) }
    }

    private func connect() {
        wheel.ends = range.lowerBound * 3...range.upperBound * 3
        wheel.arrived = { value = $0 }
    }

    private func turn(mid: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($held) { _, held, _ in held = true }
            .onChanged { g in
                if grabbed == nil { connect(); turned = false; grabbed = wheel.grab() }
                if !turned, abs(g.translation.width) > 4 { turned = true }
                if turned, let grabbed { wheel.turn(to: grabbed - g.translation.width / Self.pitch) }
            }
            .onEnded { g in
                grabbed = nil
                if turned { wheel.release(speed: -g.velocity.width / Self.pitch); return }
                let side = g.startLocation.x - mid
                wheel.tap(abs(side) < Self.middle ? 0 : side > 0 ? 1 : -1)
            }
    }

    static func label(_ v: Double) -> String { abs(v) < 0.05 ? "0.0" : String(format: "%+.1f", v).replacingOccurrences(of: "-", with: "\u{2212}") }

    /// "plus 1 and a third stops"
    static func spoken(_ v: Double) -> String {
        guard abs(v) >= 0.05 else { return "0" }
        let sign = v > 0 ? "plus" : "minus", thirds = Int((abs(v) * 3).rounded())
        guard abs(abs(v) * 3 - Double(thirds)) < 0.02 else { return "\(sign) \(String(format: "%.1f", abs(v))) stops" }
        let part = ["", "a third", "two thirds"][thirds % 3]
        return switch thirds {
        case 1, 2: "\(sign) \(thirds == 1 ? "one third" : part) of a stop"
        case 3: "\(sign) 1 stop"
        default: "\(sign) \(thirds / 3)\(part.isEmpty ? "" : " and \(part)") stops"
        }
    }
}

// MARK: - Level

/// The same wheel, for making a photo level: fifths of a degree, and it runs a long way.
struct TiltDial: View {
    @Binding var value: Double
    @State private var wheel = DialWheel()
    @GestureState private var held = false
    @State private var grabbed: Double?
    @State private var turned = false

    static let per = 5
    private static let pitch: CGFloat = 4, middle: CGFloat = 40

    var body: some View {
        WheelFace(wheel: wheel, held: held, pitch: Self.pitch, mark: Self.per, number: Self.per * 5, ridge: 5 / 3) { "\(abs($0) / Self.per)°" }
            .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle()).gesture(turn(mid: geo.size.width / 2)) } }
            .onChange(of: value, initial: true) { old, new in
                connect()
                if old == new { wheel.set(new * Double(Self.per)) } else if new != wheel.sent { wheel.run(to: new * Double(Self.per), quietly: true) }
            }
            .onChange(of: held) { if !held, grabbed != nil { grabbed = nil; wheel.release(speed: 0) } }
            .onDisappear { wheel.stop() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Straighten")
            .accessibilityValue(Self.spoken(value))
            .accessibilityAdjustableAction { wheel.step($0 == .increment ? Self.per : -Self.per) }
            .accessibilityAction(named: "Back to 0") { wheel.run(to: 0) }
    }

    private func connect() {
        let end = Int(FreeCrop.steepest) * Self.per
        wheel.per = Self.per; wheel.give = 8; wheel.ends = -end...end
        wheel.arrived = { value = $0 }
    }

    private func turn(mid: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($held) { _, held, _ in held = true }
            .onChanged { g in
                if grabbed == nil { connect(); turned = false; grabbed = wheel.grab() }
                if !turned, abs(g.translation.width) > 4 { turned = true }
                if turned, let grabbed { wheel.turn(to: grabbed - g.translation.width / Self.pitch) }
            }
            .onEnded { g in
                grabbed = nil
                if turned { wheel.release(speed: -g.velocity.width / Self.pitch); return }
                let side = g.startLocation.x - mid
                wheel.tap(abs(side) < Self.middle ? 0 : side > 0 ? 1 : -1)
            }
    }

    /// "2.4°"
    static func label(_ v: Double) -> String { String(format: "%.1f°", abs(v)) }
    static func spoken(_ v: Double) -> String { abs(v) < 0.05 ? "Not tilted" : "\(String(format: "%.1f", abs(v))) degrees \(v > 0 ? "clockwise" : "anticlockwise")" }
}

// MARK: - On the camera

/// The exposure, beside "Compare films". Pressed, the dial takes the films' place; set to anything but 0, it says so for as long as it is.
struct ExposureKey: View {
    @Environment(AppModel.self) private var model
    @Environment(Finder.self) private var finder
    @Binding var out: Bool

    var body: some View {
        let set = model.exposure != 0
        Button {
            // Moved in the middle of a panorama, the frames wouldn't match.
            if let busy = model.busyWord { finder.refuse(busy); return }
            Feedback.selection()
            withAnimation(Motion.isReduced ? Motion.fade : Motion.heavy) { out.toggle() }
        } label: {
            HStack(spacing: Space.xs) {
                if out { Text("Done").frame(minWidth: Space.target, alignment: .trailing) } else {
                    Image(systemName: "plusminus")
                    Text(set ? ExposureDial.label(model.exposure) : "Exposure")
                }
            }
            .font(Theme.button).foregroundStyle(set || out ? Theme.caramel : Theme.soft).fixedSize()
            .opacity(model.captureBusy ? 0.45 : 1)
            .fingertip()
        }
        .buttonStyle(.press)
        .padding(.vertical, -6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(out ? "Done" : "Exposure")
        .accessibilityValue(out ? "" : ExposureDial.spoken(model.exposure))
        .accessibilityHint(out ? "Puts the dial away" : "Brings out the dial, for a brighter or darker photo")
    }
}

/// The dial on the camera's body, where the films were. Left alone for a few seconds, it gives them their place back.
struct CameraDial: View {
    @Environment(AppModel.self) private var model
    @Binding var out: Bool
    @State private var held = false

    var body: some View {
        @Bindable var model = model
        ExposureDial(value: $model.exposure) { held = $0 }
            .frame(height: 58)
            .task(id: Use(value: model.exposure, held: held)) {
                guard !held, !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { away() }
            }
            .onChange(of: model.captureBusy) { if model.captureBusy { away() } }
    }

    private struct Use: Equatable { let value: Double, held: Bool }
    private func away() { withAnimation(Motion.isReduced ? Motion.fade : Motion.heavy) { out = false } }
}

// MARK: - What it looks like

private struct WheelFace: View {
    let wheel: DialWheel
    let held: Bool
    let pitch: CGFloat
    /// In detents: from mark to mark, from number to number, and from ridge to ridge.
    var mark = 1, number = 3, ridge = 1.0 / 3
    var text: (Int) -> String = { $0 == 0 ? "0" : $0 > 0 ? "+\($0 / 3)" : "\u{2212}\(-$0 / 3)" }
    @Environment(\.colorSchemeContrast) private var contrast
    private static let corner: CGFloat = 13, base = RGB(0.236, 0.221, 0.209), shade = Color(red: 0.030, green: 0.028, blue: 0.026)

    var body: some View {
        let position = wheel.seen, ends = wheel.ends
        Canvas { ctx, size in
            let slot = CGRect(x: 0, y: 8, width: size.width, height: size.height - 8)
            let mid = slot.midX, radius = slot.width / 2 - 1

            // The index, on the body: a soft little arrowhead.
            var index = Path()
            index.move(to: CGPoint(x: mid - 3.5, y: 1.2)); index.addLine(to: CGPoint(x: mid + 3.5, y: 1.2)); index.addLine(to: CGPoint(x: mid, y: 5))
            index.closeSubpath()
            ctx.fill(index, with: .color(Theme.caramel))
            ctx.stroke(index, with: .color(Theme.caramel), style: StrokeStyle(lineWidth: 2, lineJoin: .round))

            ctx.clip(to: Path(roundedRect: slot, cornerRadius: Self.corner, style: .continuous))
            // Light falls on the middle of the wheel and leaves the sides.
            let lit = Self.base * (held ? 1.16 : 1), half = Color(lit * 0.62), dark = Color(Self.base * 0.16)
            ctx.fill(Path(slot), with: .linearGradient(Gradient(stops: [.init(color: dark, location: 0), .init(color: half, location: 0.22), .init(color: Color(lit), location: 0.5),
                                                                        .init(color: half, location: 0.78), .init(color: dark, location: 1)]),
                                                       startPoint: CGPoint(x: slot.minX, y: 0), endPoint: CGPoint(x: slot.maxX, y: 0)))

            /// Where something on the wheel is seen, and how squarely it faces us (1 in the middle, 0 at the sides).
            func seen(_ detent: Double) -> (x: CGFloat, facing: CGFloat)? {
                let angle = CGFloat(detent - position) * pitch / radius
                guard abs(angle) < 1.5 else { return nil }
                return (mid + radius * sin(angle), cos(angle))
            }

            // The ridges go all the way round: soft bars with the light on their left shoulder.
            ctx.fill(Path(CGRect(x: slot.minX, y: slot.maxY - 11, width: slot.width, height: 11)), with: .color(Self.shade.opacity(0.85)))
            let round = Double(1.5 * radius / pitch)
            let first = Int(((position - round) / ridge).rounded(.up)), last = Int(((position + round) / ridge).rounded(.down))
            for i in first...max(first, last) {
                guard let (x, facing) = seen(Double(i) * ridge) else { continue }
                let ridge = CGRect(x: x - 2.4 * facing, y: slot.maxY - 13, width: 4.8 * facing, height: 20)
                ctx.fill(Path(roundedRect: ridge, cornerRadius: 2.4 * facing), with: .color(Color(lit * Double(0.25 + 1.15 * facing))))
                let shine = CGRect(x: ridge.minX + 0.7 * facing, y: ridge.minY + 1.5, width: 1.2 * facing, height: 20)
                ctx.fill(Path(roundedRect: shine, cornerRadius: 0.6 * facing), with: .color(Theme.cream.opacity(0.26 * facing)))
            }
            // The scale, printed above them.
            for i in stride(from: ends.lowerBound, through: ends.upperBound, by: mark) {
                guard let (x, facing) = seen(Double(i)) else { continue }
                let whole = i % number == 0
                let ink = abs(Double(i) - position) < Double(mark) / 2 ? Theme.caramel : Theme.cream       // the one it's set to
                if whole {
                    let text = Text(text(i)).font(Theme.mono(11, .bold)).foregroundStyle(ink.opacity(min(1, facing * 1.25)))
                    var side = ctx
                    side.translateBy(x: x, y: slot.minY + 11); side.scaleBy(x: facing, y: 1)
                    side.draw(text, at: .zero)
                } else {
                    let mark = CGRect(x: x - 0.75 * facing, y: slot.minY + 8, width: 1.5 * facing, height: 6)
                    ctx.fill(Path(mark), with: .color(ink.opacity((ink == Theme.caramel ? 1 : 0.6) * facing)))
                }
            }
            // The slot's own edge throws a shadow on it.
            ctx.fill(Path(slot), with: .linearGradient(Gradient(colors: [Self.shade.opacity(0.8), Self.shade.opacity(0)]), startPoint: CGPoint(x: 0, y: slot.minY), endPoint: CGPoint(x: 0, y: slot.minY + 6)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .strokeBorder(LinearGradient(colors: contrast == .increased ? [Theme.soft] : [Self.shade, Theme.cream.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .padding(.top, 8)
        }
    }
}

// MARK: - How it turns

/// Where the wheel is and where it's going, in detents (thirds of a stop) from 0.
@MainActor @Observable
final class DialWheel {
    private(set) var position = 0.0
    /// The detent it's in, which is what the camera is set to.
    @ObservationIgnored private(set) var detent = 0
    @ObservationIgnored var ends = -6...6
    /// How many detents make one of what it counts: thirds of a stop, or fifths of a degree.
    @ObservationIgnored var per = 3
    /// How far it can be pulled past its ends.
    @ObservationIgnored var give = 1.6
    /// Hears the value, in stops, when it clicks into another detent.
    @ObservationIgnored var arrived: (Double) -> Void = { _ in }
    /// The last value it said, to tell its own from one set by someone else.
    @ObservationIgnored private(set) var sent: Double?

    /// A turn that's under way by itself.
    private struct Run { let from: Double, to: Double, speed: Double, spring: Spring, quiet: Bool, start = CACurrentMediaTime() }
    @ObservationIgnored private var run: Run?
    /// The detent it was last sent to, so that quick taps add up.
    @ObservationIgnored private var goal: Int?
    @ObservationIgnored private var coasting = false
    /// The finger that's on it stopped it as it coasted.
    @ObservationIgnored private var caught = false
    @ObservationIgnored private var lastTap = -1.0
    @ObservationIgnored private var link: CADisplayLink?

    var isTurning: Bool { run != nil }
    /// Where it's drawn: held in every detent, quick from one to the next.
    var seen: Double { Motion.isReduced ? position : Notch.caught(position) }

    /// Stops it under the finger. Returns where it is.
    func grab() -> Double {
        caught = coasting && isTurning
        if caught { goal = nil }
        stop()
        return position
    }

    func stop() { run = nil; link?.invalidate(); link = nil }

    /// Puts it somewhere without turning it there.
    func set(_ p: Double) { stop(); goal = nil; position = p; detent = Int(p.rounded()) }

    /// Under the finger. Past the ends it gives, less and less.
    func turn(to p: Double) {
        goal = nil
        let within = p.clamped(Double(ends.lowerBound), Double(ends.upperBound))
        position = within + Double(Motion.rubber(CGFloat(p - within), limit: CGFloat(give)))
        click()
    }

    /// Let go of, at so many detents a second: it lands in the one nearest to where it would have coasted to.
    func release(speed: Double) {
        let thrown = abs(speed) > 2 && !Motion.isReduced
        let to = thrown ? Self.landing(from: position, speed: speed, ends: ends) : goal ?? detent
        start(to: Double(to), speed: thrown ? speed : 0, quiet: false)
        coasting = thrown
    }

    /// Tapped on one side of the middle (-1, 1) or in it (0). In the middle once, it shows that it turns; twice, it runs back.
    func tap(_ side: Int, at time: Double = CACurrentMediaTime()) {
        if caught { release(speed: 0); return }
        if side != 0 { step(side) } else if lastTap >= 0, time - lastTap < 0.35 { run(to: 0) } else { nudge() }
        lastTap = side == 0 ? time : -1
    }

    static func landing(from p: Double, speed: Double, ends: ClosedRange<Int>) -> Int {
        Int((p + Double(Motion.coast(CGFloat(speed)))).rounded().clamped(Double(ends.lowerBound), Double(ends.upperBound)))
    }

    /// One detent on from where it is, or is going.
    func step(_ by: Int) {
        let now = goal ?? detent, to = (now + by).clamped(ends.lowerBound, ends.upperBound)
        if to == now { Feedback.stop(); start(to: Double(to), speed: Double(by) * 12, quiet: false) } else { run(to: Double(to)) }
    }

    /// Shows that it's something that turns.
    private func nudge() { start(to: Double(goal ?? detent), speed: 16, quiet: false) }

    func run(to: Double, quietly: Bool = false) { start(to: to, speed: 0, quiet: quietly) }

    private func start(to: Double, speed: Double, quiet: Bool) {
        stop()
        coasting = false
        goal = Int(to.rounded())
        if quiet { sent = nil }
        if Motion.isReduced { position = to; click(quiet: quiet); return }
        // The further it goes, the longer it takes, up to a point. It's heavy: it never swings back.
        let far = min(abs(to - position), 9)
        run = Run(from: position, to: to, speed: speed, spring: Spring(duration: 0.22 + 0.03 * far, bounce: 0), quiet: quiet)
        let link = CADisplayLink(target: Ticker { [weak self] in self?.tick($0) }, selector: #selector(Ticker.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func tick(_ link: CADisplayLink) {
        guard let run else { link.invalidate(); return }
        let t = max(0, link.targetTimestamp - run.start)
        position = run.spring.value(fromValue: run.from, toValue: run.to, initialVelocity: run.speed, time: t)
        if t > 1.2 || (abs(position - run.to) < 0.004 && abs(run.spring.velocity(fromValue: run.from, toValue: run.to, initialVelocity: run.speed, time: t)) < 0.05) {
            position = run.to
            stop()
        }
        click(quiet: run.quiet)
    }

    /// Into the next detent once it's clearly past the middle between two, so that a resting finger doesn't chatter.
    private func click(quiet: Bool = false) {
        guard abs(position - Double(detent)) > 0.6 || (run == nil && link == nil && position == position.rounded()) else { return }
        let new = Int(position.rounded()).clamped(ends.lowerBound, ends.upperBound)
        guard new != detent else { return }
        let old = detent
        detent = new
        guard !quiet else { return }
        // Too many of them to feel each one, on a finer wheel: only what they add up to.
        let feel = Self.feel(from: old, to: new, ends: ends, per: per)
        if per == 3 || feel != .click(.third) { feel.play() }
        let stops = Double(new) / Double(per)
        sent = stops
        arrived(stops)
    }

    enum Feel: Equatable {
        case click(Feedback.Click), stop
        @MainActor func play() { switch self { case .click(let kind): Feedback.click(kind); case .stop: Feedback.stop() } }
    }

    /// What's felt on the way from one detent to another: the heaviest thing passed.
    static func feel(from: Int, to: Int, ends: ClosedRange<Int>, per: Int = 3) -> Feel {
        if to == ends.lowerBound || to == ends.upperBound { return .stop }
        let passed = to > from ? from + 1...to : to...from - 1
        if passed.contains(0) { return .click(.rest) }
        return .click(passed.contains { $0 % per == 0 } ? .whole : .third)
    }

    private final class Ticker: NSObject {
        let each: @MainActor (CADisplayLink) -> Void
        init(_ each: @escaping @MainActor (CADisplayLink) -> Void) { self.each = each }
        @objc @MainActor func tick(_ link: CADisplayLink) { each(link) }
    }
}

import SwiftUI

// MARK: - Control deck (roll · shutter · lenses)

struct ControlDeck: View {
    @Environment(AppModel.self) private var model
    /// Something else has the camera's attention: a new photo comes up in its slot and no larger.
    var quiet = false
    var openRoll: () -> Void

    var body: some View {
        let panoShots = model.prefs.panoMode ? model.pano?.scenes.count ?? 0 : 0
        // The shutter sits on top, always dead centre, whatever the sides hold.
        ZStack {
            HStack(spacing: 0) {
                Group {
                    if panoShots > 0 {
                        PanoButton(title: "Cancel") { model.cancelPanorama() }
                    } else {
                        RollThumb(quiet: quiet, open: openRoll)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: ShutterButton.size + 2 * Space.m, height: 1)
                Group {
                    if panoShots > 0 {
                        PanoButton(title: "Done", ready: panoShots >= 2 && model.pano?.capturing != true) {
                            if panoShots >= 2 { model.finishPanorama() } else { model.show("Take at least one more, overlapping the last") }
                        }
                    } else {
                        LensPicker()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            DeckShutter()
        }
        .frame(height: 84)
        .deckType()
        #if DEBUG
        .overlay(alignment: .bottom) { if UserDefaults.standard.bool(forKey: "deckStates") { DeckStates().offset(y: -150) } }
        .task { await DeckStates.run(model) }
        #endif
    }
}

private struct PanoButton: View {
    let title: String
    /// The thing to press next. nil: it's just there.
    var ready: Bool?
    let action: () -> Void

    var body: some View {
        Button {
            if ready == false { Feedback.refused() }
            action()
        } label: {
            Text(title).font(Theme.button).foregroundStyle(ready == true ? Theme.cocoa : ready == false ? Theme.dim : Theme.label)
                .padding(.horizontal, Space.l).frame(minWidth: 84, minHeight: Space.target)
                .contentShape(Capsule())
        }
        .buttonStyle(ToffeeStyle(fill: ready == true ? Theme.caramel : Theme.panel))
    }
}

// MARK: - Shutter

/// The shutter as the camera has it now. On its own, so that a clock running round it redraws nothing else.
private struct DeckShutter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ready = model.camera.isReady, waking = !ready && (model.camera.status == .idle || model.camera.status == .running)
        ShutterButton(enabled: (ready || waking) && model.pano?.capturing != true, stop: model.exposing != nil || model.countdown != nil,
                      asleep: waking, clock: clock, refused: model.refusals, fired: model.shutterTick) { model.capture() }
            .accessibilityLabel(model.exposing != nil ? "Stop exposure" : model.countdown != nil ? "Cancel self-timer" : "Take photo")
            .accessibilityValue(model.countdown.map { "\($0) seconds left" } ?? (model.timerSeconds > 0 ? "Self-timer, \(model.timerSeconds) seconds" : ""))
    }

    private var clock: ShutterButton.Clock {
        if let p = model.exposing { return .filling(p) }
        if let left = model.countdown { return .running(left: left, of: model.countdownTotal) }
        return model.timerSeconds > 0 ? .set(model.timerSeconds) : .none
    }
}

/// A round piece of the icon's caramel, its lens in the middle, in a ring of its cream wrapper. It sinks under the finger and takes the photo when it's let go of; slide off it to change your mind.
struct ShutterButton: View {
    /// What the ring shows.
    enum Clock: Equatable {
        case none
        /// A self-timer is set: the ring is cut into its seconds.
        case set(Int)
        case running(left: Int, of: Int)
        /// A long exposure, 0…1.
        case filling(Double)
    }

    var enabled: Bool
    /// Something is running: the button stops it.
    var stop = false
    /// Not awake yet, but a press counts.
    var asleep = false
    var clock = Clock.none
    /// Counts presses that couldn't do anything: at each, it shakes its head.
    var refused = 0
    /// Counts photos taken: one that no finger took (a volume button, the self-timer, the watch) makes it dip by itself.
    var fired = 0
    var action: () -> Void

    static let size: CGFloat = 80
    @GestureState private var pressed = false
    @State private var dipped = false
    @State private var lastPress = Date.distantPast
    @State private var ownRefusals = 0

    var body: some View {
        ZStack {
            ShutterWell()
            ShutterRing(clock: clock)
            Pressing(pressed: pressed || dipped) { LitCap(lit: enabled && !asleep, stop: stop, pressed: $0) }
                .modifier(Shake(times: CGFloat(refused + ownRefusals)))
                .animation(Motion.isReduced ? nil : .linear(duration: 0.36), value: refused + ownRefusals)
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle().inset(by: -4))
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressed) { g, pressed, _ in pressed = Self.holds(g.location) }
                .onEnded { if Self.holds($0.location) { lastPress = Date(); press() } }
        )
        .onChange(of: fired) {
            guard Date().timeIntervalSince(lastPress) > 0.3 else { return }
            dipped = true
            Task { try? await Task.sleep(for: .milliseconds(90)); dipped = false }
        }
        .accessibilityElement()
        .accessibilityLabel(stop ? "Stop" : "Take photo")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press() }
    }

    private func press() {
        if enabled { action() } else { ownRefusals += 1; Feedback.refused() }
    }

    /// A finger can wander a little before it counts as having changed its mind.
    static func holds(_ p: CGPoint) -> Bool { hypot(p.x - size / 2, p.y - size / 2) < size / 2 + 26 }
}

/// What the caramel sits in: a round hollow in the camera's body.
struct ShutterWell: View {
    var body: some View {
        Circle().fill(LinearGradient(colors: [Color(red: 0.024, green: 0.022, blue: 0.021), Color(red: 0.086, green: 0.080, blue: 0.075)], startPoint: .top, endPoint: .bottom)
            .shadow(.inner(color: .black.opacity(0.55), radius: 5, y: 4)))
    }
}

/// Reads how the phone leans by itself, so that nothing else is made again when it does.
private struct LitCap: View {
    @Environment(AppModel.self) private var model: AppModel?
    let lit: Bool, stop: Bool, pressed: Bool
    var body: some View { ShutterCap(lit: lit, stop: stop, pressed: pressed, lean: model?.level.lean ?? .zero) }
}

struct ShutterCap: View {
    let lit: Bool
    let stop: Bool
    let pressed: Bool
    /// How the phone leans: the light stays where it is, so it moves on the caramel.
    var lean = CGPoint.zero
    /// Not lit for a while: say so with more than the light.
    @State private var out = false

    static let side: CGFloat = 64, lens: CGFloat = 23
    /// How much smaller it's seen, further down.
    static let down: CGFloat = 0.90
    /// How much wider it gets under a finger that stays.
    static let spread: CGFloat = 1.07
    /// Below the ring it's in the shade: a little more at the top, but not so much that it looks lower than it is.
    private static let sunk = LinearGradient(colors: [Color(red: 0.42, green: 0.17, blue: 0.03).opacity(0.54), Color(red: 0.42, green: 0.17, blue: 0.03).opacity(0.34)], startPoint: .top, endPoint: .bottom)
    /// Light from above, on something soft.
    private var sheen: RadialGradient {
        RadialGradient(colors: [Color(red: 1, green: 0.92, blue: 0.68).opacity(0.42 + 0.28 * min(1, hypot(lean.x, lean.y))), Color(red: 1, green: 0.92, blue: 0.68).opacity(0)],
                       center: UnitPoint(x: 0.4 - 0.55 * lean.x, y: 0.42 * abs(lean.y)), startRadius: 0, endRadius: 46)
    }
    private static let rim = LinearGradient(colors: [Color(red: 1, green: 0.93, blue: 0.74).opacity(0.95), Color(red: 1, green: 0.80, blue: 0.46).opacity(0.35), Color(red: 1, green: 0.72, blue: 0.36).opacity(0.55)],
                                            startPoint: .top, endPoint: .bottom)
    private static let unlit = LinearGradient(colors: [Theme.raised, Theme.panel], startPoint: .top, endPoint: .bottom)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stop ? 8 : Self.side / 2)
        ZStack {
            if lit {
                shape.fill(Theme.candy.shadow(.inner(color: Theme.cocoa.opacity(0.42), radius: 4, y: -3)))
                shape.fill(sheen).opacity(stop ? 0.4 : 1)
                shape.fill(Self.sunk).opacity(pressed ? 1 : 0)
                shape.strokeBorder(Self.rim, lineWidth: 1).opacity(pressed ? 0.35 : 1)
            } else {
                // The same piece with no light on it, or in it.
                shape.fill(Self.unlit.shadow(.inner(color: .black.opacity(0.35), radius: 3, y: -2)))
                shape.strokeBorder(Theme.dim, lineWidth: 1.5)
            }
            // The lens opens under the finger, and is gone while the button means stop.
            CandyLens(side: Self.lens, open: !lit ? 0 : pressed ? 1.35 : 1)
                .shadow(color: Theme.cocoa.opacity(lit ? 0.35 : 0), radius: 2.5, y: 1.5)
                .opacity(stop || (!lit && out) ? 0 : 1).scaleEffect(stop ? 0.4 : 1)
            if !lit {
                Image(systemName: "camera.fill").font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.soft)
                    .overlay {
                        Capsule().fill(Theme.panel).frame(width: 33, height: 6).rotationEffect(.degrees(45))
                        Capsule().fill(Theme.soft).frame(width: 31, height: 2).rotationEffect(.degrees(45))
                    }
                    .opacity(out ? 1 : 0)
            }
        }
        .frame(width: stop ? 28 : Self.side, height: stop ? 28 : Self.side)
        .compositingGroup()
        // Held against the stop, the caramel gives a little and spreads. A quick press hardly shows it: that one is all machine.
        .scaleEffect(pressed && !Motion.isReduced ? Self.spread : 1)
        .animation(pressed ? .easeOut(duration: 0.35).delay(0.045) : .easeOut(duration: 0.2), value: pressed)
        .shadow(color: .black.opacity(pressed ? 0 : 0.65), radius: pressed ? 0 : 2.5, y: pressed ? 0 : 2.5)
        .shadow(color: Theme.caramel.opacity(lit && !pressed ? 0.28 : 0), radius: 5, y: 3)
        // Part of a machine: straight in, away from the eye, faster and faster, to a hard stop; and out again to where it was, no further. Always round its
        // own middle: moved down as well, it sat crooked in its ring.
        .scaleEffect(pressed && !Motion.isReduced ? Self.down : 1)
        .animation(pressed ? .easeIn(duration: 0.045) : .easeOut(duration: 0.12), value: pressed)
        .animation(.easeInOut(duration: 0.14), value: stop)
        .animation(Motion.fade, value: lit)
        .task(id: lit) {
            out = false
            guard !lit else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { withAnimation(Motion.fade) { out = true } }
        }
    }
}

/// The ring round the shutter is also its clock.
private struct ShutterRing: View {
    let clock: ShutterButton.Clock
    /// How far a self-timer has run down, 0…1. It goes evenly: the countdown only says when a second has passed.
    @State private var gone = 0.0
    @Environment(\.colorSchemeContrast) private var contrast

    private static let width: CGFloat = 4
    private static let line = StrokeStyle(lineWidth: width, lineCap: .round)

    private var cuts: Int { switch clock { case .set(let n), .running(_, let n): n; default: 1 } }
    private var running: Bool { switch clock { case .running, .filling: true; default: false } }

    var body: some View {
        let ring = CutRing(count: cuts, cut: cuts > 1 ? 0.23 : 0)          // the round ends take some of it back
        ZStack {
            ring.stroke(running ? AnyShapeStyle(Theme.raised) : contrast == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.paper), style: Self.line)
                .shadow(color: .black.opacity(running ? 0 : 0.4), radius: 1.5, y: 1)
            switch clock {
            case .running: ring.trim(from: gone + 0.002, to: 1).stroke(Theme.caramel, style: Self.line)
            case .filling(let p):
                ring.trim(from: 0, to: p).stroke(Theme.caramel, style: Self.line).animation(.linear(duration: 0.25), value: p)
            default: EmptyView()
            }
        }
        .padding(Self.width / 2)
        .animation(Motion.quiet, value: cuts)
        .onChange(of: clock, initial: true) { _, now in
            if case .running(let left, let of) = now, of > 0 {
                withAnimation(.linear(duration: 1)) { gone = Double(of - left + 1) / Double(of) }
            } else { gone = 0 }
        }
    }
}

/// A ring from the top clockwise, cut into equal pieces.
private struct CutRing: Shape {
    var count: Int
    /// The gap between two pieces, in radians.
    var cut: Double
    var animatableData: Double { get { cut } set { cut = newValue } }

    func path(in rect: CGRect) -> Path {
        Path { p in
            let piece = 2 * Double.pi / Double(max(count, 1)), r = min(rect.width, rect.height) / 2
            for i in 0..<max(count, 1) {
                let from = -Double.pi / 2 + Double(i) * piece + cut / 2, to = from + piece - cut
                p.move(to: CGPoint(x: rect.midX + r * cos(from), y: rect.midY + r * sin(from)))
                p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: r, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
            }
        }
    }
}

// MARK: - Lenses

struct LensPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let camera = model.camera
        if camera.lenses.count > 1 {
            LensBar(lenses: camera.lenses, selected: camera.selectedLens, turn: model.orientation.angle, busy: model.captureBusy) { camera.select(lens: $0) }
        }
    }
}

/// The lenses, with a round piece of caramel that slides to the one in use, like a lens on a rail. Tap one, or slide along them.
private struct LensBar: View {
    @Environment(AppModel.self) private var model
    let lenses: [LensOption]
    let selected: Int
    let turn: Angle
    let busy: Bool
    let choose: (LensOption) -> Void

    /// The one under the finger. The camera changes when it's let go of.
    @GestureState private var under: Int?
    @Environment(\.colorSchemeContrast) private var contrast
    private static let inset: CGFloat = 4
    /// Dug out of the body.
    private static let slot = Color(red: 0.033, green: 0.031, blue: 0.029)

    var body: some View {
        let on = lenses.firstIndex { $0.id == selected } ?? 0
        HStack(spacing: 0) {
            ForEach(Array(lenses.enumerated()), id: \.element.id) { i, lens in
                name(lens.label, i == (under ?? on), busy ? Theme.dim : Theme.label)
                    .accessibilityElement()
                    .accessibilityLabel("\(lens.label.hasPrefix(".") ? "0" : "")\(lens.label)× lens")
                    .accessibilityAddTraits(i == on ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { pick(i) }
            }
        }
        .overlay {
            marker(on, (busy ? AnyShapeStyle(Theme.raised) : AnyShapeStyle(Theme.candy)).shadow(.inner(color: .white.opacity(busy ? 0 : 0.45), radius: 0.5, y: 1)))
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1.5)
                .accessibilityHidden(true)
        }
        // What's written on the caramel is only seen where the caramel is: a letter turns dark as it's covered.
        .overlay {
            HStack(spacing: 0) { ForEach(Array(lenses.enumerated()), id: \.element.id) { i, lens in name(lens.label, i == (under ?? on), busy ? Theme.dim : Theme.cocoa) } }
                .mask { marker(on, Color.black) }
                .accessibilityHidden(true)
        }
        .padding(Self.inset)
        .background(Self.slot.shadow(.inner(color: .black.opacity(0.4), radius: 2, y: 1)), in: Capsule())
        .overlay { if contrast == .increased { Capsule().strokeBorder(Theme.soft, lineWidth: 1) } }
        .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle().inset(by: -Space.xs)).gesture(slide(geo.size.width)) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lens")
    }

    /// The same in either ink, to the point, or a letter would jump as the caramel passes over it.
    private func name(_ text: String, _ chosen: Bool, _ ink: Color) -> some View {
        HStack(spacing: 0) {
            Text(text).fixedSize()
            Text("×").fixedSize().frame(width: chosen ? nil : 0, alignment: .leading).opacity(chosen ? 1 : 0)
        }
        .font(Theme.value).foregroundStyle(ink).scaleEffect(chosen ? 1.1 : 0.96)
        // It gives way at once, and comes up as the marker arrives: passing over the others, only one number is ever large.
        .animation(chosen ? .easeOut(duration: 0.16).delay(Motion.isReduced ? 0 : 0.08) : .easeOut(duration: 0.08), value: chosen)
        .upright(turn)
            .frame(minWidth: 24, maxWidth: Space.target, minHeight: 36, maxHeight: 36)
    }

    private func marker(_ on: Int, _ fill: some ShapeStyle) -> some View {
        GeometryReader { geo in
            let cell = geo.size.width / CGFloat(lenses.count)
            let middle = cell * (CGFloat(under ?? on) + 0.5), half = geo.size.height / 2           // round, as a lens is
            Syrup(left: middle - half, right: middle + half, fill: fill, thick: true)
        }
    }

    private func slide(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($under) { g, under, _ in
                guard !busy else { return }
                let i = index(g.location.x, width)
                if let old = under, old != i { Feedback.selection() }
                under = i
            }
            .onEnded { pick(index($0.location.x, width)) }
    }

    private func index(_ x: CGFloat, _ width: CGFloat) -> Int {
        Int((x - Self.inset) / max(1, width - 2 * Self.inset) * CGFloat(lenses.count)).clamped(0, lenses.count - 1)
    }

    private func pick(_ i: Int) {
        guard !busy else {
            Feedback.refused()
            model.show(model.pano != nil ? "The lens stays the same for the whole panorama" : "Not while a photo is being taken")
            return
        }
        guard lenses.indices.contains(i), lenses[i].id != selected else { return }
        Feedback.selection()
        choose(lenses[i])
    }
}

// MARK: - The newest photo

/// The newest photo on the roll. The frame that was just exposed drops into it and the safelight goes on; the picture then comes up right there.
struct RollThumb: View {
    @Environment(AppModel.self) private var model
    var quiet = false
    var open: () -> Void = {}
    @State private var shown: Print?
    /// The new photo while it's larger than its slot, so that it isn't missed.
    @State private var fresh: UIImage?
    @State private var isLarge = false
    /// Developed, but there's no picture of it to be had: don't wait for one.
    @State private var unseen: String?
    /// How many frames it has been wound on by: see `Winding`.
    @State private var wound = 0.0

    fileprivate struct Print: Equatable {
        let item: RollItem
        let image: UIImage
        let fresh: Bool
    }

    static let side: CGFloat = 60

    var body: some View {
        let newest = model.roll.items.first
        // One that's still being exposed isn't developing yet.
        let toCome = max(0, model.stillToCome - (model.exposing == nil ? 0 : 1))
        // The light stays on until its picture is here, or the one before it would be seen again for a moment.
        let nearly = newest != nil && newest?.id == model.lastDeveloped?.id && newest?.id != shown?.item.id && newest?.id != unseen && shown != nil
        let coming = max(toCome, nearly ? 1 : 0)
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        Button {
            guard model.exposing == nil else {
                Feedback.refused()
                model.show("Keep still: the photo is still being taken")
                return
            }
            open()
        } label: {
            ZStack {
                Theme.panel
                if let shown {
                    ThumbPrint(print: shown)
                        .id(shown.item.id)
                        .transition(shown.fresh && !Motion.isReduced ? .identity : .opacity)
                } else if newest == nil {
                    Image(systemName: "film").font(.system(size: 20)).foregroundStyle(Theme.dim)
                }
                if coming > 0 { DevelopingGlow(count: coming).transition(.opacity).zIndex(1) }        // over the picture that's coming up, till it's gone
            }
            .frame(width: Self.side, height: Self.side)
            .modifier(Winding(frames: wound, height: Self.side) { DevelopingGlow(count: 1) })
            .frame(width: Self.side, height: Self.side)
            .clipShape(shape)
            .contentShape([.interaction, .accessibility], shape)            // not the part of the photo that's cut off
            .overlay(shape.strokeBorder(Theme.cream.opacity(0.22), lineWidth: 1))
            .upright(model.orientation.angle)
            .shadow(color: Theme.safelight.opacity(coming > 0 ? 0.55 : 0), radius: 14)
            // It lights up when the exposed frame drops in.
            .animation(coming > 0 && !Motion.isReduced ? Motion.fade.delay(ShotFlight.lasts * 0.62) : .easeOut(duration: 0.6), value: coming > 0)
            .modifier(Weighed(times: model.stage.caught))
        }
        .buttonStyle(.press(.print))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [stage = model.stage] in stage.thumb = $0 }
        .accessibilityLabel("Roll")
        .accessibilityValue(coming > 0 ? (coming == 1 ? "A photo is developing" : "\(coming) photos are developing") : newest.map(Self.describe) ?? "No photos yet")
        .accessibilityHint("Opens your photos")
        .overlay(alignment: .bottomLeading) {
            if let fresh {
                FreshPrint(image: fresh, turn: model.orientation.angle, isLarge: isLarge)
                    .onTapGesture { openFresh(fresh) }
                    .accessibilityHidden(true)
            }
        }
        // The next photo goes first, and whatever else is being done.
        .onChange(of: model.exposed) { settle() }
        .onChange(of: model.countdown != nil) { settle() }
        .onChange(of: quiet) { settle() }
        .task(id: newest) {
            settle()
            guard let newest else { withAnimation(Motion.fade) { shown = nil }; return }
            guard let image = await model.roll.thumbnail(for: newest, maxPixel: 200) else { if !Task.isCancelled { unseen = newest.id }; return }
            guard !Task.isCancelled else { return }
            // An edited photo stays where it is; only a new one is wound on.
            let fresh = newest.id == model.lastDeveloped?.id && newest.id != shown?.item.id
            withAnimation(fresh ? .easeOut(duration: 0.6) : Motion.fade) { shown = Print(item: newest, image: image, fresh: fresh) }
            if fresh, !Motion.isReduced { withAnimation(.linear(duration: WindOn.end)) { wound += 1 } }
            if fresh, model.stillToCome == 0 { AccessibilityNotification.Announcement("Developed. \(Self.describe(newest))").post() }
            if fresh { await swell(newest) }
        }
    }

    // MARK: larger than its slot, for a moment

    /// Only the last of several, and only while the camera is being looked at. `Full-screen reveal` shows it larger still.
    private var maySwell: Bool {
        !quiet && model.stillToCome == 0 && model.exposing == nil && model.countdown == nil && model.pano == nil && model.reveal == nil && !model.viewfinderCovered && model.isActive
    }

    private func swell(_ item: RollItem) async {
        async let picture = model.roll.thumbnail(for: item, maxPixel: 700)
        if !Motion.isReduced { try? await Task.sleep(for: .seconds(WindOn.end + 0.02)) }          // in its slot first
        guard let image = await picture, !Task.isCancelled, maySwell else { return }
        fresh = image
        try? await Task.sleep(for: .milliseconds(20))
        guard !Task.isCancelled, fresh != nil else { return }
        withAnimation(Motion.isReduced ? Motion.fade : Motion.swell) { isLarge = true }
        try? await Task.sleep(for: .seconds(FreshSize.stays))
        if !Task.isCancelled { settle(slowly: true) }
    }

    /// Back into its slot, which shows the same photo.
    private func settle(slowly: Bool = false) {
        guard fresh != nil else { return }
        withAnimation(Motion.isReduced ? Motion.fade : slowly ? Motion.glide : Motion.quiet) { isLarge = false } completion: { if !isLarge { fresh = nil } }
    }

    /// Pressed while it's large, it opens from there.
    private func openFresh(_ image: UIImage) {
        guard model.exposing == nil else { return }
        let stage = model.stage, slot = stage.thumb, wide = abs(abs(model.orientation.angle.degrees) - 90) < 1
        let size = isLarge ? FreshSize.fit(wide ? CGSize(width: image.size.height, height: image.size.width) : image.size) : slot.size
        stage.thumb = CGRect(x: slot.minX, y: slot.maxY - size.height, width: size.width, height: size.height)
        open()
        Task {
            // Once it's lifted there's none left behind; with less motion it fades with the camera.
            if !Motion.isReduced { try? await Task.sleep(for: .milliseconds(50)); fresh = nil; isLarge = false }
            try? await Task.sleep(for: .milliseconds(350))
            stage.thumb = slot; fresh = nil; isLarge = false
        }
    }

    private static func describe(_ item: RollItem) -> String {
        "Photo\(item.stock.map { " on \($0.displayName)" } ?? ""), \(item.date.formatted(.dateTime.day().month(.wide))), \(item.date.formatted(date: .omitted, time: .shortened))"
    }
}

private struct ThumbPrint: View {
    let print: RollThumb.Print
    @State private var progress: Double

    init(print: RollThumb.Print) {
        self.print = print
        _progress = State(initialValue: print.fresh ? 0 : 1)
    }

    var body: some View {
        Image(uiImage: print.image).resizable().scaledToFill()
            .frame(width: RollThumb.side, height: RollThumb.side)
            .develop(progress)
            .clipped()
            .onAppear { if progress < 1 { withAnimation(Motion.develop) { progress = 1 } } }
    }
}

/// The darkroom's lamp, breathing slowly over the newest photo, with how many are still to come up.
private struct DevelopingGlow: View {
    let count: Int
    @State private var bright = false

    var body: some View {
        ZStack {
            Theme.body.opacity(0.80)
            RadialGradient(colors: [Theme.safelight, Theme.safelight.opacity(0.42), Theme.safelight.opacity(0.10)], center: .init(x: 0.5, y: 0), startRadius: 4, endRadius: 62)
                .opacity(bright ? 1 : 0.5)
            // The lamp itself, just out of sight.
            RadialGradient(colors: [Color(red: 1, green: 0.55, blue: 0.28).opacity(0.85), .clear], center: .init(x: 0.5, y: -0.08), startRadius: 0, endRadius: 24)
                .opacity(bright ? 1 : 0.35)
            if count > 1 {
                Text("\(count)").font(Theme.title).foregroundStyle(Theme.cream).contentTransition(.numericText(countsDown: true))
                    .animation(Motion.quiet, value: count)
            }
        }
        .onAppear { if !Motion.isReduced { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { bright = true } } else { bright = true } }
    }
}

#if DEBUG
/// To look at what's hard to catch: "-deckStates YES" lays out the shutter in every state; "-ev 1", "-timer 10", "-long 8", "-fire 5" do as they say.
private struct DeckStates: View {
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 4), spacing: Space.l) {
            ShutterButton(enabled: true) {}
            ShutterButton(enabled: true, clock: .set(3)) {}
            ShutterButton(enabled: true, clock: .set(10)) {}
            ShutterButton(enabled: true, stop: true, clock: .running(left: 2, of: 3)) {}
            ShutterButton(enabled: true, stop: true, clock: .running(left: 7, of: 10)) {}
            ShutterButton(enabled: true, stop: true, clock: .filling(0.35)) {}
            ShutterButton(enabled: true, asleep: true) {}
            ShutterButton(enabled: false) {}
            ShutterCap(lit: true, stop: false, pressed: true).frame(width: 80, height: 80).background(ShutterRing(clock: .none)).background(ShutterWell())
            LensBar(lenses: [(".5", 1), ("1", 2), ("2", 4)].enumerated().map { LensOption(id: $0.offset, label: $0.element.0, zoomFactor: $0.element.1) },
                    selected: 1, turn: .zero, busy: false) { _ in }.fixedSize()
            PanoButton(title: "Done", ready: true) {}
            DevelopingGlow(count: 1).frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: Radius.m))
            DevelopingGlow(count: 12).frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: Radius.m))
        }
        .padding(.vertical, Space.xl).frame(width: 430).background(Theme.body)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                Toast(text: "On something light", button: "Undo").frame(width: 430, height: 64).background(.white)
                Toast(text: "On something dark", button: "Undo").frame(width: 430, height: 64).background(Color(white: 0.08))
            }
            .offset(y: -128)
        }
    }

    static func run(_ model: AppModel) async {
        let d = UserDefaults.standard
        try? await Task.sleep(for: .seconds(1))
        if d.object(forKey: "ev") != nil { model.exposure = (d.double(forKey: "ev") * 3).rounded() / 3 }
        if d.object(forKey: "timer") != nil { model.timerSeconds = d.integer(forKey: "timer") }
        if d.object(forKey: "long") != nil { model.prefs.shutter = d.double(forKey: "long") }
        for _ in 0..<d.integer(forKey: "fire") { model.capture(); try? await Task.sleep(for: .milliseconds(120)) }
    }
}
#endif

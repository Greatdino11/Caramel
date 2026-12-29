import SwiftUI

/// The live view with the film around it, grid, level, meter and focus. Never shows the film's look.
struct Viewfinder: View {
    @Environment(AppModel.self) private var model
    @Environment(Finder.self) private var finder
    @Environment(\.colorSchemeContrast) private var contrast
    /// Something lies over part of it: the level keeps quiet.
    var quiet = false
    var openLook: () -> Void = {}

    /// A finger down in the picture: where it would focus.
    @State private var touch: CGPoint?
    /// Where focus was put, and whether that's still being shown.
    @State private var spot: CGPoint?
    @State private var spotShown = false
    @State private var fading: Task<Void, Never>?
    /// Split focus and exposure (two-finger tap): where each marker sits in the viewfinder; nil = combined.
    @State private var split: (focus: CGPoint, exposure: CGPoint)?
    @State private var points = PreviewPoints()
    /// Focus or exposure was put somewhere by hand (tap, lock or split): offer the way back to automatic.
    @State private var pointSet = false
    /// The camera has a picture, and it has come up from black.
    @State private var lit = false
    /// The last picture before something covered it is still on the glass: it's shown, in the shade, until the camera has a new one.
    @State private var holds = false
    /// The camera should have a picture by now and hasn't.
    @State private var paused = false
    @State private var pinch: (start: Int, atEnd: Bool)?
    /// The picture gives a little with a pinch, before it steps to the next lens.
    @State private var swell: CGFloat = 1


    static let corner: CGFloat = 20
    /// The window, width to height. 3:2 and 4:3 photos fill it; other shapes have black film round them.
    static func window(_ shape: AspectRatio) -> CGFloat { shape.longOverShort < 1.4 ? 3.0 / 4 : 2.0 / 3 }

    var body: some View {
        let prefs = model.prefs
        Color.clear
            .aspectRatio(Self.window(aspect), contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let window = CGRect(origin: .zero, size: geo.size)
                    let frame = Self.frameRect(in: geo.size, aspect: aspect)
                    let room = Self.room(in: window, frame: frame)
                    ZStack {
                        picture(window, frame)
                        if usable {
                            over(frame, window)
                            instruments
                                .frame(width: room.width, height: room.height)
                                .position(x: room.midX, y: room.midY)
                                .modifier(Hush())
                            CountdownView(frame: frame)
                            ExposingView(frame: frame)
                        }
                    }
                    .coordinateSpace(name: "viewfinder")
                    .onChange(of: frame.offsetBy(dx: geo.frame(in: .global).minX, dy: geo.frame(in: .global).minY), initial: true) { model.stage.gate = $1 }
                }
            }
            .task(id: hasPicture) { await comeUp() }
            #if DEBUG
            .task {
                // "-finder focus", "lock", "split", "flip": what the fingers would do, three seconds in.
                try? await Task.sleep(for: .seconds(3))
                let p = CGPoint(x: 190, y: 230)
                switch UserDefaults.standard.string(forKey: "finder") {
                case "focus": pointSet = true; land(at: p)
                case "lock": pointSet = true; land(at: p); model.camera.lock(at: p)
                case "split": splitPoints(at: p, in: CGRect(x: 22, y: 0, width: 360, height: 540))
                case "flip": finder.flip(model.camera)
                default: break
                }
            }
            #endif
            .task(id: missing) {
                paused = false
                guard missing else { return }
                try? await Task.sleep(for: .seconds(1.8))
                if !Task.isCancelled { withAnimation(Motion.fade) { paused = true; holds = false } }
            }
            .onChange(of: model.exposed) {
                if !model.viewfinderCovered { model.stage.windOn(closing: prefs.shutter <= model.camera.maxSingleExposure || model.portrait) }
            }
            .onChange(of: prefs.showLevel) { model.updateSensors() }
            .onChange(of: model.isActive) { if !model.isActive { holds = false } }          // by the time they're back it's of somewhere else
            .onChange(of: finder.turning) { if finder.turning { backToAuto() } }      // the other camera starts on automatic
            .onChange(of: model.camera.subjectChanges) {
                if Self.letsGo(tapped: pointSet, split: split != nil, locked: model.camera.aeafLocked, busy: model.busyWord != nil || model.captureBusy) { backToAuto() }
            }
            .onChange(of: model.camera.aeafLocked) { _, locked in if !locked, !spotShown { spot = nil } }
    }

    private var aspect: AspectRatio { model.prefs.panoMode ? .r4x3 : model.prefs.aspect }

    // MARK: the picture

    private func picture(_ window: CGRect, _ frame: CGRect) -> some View {
        let prefs = model.prefs
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        return ZStack {
            Color.black
            if usable { live(frame).frame(width: window.width, height: window.height).scaleEffect(swell) } else { noPicture }
            if usable {
                Group {
                    Color.black.opacity(lit ? 0 : holds ? 0.3 : 1)
                    Curtain(tick: model.shutterTick, height: window.height, taken: !Motion.isReduced && model.exposing == nil && !prefs.panoMode)
                    GateShape(frame: frame).fill(Self.film, style: FillStyle(eoFill: true))
                    RoundedRectangle(cornerRadius: 2).stroke(.white.opacity(contrast == .increased ? 0.8 : 0.22), lineWidth: 1)
                        .frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                if paused {
                    NoPicture(title: "The camera is paused", text: "A call, another app or a hot iPhone can do that. It comes back by itself.",
                              button: "Try again") { model.camera.setRunning(true) }
                        .transition(.opacity)
                }
            }
        }
        .clipShape(shape)
        .overlay {
            // Glass set a little into the body: dark at its upper edge, a glint at the lower one.
            shape.stroke(LinearGradient(colors: contrast == .increased ? [Theme.soft] : [Color(red: 0.021, green: 0.019, blue: 0.018), Theme.cream.opacity(0.10), Theme.cream.opacity(0.26)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1).accessibilityHidden(true)
        }
        .modifier(Turned(degrees: finder.turn))
        .animation(Motion.heavy, value: prefs.aspect)
        .animation(Motion.heavy, value: prefs.panoMode)
    }

    private func live(_ frame: CGRect) -> some View {
        let simulated = model.camera.isSimulated, whole = Self.whole(frame), at = whole.origin
        // From the picture's own corner to the window's.
        func seen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + at.x, y: p.y + at.y) }
        return ZStack {
            if simulated {
                Image(uiImage: SimulatedScene.preview).resizable().scaledToFill()
                    .scaleEffect(x: model.camera.position == .front ? -1 : 1, y: 1)
                    .accessibilityHidden(true)
            }
            if simulated || model.camera.status == .running {
                CameraPreview(session: simulated ? nil : model.camera.session, points: points, corner: at,
                              onTouch: { p in
                                  let p = p.map(seen)
                                  touch = p.flatMap { !model.captureBusy && frame.contains($0) ? $0 : nil }
                              }, onTap: { layer, device in
                                  let layer = seen(layer)
                                  guard frame.contains(layer) else { return }
                                  // A panorama's locked exposure or a long exposure's manual settings mustn't be reset by a tap.
                                  if let busy = model.busyWord { finder.refuse(busy); return }
                                  split = nil                                     // one finger: back to combined focus and exposure
                                  pointSet = true
                                  model.camera.focus(at: device)
                                  land(at: layer)
                              }, onDoubleTap: {
                                  if let busy = model.busyWord { finder.refuse(busy); return }
                                  finder.flip(model.camera)
                              }, onLongPress: { layer, device in
                                  let layer = seen(layer)
                                  guard frame.contains(layer) else { return }
                                  if let busy = model.busyWord { finder.refuse(busy); return }
                                  split = nil
                                  pointSet = true
                                  land(at: layer)
                                  withAnimation(Motion.quiet) { model.camera.lock(at: device) }
                                  Feedback.lift()
                              }, onTwoFingerTap: { mid in
                                  if let busy = model.busyWord { finder.refuse(busy); return }
                                  splitPoints(at: seen(mid), in: frame)
                              }, onPinch: pinched)
                    .accessibilityElement()
                    .accessibilityLabel("Viewfinder")
                    .accessibilityValue(described)
                    .accessibilityAction(named: "Lock focus and light on the middle") {
                        guard !model.captureBusy, let d = points.devicePoint(for: CGPoint(x: frame.midX, y: frame.midY)) else { return }
                        pointSet = true
                        model.camera.lock(at: d)
                    }
                    .accessibilityAction(named: "Automatic focus and light") { if !model.captureBusy { backToAuto() } }
                    .accessibilityAction(named: "Switch camera") { if !model.captureBusy { finder.flip(model.camera) } }
            }
        }
        .frame(width: whole.width, height: whole.height)
        .position(x: whole.midX, y: whole.midY)
    }

    private var described: String {
        let camera = model.camera
        let lens = camera.lenses.first { $0.id == camera.selectedLens }.map { ", \($0.label) times" } ?? ""
        return (camera.position == .front ? "Front camera" : "Back camera\(lens)") + (camera.aeafLocked ? ", focus and light locked" : "")
    }

    // MARK: over the picture

    @ViewBuilder private func over(_ frame: CGRect, _ window: CGRect) -> some View {
        let prefs = model.prefs
        GridShape(frame: frame)
            .stroke(.white.opacity(contrast == .increased ? 0.7 : 0.34), lineWidth: 0.5)
            .shadow(color: .black.opacity(0.35), radius: 0.5)
            .opacity(prefs.showGrid && (lit || holds) ? 1 : 0)              // lines on a black finder look broken
            .modifier(Turned(degrees: finder.turn))          // it's on the glass: it goes over with the picture
            .animation(Motion.heavy, value: prefs.aspect)
            .allowsHitTesting(false).accessibilityHidden(true)
        if prefs.showLevel {
            LevelLine(quiet: !lit || quiet).position(x: frame.midX, y: frame.midY).modifier(Hush())
        }
        if prefs.panoMode { PanoGuide(frame: frame) }
        if let s = split {
            SplitMarker(kind: .focus).position(s.focus)
                .gesture(drag(frame) { p in split?.focus = p; if let d = points.devicePoint(for: p) { model.camera.setFocus(at: d) } })
            SplitMarker(kind: .exposure).position(s.exposure)
                .gesture(drag(frame) { p in split?.exposure = p; if let d = points.devicePoint(for: p) { model.camera.setExposure(at: d) } })
        } else if let p = touch ?? spot {
            let locked = model.camera.aeafLocked
            FocusReticle(locked: locked)
                .scaleEffect(touch != nil && !Motion.isReduced ? 1.22 : 1)
                .opacity(touch != nil ? 0.7 : spotShown || locked ? 1 : 0)
                .position(p)
                .allowsHitTesting(false)
        }
    }

    /// Along the top: focus, a word, the meter. Along the bottom: the other camera and the options.
    private var instruments: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack(alignment: .top, spacing: Space.s) {
                    if pointSet || split != nil || model.camera.aeafLocked { focusKey.transition(.opacity.combined(with: .scale(scale: 0.9))) }
                    Spacer(minLength: 0)
                    if model.prefs.showMeter { FinderMeter().allowsHitTesting(false).padding(.top, 8).padding(.trailing, 8) }
                }
                .animation(Motion.quiet, value: pointSet)
                FinderWord(standing: model.prefs.panoMode ? PanoGuide.word(model) : nil, meter: model.prefs.showMeter)
            }
            Spacer(minLength: 0)
            FinderBar { openLook() }.padding(.bottom, 8)
        }
        .opacity(lit ? 1 : 0)
    }

    /// Focus was set by hand: says so, and undoes it.
    private var focusKey: some View {
        let locked = model.camera.aeafLocked
        return Button {
            if let busy = model.busyWord { finder.refuse(busy); return }
            Feedback.selection()
            backToAuto()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: locked ? "lock.fill" : "arrow.counterclockwise").contentTransition(.symbolEffect(.replace))
                Text(locked ? "Locked" : "Auto").fixedSize()
            }
            .font(Theme.small)
            .foregroundStyle(locked ? AnyShapeStyle(Theme.cocoa) : AnyShapeStyle(.primary))
            .padding(.horizontal, 11).frame(minHeight: 30)
            .floating(on: locked)
            .padding(.leading, 8).padding(.top, 8).padding(.trailing, 6).padding(.bottom, 6)      // a bigger target than it looks
            .contentShape(Rectangle())
        }
        .buttonStyle(.press(.key))
        .deckType()
        .accessibilityLabel(locked ? "Focus and light are locked" : "Focus and light set by hand")
        .accessibilityHint("Back to automatic")
    }

    // MARK: no picture

    private enum Trouble { case off, failed }
    private var trouble: Trouble? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "finder") { case "off": return .off; case "failed": return .failed; default: break }
        #endif
        return model.camera.status == .unauthorized ? .off : model.camera.status == .failed ? .failed : nil
    }
    private var usable: Bool { trouble == nil }

    @ViewBuilder private var noPicture: some View {
        switch trouble {
        case .off:
            NoPicture(title: "The camera is off", text: "Allow Caramel to use it in Settings. Your roll is still here.",
                      button: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        case .failed:
            NoPicture(title: "The camera didn't start", text: "Close other apps that use it, then try again.",
                      button: "Try again") { Task { await model.camera.start() } }
        case nil: EmptyView()
        }
    }

    // MARK: coming up from black

    private var running: Bool { model.camera.isSimulated || (model.camera.status == .running && model.camera.sessionRunning) }
    private var hasPicture: Bool { running && !model.viewfinderCovered && !finder.turning }
    /// It should be running and isn't: a call, or another app has the camera.
    private var missing: Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "finder") == "paused" { return true }
        #endif
        return model.camera.status == .running && !model.camera.sessionRunning && !model.viewfinderCovered && model.isActive
    }

    private func comeUp() async {
        if hasPicture {
            try? await Task.sleep(for: .milliseconds(80))       // a camera's first pictures are often black or half exposed
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.38)) { lit = true }
        } else if finder.turning {
            withAnimation(.linear(duration: 0.10)) { lit = false; holds = false }
        } else {
            // Under whatever is covering it: next time it comes up out of the shade.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, !finder.comparing else { return }
            holds = (lit || holds) && model.isActive && model.viewfinderCovered
            lit = false
        }
    }

    // MARK: focus

    /// The reticle comes down where the finger was, holds, and fades. Locked, it stays.
    private func land(at p: CGPoint) {
        withAnimation(Motion.press) { touch = nil; spot = p; spotShown = true }
        fading?.cancel()
        fading = Task {
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { spotShown = false }
        }
    }

    /// Two markers either side of where the fingers landed: one focuses, the sun meters. Drag either.
    private func splitPoints(at mid: CGPoint, in frame: CGRect) {
        let x = min(max(mid.x, frame.minX + 92), frame.maxX - 92)
        let y = min(max(mid.y, frame.minY + 100), frame.maxY - 100)
        let f = CGPoint(x: x - 56, y: y), e = CGPoint(x: x + 56, y: y)
        touch = nil; spot = nil
        split = (f, e)
        pointSet = true
        if let d = points.devicePoint(for: f) { model.camera.setFocus(at: d) }
        if let d = points.devicePoint(for: e) { model.camera.setExposure(at: d) }
        Feedback.lift()
        finder.say("Drag either one", for: 2.4)
    }

    /// Pointed at something else: a tap was for what was there before. What was locked, or put in two places, stays until it's undone.
    static func letsGo(tapped: Bool, split: Bool, locked: Bool, busy: Bool) -> Bool { tapped && !split && !locked && !busy }

    private func backToAuto() {
        withAnimation(Motion.quiet) { forgetPoints(); model.camera.resetToAuto() }
    }

    private func forgetPoints() {
        fading?.cancel()
        touch = nil; spot = nil; spotShown = false; split = nil; pointSet = false
    }

    /// Dragging a split marker: follows the finger inside the picture, and re-aims as it moves (throttled by the drag's own rate), so the picture
    /// responds while you drag.
    private func drag(_ frame: CGRect, _ moved: @escaping (CGPoint) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("viewfinder"))
            .onChanged { g in
                guard !model.captureBusy else { return }
                moved(CGPoint(x: min(max(g.location.x, frame.minX + 24), frame.maxX - 24), y: min(max(g.location.y, frame.minY + 24), frame.maxY - 24)))
            }
            .onEnded { _ in Feedback.land() }
    }

    // MARK: lenses

    private func pinched(_ state: UIGestureRecognizer.State, _ scale: CGFloat) {
        let camera = model.camera, lenses = camera.lenses, zooms = lenses.map(\.zoomFactor)
        guard let now = lenses.firstIndex(where: { $0.id == camera.selectedLens }) else { return }
        switch state {
        case .began:
            touch = nil
            if let busy = model.busyWord { finder.refuse(busy); return }
            pinch = (now, false)
        case .changed:
            guard let start = pinch?.start else { return }
            let next = LensPinch.step(zooms, from: start, now: now, scale: scale)
            if next != now {
                camera.select(lens: lenses[next])
                Feedback.click(.whole)
                finder.say("\(lenses[next].label)×")
            }
            let past = LensPinch.isPastEnd(zooms, from: start, scale: scale)
            if past, pinch?.atEnd == false { Feedback.stop(); finder.say("\(lenses[next].label)×") }
            pinch?.atEnd = past
            if !Motion.isReduced, zooms.indices.contains(start) { swell = max(1, 1 + Motion.rubber(log(zooms[start] * scale / zooms[next]), limit: 0.07)) }
        default:
            pinch = nil
            withAnimation(Motion.glide) { swell = 1 }
        }
    }

    // MARK: places

    /// Rect of the chosen aspect (portrait orientation) inside the viewfinder.
    static func frameRect(in size: CGSize, aspect: AspectRatio) -> CGRect {
        let target = 1 / aspect.longOverShort   // width / height in portrait
        var w = size.width, h = size.height
        if w / h > target { w = h * target } else { h = w / target }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// The camera's whole 3:4 picture, placed so that `frame` holds just what the photo will.
    static func whole(_ frame: CGRect) -> CGRect {
        let height = max(frame.height, frame.width * 4 / 3), width = height * 3 / 4
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    /// Where the instruments go: on the film round the picture if there's room for them there, otherwise in the picture's corners.
    static func room(in window: CGRect, frame: CGRect) -> CGRect {
        frame.minY - window.minY >= 52 || frame.minX - window.minX >= 60 ? window : frame
    }

    /// Black film, a touch warm.
    private static let film = Color(red: 0.030, green: 0.026, blue: 0.024)
}

/// The instruments step back while the self-timer or a long exposure is running.
private struct Hush: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        let quiet = model.countdown != nil || model.exposing != nil
        content.opacity(quiet ? 0 : 1).allowsHitTesting(!quiet).animation(Motion.fade, value: quiet)
    }
}

/// The word under the top bar. `standing`: what's there when nothing else is said.
private struct FinderWord: View {
    @Environment(Finder.self) private var finder
    let standing: String?
    let meter: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ZStack {
            if let text = finder.word ?? standing {
                // Between the focus key and the meter if it's short enough, otherwise under them.
                ViewThatFits(in: .horizontal) {
                    pill(text).padding(.horizontal, !meter ? 8 : type > .large ? 150 : 120).padding(.top, 8)
                    pill(text).padding(.top, type > .large ? 70 : 60)
                }
                .transition(.opacity.combined(with: .offset(y: Motion.isReduced ? 0 : -8)))
            }
        }
        .modifier(Shake(times: CGFloat(finder.refusals)))
        .allowsHitTesting(false)
        .deckType()
        .accessibilityHidden(finder.word != nil)          // the control that was changed says it
    }

    private func pill(_ text: String) -> some View {
        Text(text).font(Theme.value).foregroundStyle(Theme.label)
            .lineLimit(1).fixedSize()
            .contentTransition(.opacity)
            .padding(.horizontal, 11).frame(minHeight: 28)
            .background(Theme.smoked, in: Capsule())
    }
}

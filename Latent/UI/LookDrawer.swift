import SwiftUI

// MARK: - Options

/// The options, and Settings in the same sheet: it grows to the whole screen, and one makes way for the other.
struct OptionsSheet: View {
    @Binding var inSettings: Bool
    @State private var height: PresentationDetent
    /// Settings is there and all the way up: it has no half height.
    @State private var stays: Bool

    init(inSettings: Binding<Bool>) {
        _inSettings = inSettings
        _height = State(initialValue: inSettings.wrappedValue ? .large : .custom(LookHeight.self))
        _stays = State(initialValue: inSettings.wrappedValue)
    }

    var body: some View {
        ZStack {
            if inSettings { SettingsView().toasts().transition(.swap) } else { LookDrawer(openSettings: enter).transition(.swap) }
        }
        .presentationDetents(stays ? [.large] : [.custom(LookHeight.self), .large], selection: $height)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(inSettings ? .automatic : .enabled)
        .preferredColorScheme(.dark)
    }

    private func enter() {
        withAnimation(Motion.glide) { inSettings = true; height = .large }
        Task { try? await Task.sleep(for: .seconds(0.6)); stays = inSettings }
    }
}

/// The camera's one page of options: a print of the newest photo with the settings as they are, and everything that can be set for the next ones.
/// Opened with the button in the corner of the viewfinder. Pulled up, the print grows.
struct LookDrawer: View {
    var openSettings: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var live = LookPrint()
    /// What Reset changed, and to what: it can be undone for as long as nothing has been changed since.
    @State private var undoing: (before: LookSettings, after: LookSettings)?

    var body: some View {
        let now = LookSettings(model), plain = now.reset(keepingCamera: model.captureBusy)
        VStack(spacing: 0) {
            PrintTable(live: live, canReset: plain != now, canUndo: undoing?.after == now, reset: { reset(now, to: plain) }, undo: undo)
                .padding(.top, Space.xl).padding(.bottom, Space.m)
                .padding(.horizontal, Space.edge)
                .frame(minHeight: 150, maxHeight: .infinity)
            CameraOptions(now: now, openSettings: openSettings) { dismiss() }
                .layoutPriority(1)
        }
        .padding(.bottom, Space.xl)
        .ignoresSafeArea(.container, edges: .bottom)
        .onChange(of: now) { if undoing?.after != now { undoing = nil } }
        .onDisappear { live.stop() }
        // Not glass: its small words have to be read, and the print judged, over any scene.
        .asSheet()
        .preferredColorScheme(.dark)
    }

    private func reset(_ now: LookSettings, to plain: LookSettings) {
        Feedback.click(.rest)
        withAnimation(Motion.quiet) {
            plain.set(model)
            undoing = (now, plain)
        }
        UIAccessibility.post(notification: .announcement, argument: "Back to normal")
    }

    private func undo() {
        guard let before = undoing?.before else { return }
        Feedback.click(.rest)
        withAnimation(Motion.quiet) { before.set(model); undoing = nil }
    }
}

/// About half the screen, and enough for the options and a print on a small one.
private struct LookHeight: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "lookTall") { return context.maxDetentValue }
        #endif
        return context.dynamicTypeSize.isAccessibilitySize ? context.maxDetentValue : min(context.maxDetentValue, max(context.maxDetentValue * 0.5, 584))
    }
}

// MARK: - The print

/// The print with what it is beside it, or under it when there's room. Hold it to see the photo without the film.
private struct PrintTable: View {
    @Environment(AppModel.self) private var model
    let live: LookPrint
    let canReset: Bool, canUndo: Bool
    let reset: () -> Void, undo: () -> Void

    @State private var pressed = false
    @State private var holding = false
    @State private var thumbnail: UIImage?
    @AppStorage("lookPrintHeld") private var heldOnce = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let subject = subject, film = model.prefs.film
        GeometryReader { geo in
            let tall = geo.size.height > 320
            let layout = tall ? AnyLayout(VStackLayout(spacing: Space.l)) : AnyLayout(HStackLayout(spacing: Space.l))
            layout {
                print
                    .frame(maxWidth: tall ? .infinity : geo.size.width * 0.6, maxHeight: .infinity, alignment: tall ? .center : .leading)
                    .fixedSize(horizontal: !tall, vertical: false)
                let words = tall ? AnyLayout(HStackLayout(alignment: .center)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
                words {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(holding ? "No film" : "Options")
                            .font(Theme.title).foregroundStyle(Theme.label).lineLimit(2).minimumScaleFactor(0.7)
                        // With the largest text there's only room for it on the page.
                        if !type.isAccessibilitySize || holding || live.failed {
                            Text(caption(subject, film)).font(Theme.note).foregroundStyle(Theme.soft)
                                .lineLimit(tall ? 3 : 5).minimumScaleFactor(0.6)
                        }
                    }
                    Spacer(minLength: 0)
                    ZStack(alignment: .bottomLeading) {
                        if !heldOnce, !canReset, !canUndo, live.plain != nil, !type.isAccessibilitySize {
                            Label("Hold the photo to see it without the film", systemImage: "hand.tap")
                                .font(Theme.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true).transition(.opacity)
                        }
                        resetButton
                    }
                    .animation(Motion.fade, value: live.plain == nil)
                }
                .frame(maxWidth: .infinity, maxHeight: tall ? nil : .infinity, alignment: .leading)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(Motion.quiet, value: tall)
        }
        .onChange(of: asked(subject, film), initial: true) { _, asked in
            live.show(.init(photo: subject, film: film, options: asked.options))
        }
        .task(id: subject?.id) {
            guard let subject else { thumbnail = nil; return }
            thumbnail = await model.roll.thumbnail(for: subject, maxPixel: 400)
        }
    }

    private var print: some View {
        let image = holding ? live.plain ?? live.image : live.image ?? thumbnail
        return ZStack {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .contentTransition(.opacity)
                    .animation(holding ? nil : Motion.fade, value: ObjectIdentifier(image))
            } else {
                Theme.panel.aspectRatio(1.5, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.print))
        .overlay(RoundedRectangle(cornerRadius: Radius.print).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .overlay(alignment: .bottomTrailing) {
            if live.slow {
                ProgressView().controlSize(.small).tint(.white).padding(6).background(.black.opacity(0.55), in: Circle()).padding(6).transition(.opacity)
            }
        }
        .animation(Motion.fade, value: live.slow)
        .shadow(color: .black.opacity(0.6), radius: 10, y: 5)
        .scaleEffect(pressed && !Motion.isReduced ? 0.985 : 1)
        .animation(Motion.press, value: pressed)
        // It gives at once. The film goes a moment later, so that pulling the drawer by the photo doesn't make it flash.
        .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 14, perform: {}, onPressingChanged: { pressed = $0 })
        .task(id: pressed) {
            if pressed {
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled, live.plain != nil else { return }
                holding = true; Feedback.lift()
            } else if holding {
                holding = false; heldOnce = true; Feedback.land()
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(holding ? "Your photo without the film" : "Your photo with these settings")
        .accessibilityAction(named: holding ? "Show it with the film" : "Show it without the film") { holding.toggle() }
    }

    private var resetButton: some View {
        Button { canUndo ? undo() : reset() } label: {
            HStack(spacing: 6) {
                Image(systemName: canUndo ? "arrow.uturn.backward" : "arrow.counterclockwise").font(Theme.small)
                Text(canUndo ? "Undo" : "Reset").font(Theme.button)
            }
            .foregroundStyle(canUndo ? Theme.caramel : Theme.label)
            .contentTransition(.opacity)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .background { LookPiece() }
            .fingertip()
        }
        .buttonStyle(.press(.key))
        .opacity(canReset || canUndo ? 1 : 0)
        .disabled(!canReset && !canUndo)
        .animation(Motion.fade, value: canReset || canUndo)
        .accessibilityHint(canUndo ? "Brings back the settings from before the reset" : "Puts every option back to normal")
    }

    /// The newest photo that still has its negative.
    private var subject: RollItem? {
        let recent = model.roll.items.lazy.filter(\.hasNegative).prefix(60)
        #if DEBUG
        let back = UserDefaults.standard.integer(forKey: "lookBack")                // "-lookBack 3": an older photo; -1: none
        if back != 0 { return back < 0 ? nil : recent.dropFirst(back).first }
        #endif
        return recent.first
    }

    private func caption(_ subject: RollItem?, _ film: FilmStock) -> String {
        if holding { return "Let go to bring it back." }
        if live.failed { return "This photo couldn't be printed." }
        if subject == nil { return "For your next photos. Shown on a test picture until you've taken one." }
        return "For your next photos. Shown on your last one, on \(film.displayName)."
    }

    /// What the print depends on.
    private struct Asked: Equatable {
        let options: DevelopOptions, key: String
        static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    }
    private func asked(_ subject: RollItem?, _ film: FilmStock) -> Asked {
        let now = LookSettings(model)
        let options = LookPrint.options(model.currentOptions(for: film), for: subject.map(model.roll.recipe), film: film)
        return Asked(options: options, key: "\(subject?.id ?? "")|\(film.id)|\(model.prefs.aspect.rawValue)|\(now)")
    }
}

// MARK: - What can be set

/// How the photo comes out next to the print; how it's taken below that, by the thumb.
private struct CameraOptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var type
    let now: LookSettings
    let openSettings: () -> Void
    let close: () -> Void
    @State private var refusals = 0

    var body: some View {
        // Scrolls only if it must, so that the controls answer at once when it needn't.
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }.scrollIndicators(.hidden)
        }
    }

    private var rows: some View {
        @Bindable var prefs = model.prefs
        return VStack(alignment: .leading, spacing: 0) {
            if type.isAccessibilitySize {
                Text("For your next photos.").font(Theme.note).foregroundStyle(Theme.soft).padding(.bottom, Space.s)
            }
            LookSlider(title: "Grain", value: $prefs.grainAmount, range: 0...2, step: 0.25, neutral: LookSettings.plain.grain, label: LookLabels.grain)
            LookSlider(title: "Flare", value: $prefs.flareAmount, range: 0...1.5, step: 0.1, neutral: LookSettings.plain.flare, label: LookLabels.flare)
            LookChoice(title: "Shape", options: AspectRatio.allCases.map { ($0, $0.label) }, chosen: prefs.aspect) { shape in withAnimation(Motion.heavy) { prefs.aspect = shape } }
                .disabled(now.mode == .pano)
            Group {
                LookChoice(title: "Timer", options: [(0, "Off"), (3, "3 s"), (10, "10 s")], chosen: now.timer) { model.timerSeconds = $0 }
                LookChoice(title: "Flash", options: [(.off, "Off"), (.auto, "Auto"), (.on, "On")], chosen: hasFlash ? now.flash : .off) { model.flash = $0 }
                    .disabled(!hasFlash || now.mode == .pano)
                LookChoice(title: "Take", options: [(.photo, "Photo"), (.pano, "Panorama")], chosen: now.mode) { mode in
                    LookSettings.use(mode, model)
                    // The rest of a panorama happens in the viewfinder.
                    if mode == .pano { Task { try? await Task.sleep(for: .milliseconds(260)); close() } }
                }
            }
            .disabled(model.captureBusy)
            .overlay {
                // A dead control says why.
                if model.captureBusy {
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        Feedback.refused()
                        withAnimation(Motion.isReduced ? nil : .linear(duration: 0.35)) { refusals += 1 }
                        UIAccessibility.post(notification: .announcement, argument: Self.locked)
                    }
                    .accessibilityHidden(true)
                }
            }
            note
            settings
        }
        .padding(.horizontal, Space.edge)
    }

    /// What's set once and left alone is behind this.
    private var settings: some View {
        Button { Feedback.selection(); openSettings() } label: {
            HStack(spacing: Space.s) {
                LookName(title: "Settings")
                Spacer()
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.dim).accessibilityHidden(true)
            }
            .frame(minHeight: Space.target).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("Settings")
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        .padding(.top, Space.xs)
        .disabled(model.captureBusy)
    }

    private var hasFlash: Bool { model.canFlash }
    private static let locked = "Locked until the panorama is done."

    /// One line at most: why something here can't be used.
    @ViewBuilder private var note: some View {
        if model.captureBusy {
            Label(Self.locked, systemImage: "lock.fill").font(Theme.note).foregroundStyle(Theme.caramel)
                .padding(.top, Space.xs)
                .modifier(Shake(times: CGFloat(refusals)))
        } else if !hasFlash {
            Text("This camera has no flash.").font(Theme.note).foregroundStyle(Theme.soft).padding(.top, Space.xs)
        }
    }
}

extension AppModel {
    /// What has to finish before the camera can be changed, for the finder; nil when nothing does.
    var busyWord: String? { exposing != nil ? "Wait for the exposure" : pano != nil ? "Finish the panorama first" : nil }
    var canFlash: Bool { camera.hasFlash || (camera.isSimulated && camera.position == .back) }
}

// MARK: - On the viewfinder

/// Along the bottom of the viewfinder, where the thumb is: the other camera on the left, the options on the right, and between them what's switched on.
struct FinderBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Finder.self) private var finder
    var open: () -> Void

    var body: some View {
        let on = LookSettings(model).said.filter { $0.setting != .flash || model.canFlash }
        HStack(spacing: 0) {
            FinderKey(icon: "arrow.triangle.2.circlepath.camera", turns: true, able: model.camera.hasFrontCamera && !model.captureBusy) {
                if let busy = model.busyWord { finder.refuse(busy); return }
                guard model.camera.hasFrontCamera else { finder.refuse("The camera isn't ready"); return }
                finder.flip(model.camera)
            }
            .accessibilityLabel("Switch camera")
            .accessibilityValue(model.camera.position == .front ? "Front" : "Back")
            // In the middle while there's room; more than fit can be pushed along.
            ViewThatFits(in: .horizontal) {
                tags(on)
                ScrollView(.horizontal, showsIndicators: false) { tags(on) }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .frame(maxWidth: .infinity)
            FinderKey(icon: "switch.2") { Feedback.selection(); open() }
                .accessibilityLabel("Options")
                .accessibilityHint("Grain, flare, shape, timer, flash, panorama and settings")
        }
        .padding(.horizontal, 8)
        .deckType()
        .animation(Motion.quiet, value: on.map(\.words))
    }

    private func tags(_ on: [(setting: LookSetting, words: String)]) -> some View {
        GlassGroup {
            HStack(spacing: Space.s) {
                ForEach(on, id: \.setting) { item in
                    Button {
                        if let busy = model.busyWord { finder.refuse(busy); return }
                        Feedback.selection()
                        LookSettings.turnOff(item.setting, model)
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.words).font(Theme.button).lineLimit(1).fixedSize().contentTransition(.opacity)
                            // Not while a panorama runs: Cancel, below, is what ends that.
                            if !model.captureBusy { Image(systemName: "xmark").font(.system(size: 9, weight: .black)).opacity(0.7) }
                        }
                        .foregroundStyle(Theme.cocoa)
                        .padding(.horizontal, 12).frame(height: 32)
                        .floating(on: true)
                        .fingertip()
                    }
                    .buttonStyle(.press(.key))
                    .accessibilityLabel(LookSettings.spoken(item.setting, item.words))
                    .accessibilityHint("Turns it off")
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Space.xs)
        }
    }
}

/// A round piece of glass with a symbol, for the corners of the viewfinder.
private struct FinderKey: View {
    @Environment(AppModel.self) private var model
    let icon: String
    /// It turns once round, as long as the picture takes to turn over. Half a turn left the camera on it upside down.
    var turns = false
    var able = true
    let action: () -> Void
    @State private var presses = 0

    var body: some View {
        Button { if able { presses += 1 }; action() } label: {
            Image(systemName: icon).font(.system(.body, weight: .medium)).foregroundStyle(.primary).opacity(able ? 1 : 0.45)
                .rotationEffect(.degrees(turns && !Motion.isReduced ? Double(presses) * 360 : 0)).animation(.timingCurve(0.45, 0, 0.12, 1, duration: 0.5), value: presses)
                .upright(model.orientation.angle)
                .frame(width: 42, height: 42)
                .floating(in: Circle())
                .fingertip()
        }
        .buttonStyle(.press(.key))
    }
}

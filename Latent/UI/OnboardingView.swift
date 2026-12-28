import SwiftUI

/// First launch, in under a minute and by doing: the icon unwraps and becomes the shutter; press it in its real place, watch the photo develop,
/// put another film on it. Then the camera asks to be let in.
struct OnboardingView: View {
    var start: () -> Void

    enum Step { case aim, developing, films }
    private static let another = "Now put another film on it."
    private static let negative = "Every photo keeps its negative, so you can change its film any time."

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lesson = FirstLesson()
    @State private var step = Step.aim
    @State private var film = FirstLesson.films[0]
    @State private var progress = 0.0
    @State private var lamp = 0.0
    @State private var named = false
    @State private var triedAnother = false
    /// How far the unwrapping is, in seconds.
    @State private var opened = Self.opens ? 0.0 : Unwrapping.length
    @State private var opening = Self.opens

    var body: some View {
        VStack(spacing: 0) {
            Group {
                window
                    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                words
                    .padding(.horizontal, Space.edge)
            }
            .modifier(ComesUp(time: opened))
            deck
        }
        .overlay(alignment: .top) { top.modifier(ComesUp(time: opened)) }
        .overlayPreferenceValue(ShutterPlace.self) { place in
            GeometryReader { geo in
                if opening, let place { Unwrapping(time: opened, shutter: geo[place], page: geo.size) }
            }
            .allowsHitTesting(false)
        }
        .overlay {
            // Touched anywhere, it hurries up.
            if opening { Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { unwrap(in: 0.25) } }
        }
        .background {
            ZStack {
                Theme.shell
                Theme.surround.opacity(lamp)
                Safelight().opacity(lamp)
            }
            .ignoresSafeArea()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task { await lesson.develop() }
        .task { await debugStart() }
        .task { await open() }
        .onChange(of: lesson.prints[FirstLesson.films[0].id] != nil) { if step == .developing { comeUp() } }
    }

    // MARK: pieces

    private var top: some View {
        HStack {
            Text("Caramel").font(Theme.title).foregroundStyle(Theme.label)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if step == .aim {
                Button(action: start) {
                    Text("Skip").font(Theme.button).foregroundStyle(Theme.label).padding(.horizontal, Space.l).fingertip()
                }
                .buttonStyle(.press)
                .accessibilityLabel("Skip the introduction")
                .transition(.opacity)
            }
        }
        .deckType()
        .padding(.leading, Space.edge).padding(.trailing, Space.xs)
        .frame(height: 44)
    }

    /// The viewfinder, and then the photo, in the same place and at the same size throughout.
    private var window: some View {
        ZStack {
            if let scene = lesson.scene {
                Held(moving: step == .aim && !reduceMotion) { Image(uiImage: scene).resizable().scaledToFit() }
                    .overlay { FrameMarks().padding(Space.l).opacity(step == .aim ? 1 : 0) }
                    .overlay {
                        if step != .aim {
                            ZStack {
                                Color.black
                                if let first = lesson.prints[FirstLesson.films[0].id] {
                                    Image(uiImage: first).resizable().scaledToFit().develop(progress)
                                }
                                ForEach(FirstLesson.films.dropFirst()) { other in
                                    if let print = lesson.prints[other.id] {
                                        Image(uiImage: print).resizable().scaledToFit().opacity(film == other ? 1 : 0).transition(.opacity)
                                    }
                                }
                            }
                            .animation(Motion.fade, value: lesson.prints.count)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .accessibilityElement()
                    .accessibilityLabel(step == .films ? "Your photo on \(film.displayName): a cabin by a lake at dusk, its windows lit"
                                                       : "Through the viewfinder: a cabin by a lake at dusk, its windows lit")
                    .accessibilityAddTraits(.isImage)
            }
        }
        .padding(.top, 48)
        .padding(.horizontal, Space.s)
    }

    /// One size whatever it says, so that the photo above it never moves.
    private var words: some View {
        ZStack {
            Group {
                line("Press the shutter.", "This scene is only for practice.").opacity(step == .aim ? 1 : 0).accessibilityHidden(step != .aim)
                line("It's developing.", "The film's look appears only now.").opacity(step == .developing ? 1 : 0).accessibilityHidden(step != .developing)
            }
            .animation(Motion.fade, value: step)
            VStack(spacing: Space.m) {
                VStack(spacing: 6) {
                    SetName(film: film, shown: named).id(film.id)
                    ZStack {
                        Text(Self.another).opacity(triedAnother ? 0 : 1)
                        Text(Self.negative).opacity(triedAnother ? 1 : 0)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(triedAnother ? Self.negative : Self.another)
                    .font(Theme.text).foregroundStyle(Theme.label)
                }
                strip
                Text("Next, your iPhone asks to let Caramel use the camera.")
                    .font(Theme.note).foregroundStyle(Theme.dim)
            }
            .animation(Motion.fade, value: triedAnother)
            .opacity(step == .films ? 1 : 0).allowsHitTesting(step == .films).accessibilityHidden(step != .films)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Space.l).padding(.bottom, Space.s)
    }

    private func line(_ title: String, _ text: String) -> some View {
        VStack(spacing: Space.s) {
            Text(title).font(Theme.title).foregroundStyle(Theme.label)
            Text(text).font(Theme.text).foregroundStyle(Theme.soft)
        }
        .accessibilityElement(children: .combine)
    }

    private var strip: some View {
        HStack(spacing: Space.s) {
            ForEach(FirstLesson.films) { one in
                Button { choose(one) } label: { FilmLabel(film: one, on: film == one) }
                    .buttonStyle(.press)
            }
        }
    }

    /// Laid out as on the camera, so the shutter is where it will be.
    private var deck: some View {
        ZStack {
            if step == .films {
                Button { Feedback.selection(); start() } label: {
                    BackToCameraFace()
                }
                .buttonStyle(.press)
                .accessibilityLabel("Start taking photos")
                .transition(.opacity)
            } else {
                ShutterButton(enabled: true) { press() }
                    .modifier(ComesUp(time: opened, shutter: true))
                    .transition(.opacity)
            }
        }
        .anchorPreference(key: ShutterPlace.self, value: .center) { $0 }
        .frame(maxWidth: .infinity)
        .frame(height: 84)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: what happens

    /// Not with Reduce Motion, nor while VoiceOver is reading the page.
    private static var opens: Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "step") != nil { return false }
        #endif
        return !Motion.isReduced && !UIAccessibility.isVoiceOverRunning
    }

    private func open() async {
        guard opening else { return }
        #if DEBUG
        // "-open welcome -opening 0.7": stopped there, to be looked at.
        if let still = UserDefaults.standard.string(forKey: "opening").flatMap(Double.init) { opened = still; return }
        #endif
        try? await Task.sleep(for: .seconds(0.25))                  // long enough to know it from the Home Screen
        guard opened == 0 else { return }
        unwrap(in: Unwrapping.length)
    }

    private func unwrap(in seconds: Double) {
        // Already on its way there, it only goes faster to somewhere new.
        withAnimation(.linear(duration: seconds)) { opened = opened < Unwrapping.length ? Unwrapping.length : Unwrapping.length + 0.001 }
        Task {
            try? await Task.sleep(for: .seconds(seconds + 0.05))
            opening = false
        }
    }

    private func press() {
        guard step == .aim else { hurry(); return }
        Feedback.shutter()
        withAnimation(.linear(duration: 0.04)) { step = .developing }
        withAnimation(.easeOut(duration: 0.5)) { lamp = 1 }
        // If the darkroom isn't done yet, the tray stays dark under its lamp until it is.
        if lesson.prints[FirstLesson.films[0].id] != nil { comeUp() }
    }

    private func comeUp() {
        Task {
            try? await Task.sleep(for: .seconds(0.35))              // the shutter closes, and it's dark for a moment
            guard step == .developing, progress == 0 else { return }
            Feedback.developing()
            withAnimation(reduceMotion ? .easeOut(duration: 0.8) : Motion.develop) { progress = 1 }
            withAnimation(.easeInOut(duration: 1.5).delay(0.9)) { lamp = 0 }
            try? await Task.sleep(for: .seconds(2.3))
            nameIt()
        }
    }

    /// Pressed again while it's developing: no need to wait.
    private func hurry() {
        guard lesson.prints[FirstLesson.films[0].id] != nil else { Feedback.refused(); return }
        withAnimation(Motion.hero) { progress = 1; lamp = 0 }
        nameIt()
    }

    private func nameIt() {
        guard step == .developing else { return }
        Feedback.developed()
        withAnimation(Motion.snap) { step = .films }
        Task { try? await Task.sleep(for: .seconds(0.1)); named = true }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func choose(_ other: FilmStock) {
        guard other != film else { return }
        Feedback.selection()
        named = false
        withAnimation(.easeInOut(duration: 0.35)) { film = other; triedAnother = true }
        Task { named = true }
    }

    /// "-open welcome -step films -on press", to get straight there.
    private func debugStart() async {
        #if DEBUG
        let d = UserDefaults.standard
        guard let at = d.string(forKey: "step") else { return }
        while lesson.prints.count < (at == "films" ? FirstLesson.films.count : 1) { try? await Task.sleep(for: .seconds(0.1)) }
        step = .developing; lamp = 1
        if let still = d.string(forKey: "progress").flatMap(Double.init) { progress = still; return }
        progress = 1; lamp = 0; step = .films; named = true
        if let other = FirstLesson.films.first(where: { $0.id == d.string(forKey: "on") }) { film = other; triedAnother = true }
        #endif
    }
}

/// The practice scene and its prints. The scene is a real negative (drawn by `tools/first-photo`), and the same darkroom develops it as any photo:
/// what's shown here is what the films do.
@Observable
@MainActor
final class FirstLesson {
    static let films: [FilmStock] = [.physicalGold, .memory, .press]
    private(set) var scene: UIImage?
    private(set) var prints: [String: UIImage] = [:]

    init() {
        scene = Bundle.main.url(forResource: "first-photo.view", withExtension: "heic").flatMap { UIImage(contentsOfFile: $0.path) }
    }

    /// Everything's developed as soon as this opens, the first film first, so that nothing has to be waited for.
    func develop() async {
        for film in Self.films where prints[film.id] == nil {
            guard let made = await Task.detached(priority: .userInitiated, operation: { try? await Self.print(film) }).value else { continue }
            prints[film.id] = made
        }
    }

    nonisolated static var recipe: DevelopOptions {
        var o = DevelopOptions(aspect: nil, flareAmount: 0.6, date: Date(timeIntervalSince1970: 1_798_400_000))      // a fixed moment: the grain is the same each time
        o.sceneReferred = true
        o.negativeFormat = NegativeCodec.current
        return o
    }

    nonisolated static func print(_ film: FilmStock) async throws -> UIImage? {
        guard let url = Bundle.main.url(forResource: "first-photo.neg", withExtension: "heic") else { throw DarkroomError.decode }
        let jpeg = try await Darkroom.shared.redevelop(negative: Data(contentsOf: url), metadata: [:], stock: film, options: recipe)
        return UIImage(data: jpeg)?.preparingForDisplay()
    }
}

/// What's in a hand is never quite still, and that's what tells a viewfinder from a picture.
private struct Held<Content: View>: View {
    var moving: Bool
    @ViewBuilder var content: Content

    var body: some View {
        TimelineView(.animation(paused: !moving)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            content
                .scaleEffect(1.035)
                .offset(x: moving ? 2.6 * sin(t * 0.71) + 1.3 * sin(t * 1.73 + 1) : 0, y: moving ? 2.2 * sin(t * 0.59 + 2) + 1.1 * sin(t * 1.37) : 0)
                .rotationEffect(.degrees(moving ? 0.16 * sin(t * 0.47) : 0))
        }
        .clipped()
    }
}

/// The corners of a viewfinder.
private struct FrameMarks: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size, l: CGFloat = 18
            Path { p in
                for (x, y, h, v) in [(0, 0, l, l), (s.width, 0, -l, l), (0, s.height, l, -l), (s.width, s.height, -l, -l)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                    p.move(to: CGPoint(x: x + h, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + v))
                }
            }
            .stroke(.white.opacity(0.75), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

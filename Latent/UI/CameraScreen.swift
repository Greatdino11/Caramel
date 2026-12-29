import SwiftUI

/// The back of the camera. Everything else (the roll, the settings, a photo developing) lies on top of it and goes back to it, and the shutter works
/// from the moment they start to go.
struct CameraScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var finder = Finder()
    @State private var showWelcome = false
    @State private var showRoll = false
    @State private var openLatest = true
    @State private var showLook = false
    /// The options have made way for Settings, in the same sheet.
    @State private var inSettings = false
    /// How far down the screen that sheet starts.
    @State private var lookTop: CGFloat?
    /// It has come to rest there: where it's going is known before it has arrived.
    @State private var lookRests = false
    @State private var films = FilmsLift()
    /// Where the row of films starts, on the screen.
    @State private var filmRow: CGFloat = 0
    /// The exposure dial is where the films are.
    @State private var dialOut = false
    @GestureState private var swiping = false
    /// This swipe is lifting the page of films. Nil: it hasn't gone far enough to tell.
    @State private var lifting: Bool?
    @State private var showSheet: ReadySheet?
    /// A sheet is being pulled down: the camera can start waking up behind it.
    @State private var sheetGoing = false
    /// A contact sheet that was pointed out and left alone: the roll still has it.
    @State private var passedOver: URL?

    private struct ReadySheet: Identifiable { let url: URL; var id: URL { url } }

    /// The viewfinder can't be seen.
    private var covered: Bool { showRoll || (films.isUp && !films.isGoing) || ((showLook && inSettings || showSheet != nil) && !sheetGoing) }

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top
            back(ears: top >= 44 ? top : nil, short: geo.size.height < 700)
        }
        .background(Theme.shell.ignoresSafeArea())
        .background {
            // Volume buttons fire the shutter while the viewfinder can be seen, the look drawer included.
            HardwareShutter(enabled: !covered) { if !Self.isPresenting || showLook { shoot() } }
        }
        .environment(finder)
        .overlay {
            if showLook {
                // The scene stays in sight behind the drawer: touching it puts the drawer away.
                Color.clear.contentShape(Rectangle()).onTapGesture { showLook = false }.accessibilityHidden(true)
            }
        }
        .overlay {
            // The drawer isn't quite as wide as the screen: beside it there's the camera's body, not slivers of the scene. The scene fades out along
            // the drawer's round corners.
            if let lookTop {
                HStack { besideLook; Spacer(); besideLook }
                    .padding(.top, lookTop).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    .opacity(showLook && lookRests ? 1 : 0).animation(showLook && lookRests ? .easeOut(duration: 0.2) : nil, value: showLook && lookRests)
            }
        }
        .task(id: lookTop) {
            lookRests = false
            guard lookTop != nil else { return }
            try? await Task.sleep(for: .seconds(0.45))
            if !Task.isCancelled { lookRests = true }
        }
        .overlay(alignment: .top) { JustDeleted() }
        .overlay {
            // Not behind the roll, where it would come up with nobody looking.
            if let item = model.reveal, !showRoll {
                RevealView(item: item, shoot: shoot) { withAnimation(Motion.fade) { model.reveal = nil } }
                    .transition(.goingAway)
            }
        }
        .overlay(alignment: .top) { messages }
        // The page of films comes up out of their row, under the finger.
        .overlay { if films.isReady || films.isOut { FilmsDrawer(films: films, row: filmRow) } }
        .task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { films.on = { model.prefs.film.id }; films.prepare(); films.board.prepare() } }
        .onChange(of: swiping) { if !swiping, lifting != nil { lifting = nil; films.drop() } }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .sheet(isPresented: $showLook, onDismiss: { inSettings = false; lookTop = nil }) {
            OptionsSheet(inSettings: $inSettings).modifier(Pulled(going: $sheetGoing))
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: {
                    // Sent all the way up, it's said to be there before it is: what's beside it is only seen lower down.
                    if $0 > 150 { lookTop = $0 }
                }
        }
        .sheet(item: $showSheet) { ContactSheetView(url: $0.url).toasts().modifier(Pulled(going: $sheetGoing)) }
        // Over the camera rather than presented on top of it: the shutter works the moment the roll starts to go, and a photo can fly to its place.
        .accessibilityHidden(showRoll)
        .overlay {
            if showRoll {
                RollView(openLatest: openLatest, exit: { showRoll = false })        // it brings its own way of going
            }
        }
        // The first page is simply there: it opens with the icon, and mustn't slide up over a camera nobody has seen yet.
        .overlay { if !model.prefs.onboarded, !Self.automated { Theme.shell.ignoresSafeArea() } }
        .onChange(of: model.prefs.onboarded, initial: true) { _, done in
            guard !done, !Self.automated else { showWelcome = false; return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { showWelcome = true }
        }
        .fullScreenCover(isPresented: $showWelcome) {
            OnboardingView {
                model.prefs.onboarded = true
                Task { await model.launch() }
            }
        }
        .task {
            if model.prefs.onboarded || Self.automated { await model.launch() }
            #if DEBUG
            await model.developDemoRollIfRequested()
            // To get straight to a screen: "-open grid", "-open photo -tool LAB"…
            switch UserDefaults.standard.string(forKey: "open") {
            case "photo": showRoll = true
            case "grid", "select", "double": openLatest = false; showRoll = true
            case "look": showLook = true
            case "films": films.open()
            case "settings": inSettings = true; showLook = true
            case "reveal": model.reveal = model.roll.items.first
            case "welcome": model.prefs.onboarded = false
            case "widgets": await WidgetGallery.show()
            default: break
            }
            await debugFinder()
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            model.isActive = phase == .active
            // Back from Settings, or from the app that had the camera.
            if phase == .active, model.camera.status == .unauthorized || model.camera.status == .failed { Task { await model.camera.start() } }
        }
        .onChange(of: model.roll.items, initial: true) { _, items in
            WidgetPublisher.shared.publish(items)
            RemoteShutter.shared.publish()
        }
        .onChange(of: model.isActive) { RemoteShutter.shared.publish() }
        // From a widget or Control Center: the camera, or the photo that was tapped.
        .onReceive(NotificationCenter.default.publisher(for: .openCamera)) { _ in uncover() }
        .onOpenURL { url in
            guard let link = WidgetLink(url) else { return }
            uncover()
            if case .photo(let base) = link { model.photoToOpen = base; showRoll = true }
        }
        .onChange(of: model.prefs.selectedStockID) { RemoteShutter.shared.publish() }
        .onChange(of: model.notice) { if model.notice != nil { finder.hush() } }
        .onChange(of: covered) { _, covered in finder.comparing = films.isUp && !showRoll; model.viewfinderCovered = covered }
        .onChange(of: showLook && inSettings || showSheet != nil) { sheetGoing = false }
        .onChange(of: model.sheets.problem) { _, problem in if let problem, !showRoll { model.show("The contact sheet couldn't be made. \(problem)") } }
        .alert("That didn't work", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        // Not over a photo that's being looked at: when there's only the camera again.
        .alert("Your photos can go to Photos too", isPresented: Binding(get: { model.explainPhotos && !model.viewfinderCovered && model.reveal == nil }, set: { _ in })) {
            Button("Continue") { model.photosExplained() }
        } message: {
            Text("Caramel keeps every photo on its own roll. If you allow it in the next question, each one is also saved in the Photos app and kept up to date there.")
        }
        // Waits until the roll or settings is closed: an alert can't show underneath them.
        .alert("Photos is off for Caramel", isPresented: Binding(get: { model.tellPhotosIsOff && !model.viewfinderCovered },
                                                                 set: { if !$0 { model.tellPhotosIsOff = false } })) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Your photos are safe on the roll. Allow Photos in Settings and they go there too.")
        }
        .alert("Caramel stops opening on \(model.tellExpiry.map(AppExpiry.text) ?? "")", isPresented: Binding(get: { model.tellExpiry != nil && !model.tellPhotosIsOff && !model.viewfinderCovered },
                                                           set: { if !$0 { model.tellExpiry = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Install it again before then, over the top of this one. Don't delete it: your roll is inside.")
        }
    }
}

private extension CameraScreen {
    private var besideLook: some View {
        Theme.shell
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Radius.sheet)
                    Color.black
                }
            }
            .frame(width: Radius.sheet + 12)
    }

    /// `ears`: the height of the strip beside the island or the notch, if there is one. Nothing goes there: it's out of reach.
    func back(ears: CGFloat?, short: Bool) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: ears.map { short ? $0 : $0 + 4 } ?? Space.s)
            Viewfinder(quiet: showLook || model.reveal != nil) { showLook = true }
                .padding(.horizontal, Space.xs)
                .layoutPriority(1)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if !dialOut { CompareFilms { films.open() }.transition(.opacity) }
                    Spacer(minLength: 0)
                    ExposureKey(out: $dialOut)
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, short ? 0 : 2)
                StockStrip(quiet: films.isOut, films: films)
                    .modifier(DrumFace(turn: dialOut ? -1 : 0)).allowsHitTesting(!dialOut).accessibilityHidden(dialOut)
                    .overlay { if dialOut { CameraDial(out: $dialOut).transition(.modifier(active: DrumFace(turn: 1), identity: DrumFace(turn: 0))) } }
                    .opacity(showLook ? 0 : 1)              // it goes from edge to edge, and the drawer doesn't quite: its ends would stick out
                    .animation(Motion.fade, value: showLook)
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { filmRow = $0 }
            .simultaneousGesture(compareSwipe)
            ControlDeck(quiet: showLook || films.isOut, openRoll: { withAnimation(Motion.fade) { showRoll = true } })
                .padding(.horizontal, Space.edge)
                .padding(.top, short ? 2 : 6)
                .padding(.bottom, 10)
        }
        // The picture seldom needs all the height. What's left goes above it, so that the shutter is exactly where it is on every other screen.
        .frame(maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(.container, edges: ears == nil ? [] : .top)
    }

    /// Up, as the arrow beside "Compare films" points: the page comes along with the finger.
    private var compareSwipe: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($swiping) { _, on, _ in on = true }
            .onChanged { g in
                let up = -g.translation.height
                if lifting == nil { lifting = !dialOut && up > 0 && up > abs(g.translation.width) * 1.2 }
                if lifting == true { films.drag(to: up) }
            }
            .onEnded { g in
                if lifting == true { films.release(at: -g.translation.height, speed: -g.velocity.height) }
                lifting = nil
            }
    }

    /// What the camera says, one thing at a time, at the top of the picture, under the meter.
    @ViewBuilder var messages: some View {
        let ready = model.sheets.ready.flatMap { $0 == passedOver ? nil : $0 }
        ZStack(alignment: .top) {
            if covered {
                // the roll and the sheets say it themselves
            } else if let notice = model.notice {
                Toast(text: notice).id(Notices.kind(notice))
            } else if let ready {
                Toast(text: "Contact sheet ready", button: "View", hint: "View the contact sheet", action: {
                    model.sheets.ready = nil
                    showSheet = ReadySheet(url: ready)
                }, flicked: { model.sheets.ready = nil })
                .task(id: ready) {
                    try? await Task.sleep(for: .seconds(12))
                    if !Task.isCancelled { passedOver = ready }
                }
            }
        }
        .padding(.top, 62).padding(.horizontal, Space.l)
        .animation(Motion.glide, value: model.notice)
        .animation(Motion.glide, value: ready)
        .animation(Motion.fade, value: covered)
    }

    /// The shutter, from wherever it was pressed: what's in the way goes at once.
    func shoot() {
        if model.reveal != nil { withAnimation(Motion.fade) { model.reveal = nil } }
        model.capture()
    }

    /// Something of the system's, or another sheet, is in front of the camera.
    static var isPresenting: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.contains { $0.presentedViewController != nil }
    }

    #if DEBUG
    /// "-finder countdown", "exposing", "busy"; "-toast words"; "-word WORDS"; "-ready YES"; "-shape 1:1".
    func debugFinder() async {
        let d = UserDefaults.standard
        if let shape = d.string(forKey: "shape").flatMap(AspectRatio.init(rawValue:)) { model.prefs.aspect = shape }
        switch d.string(forKey: "finder") {
        case "countdown": model.timerSeconds = 10; model.capture()
        case "exposing": model.prefs.shutter = 16; model.capture()
        case "dial": dialOut = true
        default: break
        }
        if d.object(forKey: "lean") != nil { model.level.pose(d.double(forKey: "lean"), 0.2) }
        if d.bool(forKey: "allOn") { model.flash = .on; model.timerSeconds = 10; model.prefs.showGrid = true; model.prefs.panoMode = true }
        if let toast = d.string(forKey: "toast") { model.show(toast.replacingOccurrences(of: "_", with: " ")) }
        if let word = d.string(forKey: "word") { finder.say(word.replacingOccurrences(of: "_", with: " "), for: 60) }
        if d.bool(forKey: "ready"), let any = model.roll.items.first { model.sheets.ready = any.url }
    }
    #endif
}

extension AnyTransition {
    /// Fades out, and stops catching touches the moment it starts to: what's under it can be used at once.
    static var goingAway: AnyTransition { .modifier(active: Going(gone: true), identity: Going(gone: false)) }
}

private struct Going: ViewModifier {
    let gone: Bool
    func body(content: Content) -> some View { content.opacity(gone ? 0 : 1).allowsHitTesting(!gone) }
}

/// Tells when a sheet has been pulled well down from its place.
private struct Pulled: ViewModifier {
    @Binding var going: Bool
    @State private var rest: CGFloat?
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { y in
            if rest == nil || y < rest ?? 0 { rest = y }
            let now = y > (rest ?? 0) + 90
            if now != going { going = now }
        }
    }
}

extension CameraScreen {
    private func uncover() { showLook = false; films.close(); showRoll = false; model.reveal = nil }

    /// Launched by a test or demo script: skip the introduction.
    static var automated: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-demo") || $0.hasPrefix("-open") } && UserDefaults.standard.string(forKey: "open") != "welcome"
        #else
        false
        #endif
    }
}

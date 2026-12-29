import SwiftUI

/// The roll. Opens on the newest photo like the Camera app; swipe sideways between photos, pull one down for the grid.
/// All controls sit in a bottom bar that mirrors the camera's: the centre button (where the shutter is) goes back to shooting.
/// Photos fly between where they live and the whole screen; the grid stays where it was underneath.
struct RollView: View {
    /// What's open while the newest photo is still being developed: its place, before there's a photo in it.
    static let developingID = "developing"
    @Environment(AppModel.self) private var model
    private var still: Bool { Motion.isReduced }
    let openLatest: Bool
    var exit: () -> Void = {}
    @State private var selected: String?
    @State private var didOpen = false
    /// How many times a change to several photos was undone (the grid then takes down what it said about it).
    @State private var undone = 0
    /// The photo flying up to the viewer. The viewer's own copy of it is covered until it's there.
    @State private var arriving: String?
    /// It turns on the way, and fills the screen of a phone held sideways.
    @State private var arrivingTurned = false
    /// The photo has flown home, and the viewer, fading, mustn't show it as well.
    @State private var leavingCopy = false
    @State private var showSheet = false
    @State private var offering = false
    @State private var way = Way()
    /// The grid is kept out of sight while a photo comes up from the camera or goes back to it: it's neither where it came from nor where it's going.
    @State private var hidesGrid: Bool
    /// The viewer has come up, all the way.
    @State private var covered = false

    init(openLatest: Bool, exit: @escaping () -> Void = {}) {
        self.openLatest = openLatest; self.exit = exit
        _hidesGrid = State(initialValue: openLatest)
    }

    /// How the roll leaves: falling away, or fading behind a photo that flies back to the thumbnail. Not watched: it's read as it goes.
    final class Way { var falls = false }

    var body: some View {
        ZStack {
            Theme.body.ignoresSafeArea()
            // It stays under an open photo: pulling the photo away shows the roll where it was left.
            RollGrid(viewing: selected, undone: undone, open: open, exit: leave)
                .ignoresSafeArea(.keyboard)                     // naming a day is an alert: the roll behind it stays still
                .opacity(hidesGrid ? 0 : 1)
                .allowsHitTesting(selected == nil)
                .accessibilityHidden(selected != nil)
            if let id = selected {
                ZStack {
                    // Read afresh, not fixed at `id`: what finishes after a swipe has to see which photo is open by then.
                    PhotoPager(selection: Binding(get: { selected ?? id }, set: { selected = $0 }), close: close, exit: leave, pulling: pulled)
                        .onDisappear { model.flushPhotos() }       // closing the viewer: one Photos update per edited photo
                    if arriving != nil || leavingCopy { ViewerCover(all: arriving != nil && arrivingTurned) }
                }
                .compositingGroup()
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if arriving != nil { arrive(caught: true) } }, including: arriving == nil ? .subviews : .all)
                .transition(OutOfTheWay())
                .zIndex(1)
            }
        }
        .statusBarHidden()
        .overlay(alignment: .top) {
            if selected != nil {
                VStack(spacing: Space.s) {
                    RollToasts(undone: { bases in
                        guard let bases else { undone += 1; return }
                        // In the viewer, back to the photo itself.
                        if selected != nil, let base = bases.first, model.roll.item(id: base) != nil { selected = base }
                    }, edge: .top)
                    if offering, model.sheets.ready != nil {
                        Toast(text: "Contact sheet ready", button: "View", hint: "View the contact sheet") { showSheet = true }
                    }
                }
                .padding(.top, Space.s).padding(.horizontal, Space.l)
            }
        }
        .animation(Motion.quiet, value: model.notice)
        .animation(Motion.quiet, value: model.justDeleted)
        .animation(Motion.quiet, value: model.justChanged)
        .animation(Motion.quiet, value: offering)
        .task(id: model.sheets.ready) {
            // Long enough to take up; on the grid it stays until it's been looked at.
            offering = model.sheets.ready != nil
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { offering = false }
        }
        .sheet(isPresented: $showSheet, onDismiss: { model.sheets.ready = nil }) {
            if let url = model.sheets.ready { ContactSheetView(url: url) }
        }
        .onChange(of: selected, initial: true) { _, now in
            model.frameOpen = now
            if now != nil { model.stage.pages?.viewing.leaving = false }
            if let now { model.sawInRoll(now) }
            if arriving != nil, now != arriving { arrive() }
        }
        .onDisappear {
            model.frameOpen = nil
            if let arriving { model.stage.land(arriving) }
        }
        .onChange(of: model.lastDeveloped) { _, new in
            // The one that was waited for: it comes up in its place.
            if selected == Self.developingID, let new, model.roll.item(id: new.id) != nil { selected = new.id }
        }
        .onChange(of: model.isDeveloping) { _, still in
            // Nothing came of it (the camera has said why).
            if !still, selected == Self.developingID { withAnimation(Motion.fade) { selected = model.roll.items.first?.id } }
        }
        .onChange(of: model.roll.items) { _, items in
            // The photo on screen left the roll (e.g. it was deleted in Photos): back to the grid.
            if let id = selected, id != Self.developingID, !items.contains(where: { $0.id == id }) { withAnimation(Motion.fade) { selected = nil } }
        }
        .onAppear {
            guard !didOpen else { return }
            didOpen = true
            guard openLatest else { return }
            let newest = model.isDeveloping ? Self.developingID : model.roll.items.first?.id
            if newest == nil { hidesGrid = false }
            if let newest { rise(newest, from: model.stage.thumb, corner: Radius.m, turn: PhotoPagesView.held(model)) }
        }
        .onChange(of: model.photoToOpen, initial: true) { _, id in
            guard let id else { return }
            model.photoToOpen = nil
            if model.roll.item(id: id) != nil { didOpen = true; selected = id }
        }
        .task {
            // There, behind the photo, for when it's pulled away. Not by the clock alone: on a busy phone the photo takes longer to cover it.
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled || !hidesGrid || covered && arriving == nil { break }
            }
            hidesGrid = false
        }
        .transition(Leaving(way: way))
    }

    // MARK: photos flying

    private func open(_ id: String) {
        rise(id, from: model.stage.grid?.place(of: id), corner: 0)
    }

    /// Opens a photo: it flies up from where it is to where the viewer shows it. `turn`: how it lies where it is.
    private func rise(_ id: String, from place: CGRect?, corner: CGFloat, turn: CGFloat = 0) {
        let stage = model.stage
        guard !still, let place, place.width > 0, let item = model.roll.item(id: id), let image = atHand(item) else {
            withAnimation(Motion.fade) { selected = id } completion: { covered = true }
            return
        }
        stage.clear(for: id)
        stage.lift(PhotoFlight(id: id, image: image, frame: place, corner: corner, turn: turn))
        let held = PhotoPagesView.held(model), wide = held != 0 && PhotoStage.isWide(image.size)
        arriving = id; arrivingTurned = wide; leavingCopy = false
        withAnimation(Motion.fade) { selected = id } completion: { covered = true }
        Task {
            // The viewer has to be laid out before it's known where that is.
            for _ in 0..<4 where stage.viewer.width == 0 { try? await Task.sleep(for: .milliseconds(8)) }
            await Task.yield()
            guard arriving == id else { return }
            let sharp = Task { await model.roll.thumbnail(for: item, maxPixel: 2400) }
            stage.send(id, to: wide ? PhotoStage.turned(image.size) : PhotoStage.fit(image.size, in: stage.viewer), turn: wide ? held : 0, by: .up, stay: true) {
                Task {
                    // The viewer's own copy is there by now, or nearly.
                    _ = await sharp.value
                    try? await Task.sleep(for: .milliseconds(30))
                    if arriving == id { arrive() }
                }
            }
            if let image = await sharp.value { stage.sharpen(id, image) }
        }
    }

    /// The viewer takes over from the photo in the air: it has landed, or a finger wants it.
    private func arrive(caught: Bool = false) {
        guard let id = arriving else { return }
        arriving = nil
        if caught { model.stage.hurry(id) } else { model.stage.land(id) }
    }

    /// The photo is being pulled off its page: its place on the roll shows behind it, empty for as long as the photo is open.
    private func pulled(_ off: Bool) {
        if off { hidesGrid = false }
        if off, let id = selected { model.stage.grid?.bring(id) }
    }

    /// Back to the grid. `thrown`: the photo as it was let go of, when it was pulled away; without one it starts from where the viewer shows it.
    private func close(_ thrown: PhotoFlight?) {
        guard let id = selected else { return }
        let stage = model.stage
        let image = thrown?.image ?? model.roll.item(id: id).flatMap(atHand), held = (thrown?.lifted ?? 0) > 0
        arriving = nil
        hidesGrid = false
        // The photo is what goes home: its controls are gone before the roll can be seen through them.
        if let viewing = stage.pages?.viewing { withAnimation(Motion.swapOut) { viewing.leaving = true } }
        // With Reduce Motion it fades, unless a finger was already carrying it.
        guard !still || held, let image, let place = stage.grid?.bring(id) else {
            if let thrown { stage.lift(thrown) }
            stage.land(id)
            withAnimation(Motion.fade) { selected = nil }
            return
        }
        stage.lift(thrown ?? PhotoFlight(id: id, image: image, frame: PhotoStage.fit(image.size, in: stage.viewer)))
        if thrown == nil { leavingCopy = true }
        // The next moment, so that the viewer's copy is covered before the viewer starts to fade.
        DispatchQueue.main.async {
            withAnimation(Motion.fade) { selected = nil }
        }
        Feedback.land(in: stage.send(id, to: place, by: held ? .dropped : .back, onRoll: true))
    }

    /// Back to the camera, which can be used at once. The newest photo returns to the thumbnail; otherwise the roll falls away.
    private func leave() {
        let stage = model.stage
        if !still, let id = selected, id == model.roll.items.first?.id, stage.thumb.width > 0, let item = model.roll.item(id: id), let image = atHand(item) {
            stage.lift(PhotoFlight(id: id, image: image, frame: PhotoStage.fit(image.size, in: stage.viewer)))
            let there = stage.send(id, to: stage.thumb, corner: Radius.m, turn: PhotoPagesView.held(model), by: .back)
            Feedback.land(in: there); stage.catches(in: there)
            arriving = nil
            way.falls = false
            hidesGrid = true; covered = false
            withAnimation(Motion.swapOut) { stage.pages?.viewing.leaving = true }
            withAnimation(Motion.fade) { exit() }
        } else {
            way.falls = !still
            withAnimation(still ? Motion.fade : .spring(duration: 0.4, bounce: 0)) { exit() }
        }
    }

    /// The sharpest picture of a photo there is without waiting.
    private func atHand(_ item: RollItem) -> UIImage? {
        [2400, 1000, PrintPictures.grid, 400, 200].lazy.compactMap { model.roll.pictures.now(item, $0) }.first
    }
}

/// It fades, and is out of the way of fingers from the moment it starts to: what's under it takes the next tap.
struct OutOfTheWay: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.opacity(phase.isIdentity ? 1 : 0).allowsHitTesting(phase != .didDisappear)
    }
}

/// Hides the viewer's copy of a photo while the photo itself is in the air. The colour of the viewer's page (`PhotoPager`), so that nobody sees it.
private struct ViewerCover: View {
    @Environment(AppModel.self) private var model
    /// The photo is to fill the screen.
    let all: Bool
    var body: some View {
        GeometryReader { g in
            let room = model.stage.viewer, me = g.frame(in: .global)
            if all { Color.black } else if room.width > 0 { Theme.surround.frame(width: room.width, height: room.height).position(x: room.midX - me.minX, y: room.midY - me.minY) }
            else { Theme.surround }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// How the roll comes and goes over the camera.
private struct Leaving: Transition {
    let way: RollView.Way
    func body(content: Content, phase: TransitionPhase) -> some View {
        let falls = phase == .didDisappear && way.falls
        content
            .opacity(phase.isIdentity || falls ? 1 : 0)
            .visualEffect { v, g in v.offset(y: falls ? g.size.height + 120 : 0) }
            .allowsHitTesting(phase != .didDisappear)
    }
}

// MARK: - Bottom bar (mirrors the camera's control deck)

struct RollBottomBar<Leading: View, Trailing: View>: View {
    /// The middle button says that something is finished, instead of going back to the camera.
    var done = false
    @ViewBuilder var leading: Leading
    var center: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            // Stacks, so that a side with nothing on it still takes its half: the middle button never moves.
            HStack(spacing: 0) { leading }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: center) {
                BackToCameraFace(done: done).accessibilityRemoveTraits(.isSelected)          // the system calls a tick that
            }
            .buttonStyle(.press(.key))
            .accessibilityLabel(done ? "Done" : "Back to camera")
            HStack(spacing: 0) { trailing }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 84)
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

struct ShownLarge: ViewModifier {
    let title: String?, symbol: String
    func body(content: Content) -> some View {
        if let title { content.accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) } } else { content }
    }
}

struct RoundIcon: View {
    let systemName: String
    var tint: Color = Theme.label
    /// Written underneath, where there's room for it.
    var title: String?
    /// Photos pass under it: it's glass, and in its `GlassGroup` it's this piece of it.
    var glass: Piece?

    struct Piece { let id: String, space: Namespace.ID }

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let glass {
                    // Glass turns light over a light photo, and what's on it turns dark.
                    symbol.foregroundStyle(tint == Theme.label ? .primary : .secondary).floating(in: Circle()).samePiece(glass.id, in: glass.space)
                } else {
                    symbol.foregroundStyle(tint).background(Circle().fill(Theme.panel.shadow(Theme.rim)))
                }
            }
            .accessibilityRemoveTraits(.isSelected)         // what the system calls anything with a tick in it
            if let title { Text(title).contentTransition(.opacity).font(Theme.small).foregroundStyle(glass != nil ? Theme.label : tint == Theme.label ? Theme.soft : tint).lineLimit(1).fixedSize() }
        }
        .deckType()
        .contentShape(Rectangle())
        // Side by side there's no room for larger names: held, it's shown large in the middle of the screen, as in the iPhone's own bars.
        .modifier(ShownLarge(title: title, symbol: systemName))
    }

    private var symbol: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 52, height: 52)
    }
}

extension Theme {
    /// The light along the top edge of a piece that stands out of the body.
    static let rim = ShadowStyle.inner(color: cream.opacity(0.16), radius: 0.5, y: 1)
}

import SwiftUI

/// Where the page with your photo on every film is: down in the row of films it comes out of, up, or somewhere between under a finger. The films' boxes
/// leave the row with it and become its pictures.
@MainActor @Observable
final class FilmsLift {
    /// It's up, or on its way there.
    private(set) var isOpen = false
    /// It has arrived. The camera rests behind it.
    private(set) var isUp = false
    /// There's something of it to see.
    private(set) var isOut = false
    /// The page is made before it's wanted, out of sight, so that it starts with the finger. A new one each time, as if it had been closed.
    private(set) var isReady = false
    private(set) var page = 0
    /// 0: in the row. 1: up. A little past 1 under a finger that goes on pulling.
    private(set) var lift = 0.0
    /// Pulled well down from its place: the camera can start waking up behind it.
    private(set) var isGoing = false
    /// The boxes are in the air: neither in the row nor on the page.
    private(set) var flying = false
    /// The page's heading, and the words under the films, are there.
    private(set) var heading = false
    private(set) var words = false
    /// A finger has it. What follows a finger does so also with Reduce Motion.
    private(set) var byHand = false
    /// Counts the times the boxes came home.
    private(set) var homes = 0
    /// How far it goes, in points.
    @ObservationIgnored var travel: CGFloat = 400
    /// The film that's on.
    @ObservationIgnored var on: () -> String = { FilmStock.physicalGold.id }
    @ObservationIgnored let board = FilmsBoard()
    @ObservationIgnored private var held = false
    /// Which way it was sent last: what was to happen at the end of an earlier one doesn't.
    @ObservationIgnored private var trip = 0

    /// The way it was last sent on, to know where it's seen to be when it's caught.
    @ObservationIgnored private var sent: (from: Double, to: Double, at: Double, spring: Spring)?

    func prepare() { isReady = true }

    /// How far up it's seen to be just now.
    var seen: Double {
        guard !held, let s = sent else { return lift }
        return s.spring.value(fromValue: s.from, toValue: s.to, initialVelocity: 0, time: CACurrentMediaTime() - s.at)
    }

    private func send(to place: Double, _ spring: Spring) {
        sent = (seen, place, CACurrentMediaTime(), spring)
        withAnimation(.spring(spring)) { lift = place }
    }

    func open() {
        guard !isOpen || held else { return }
        let thrown = held, fresh = !isOut
        held = false
        isOut = true; isOpen = true; isGoing = false
        trip += 1
        // Drawn down in the row first, so that it comes from there.
        if fresh { byHand = false; Task { if isOpen, !held { rise(thrown: false) } } } else { rise(thrown: thrown) }
    }

    private func rise(thrown: Bool) {
        let mine = trip
        let flies = takeOff(up: false)
        if flies { board.fly(up: true, on: on(), thrown: thrown) }
        if Motion.isReduced, !thrown { sent = nil; withAnimation(.easeInOut(duration: 0.22)) { lift = 1 } }
        else { send(to: 1, Motion.isReduced ? Spring(duration: 0.30, bounce: 0) : Spring(duration: 0.40, bounce: 0.12)) }
        guard flies else { heading = true; words = true; later(0.2, mine) { self.isUp = true }; return }
        later(thrown ? 0 : 0.16, mine) { self.heading = true }
        later(thrown ? 0.12 : 0.30, mine) { self.words = true }
        if !thrown { later(0.32, mine) { Feedback.land() } }
        later(FilmsBoard.up, mine) { self.isUp = true; self.touchDown() }
    }

    func close() {
        guard isOut else { return }
        held = false; isOpen = false; isUp = false
        trip += 1
        let mine = trip, flies = takeOff(up: true)
        if flies { heading = false; words = false; board.fly(up: false, on: on(), thrown: true) }
        if Motion.isReduced, !byHand { sent = nil; withAnimation(.easeInOut(duration: 0.18)) { lift = 0 } }
        else { send(to: 0, Motion.isReduced ? Spring(duration: 0.30, bounce: 0) : FilmsBoard.home) }
        later(Motion.isReduced && !byHand ? 0.19 : FilmsBoard.down, mine) {
            self.isOut = false; self.isGoing = false; self.byHand = false; self.heading = false; self.words = false
            if flies { self.homes += 1; Feedback.land(); self.touchDown() }
            // A fresh page for the next time, once this one is well out of sight.
            self.later(0.3, mine) { self.board.cards = [:]; self.page += 1 }
        }
    }

    /// The boxes leave the row, or the pictures the page. Says whether they fly at all.
    private func takeOff(up: Bool) -> Bool {
        if flying { return true }
        guard !Motion.isReduced, board.canFly else { return false }
        board.begin(on: on(), up: up)
        flying = true
        return true
    }

    /// What they are now is drawn there first; then the ones that flew are taken away.
    private func touchDown() {
        flying = false
        let mine = trip
        later(0.05, mine) { self.board.end() }
    }

    private func later(_ seconds: Double, _ mine: Int, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if self.trip == mine { work() } }
    }

    /// Under the finger, `up` points above the row.
    func drag(to up: CGFloat) {
        if !held {
            trip += 1; held = true; sent = nil; byHand = true; isUp = isUp && isOpen
            if flying { board.catchThem() } else if !takeOff(up: isOpen) { heading = true; words = true }
        }
        isOut = true
        lift = Self.place(up, travel: travel)
        if flying {
            if heading != (lift > 0.70) { heading.toggle() }
            if words != (lift > 0.86) { words.toggle() }
        }
        let going = isOpen && lift < 0.85
        if going != isGoing { isGoing = going }
    }

    /// The boxes go where the page is, in the same frame as the page.
    fileprivate func follow(_ lift: Double) {
        if held, flying { board.follow(min(lift, 1), over: max(0, lift - 1) * travel, on: on()) }
    }

    /// Let go of, moving up at so many points a second: it goes on to where it was thrown.
    func release(at up: CGFloat, speed: CGFloat) {
        guard held else { return }
        if Self.opens(from: up, speed: speed, travel: travel, wasOpen: isOpen) {
            if !isOpen { Feedback.lift() }
            open()
        } else { if isOpen, !flying { Feedback.land() }; close() }
    }

    /// The system took the touch away.
    func drop() { if held { if isOpen { open() } else { close() } } }

    static func place(_ up: CGFloat, travel: CGFloat) -> Double {
        guard travel > 0 else { return 1 }
        return up > travel ? 1 + Double(Motion.rubber(up - travel, limit: 24) / travel) : max(0, Double(up / travel))
    }

    /// A fifth of the way is enough to go on in the direction it was going.
    static func opens(from up: CGFloat, speed: CGFloat, travel: CGFloat, wasOpen: Bool) -> Bool {
        up + Motion.coast(speed) * 2 > travel * (wasOpen ? 0.8 : 0.2)
    }
}

/// The page itself, over the camera. It follows the finger up from the films and down again.
struct FilmsDrawer: View {
    @Environment(AppModel.self) private var model
    let films: FilmsLift
    /// The top of the row it comes out of, on the screen.
    let row: CGFloat

    @State private var atTop = true
    @State private var busy = false
    /// How far the finger had gone when it took hold of the page. Nil: it hasn't.
    @State private var grabbed: CGFloat?
    /// Where the page was then, above the row.
    @State private var base: CGFloat = 0
    /// This touch is for scrolling.
    @State private var scrolls = false
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { geo in
            let top = geo.safeAreaInsets.top > 24 ? 6.0 : 14.0
            let travel = max(120, row - geo.frame(in: .global).minY - top)
            ZStack(alignment: .top) {
                Shade(films: films).ignoresSafeArea()
                FilmPicker(current: model.prefs.film.id, close: films.close, atTop: { atTop = $0 }, holding: { busy = $0 }, waiting: !mayPrint, inSight: films.isOut,
                           board: films.board, empty: films.flying, heading: films.heading, words: films.words) { model.prefs.selectedStockID = $0 }
                    .id(films.page)
                    .scrollDisabled(grabbed != nil)
                    .toasts()
                    .overlay(alignment: .top) {
                        Capsule().fill(Theme.dim).frame(width: 36, height: 5).padding(.top, 6).accessibilityHidden(true)
                    }
                    .background { Theme.sheet.ignoresSafeArea(edges: .bottom) }
                    .overlay(alignment: .top) { SheetEdge() }
                    .clipShape(Page())
                    .contentShape(Rectangle())
                    .simultaneousGesture(pull(travel))
                    .padding(.top, top)
                    .modifier(Lifted(films: films, travel: travel))
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(films.isOut ? .isModal : [])
                    .accessibilityAction(.escape) { films.close() }
            }
            .onChange(of: travel, initial: true) { films.travel = travel }
            .onChange(of: CGPoint(x: geo.frame(in: .global).minX, y: geo.frame(in: .global).minY + top), initial: true) { films.board.corner = $1 }
            .overlay { Boxes(films: films).ignoresSafeArea().allowsHitTesting(false) }
        }
        .onChange(of: films.page) { atTop = true; busy = false; grabbed = nil; scrolls = false }
        .allowsHitTesting(films.isOut)
        .accessibilityHidden(!films.isOut)
        .onChange(of: touching) { if !touching, grabbed != nil { grabbed = nil; films.drop() } }
    }

    /// Printing five films keeps the phone busy: never while the page is moving, nor while the camera has something to do. Otherwise ahead of time, so
    /// that they're there when it's opened.
    private var mayPrint: Bool { films.isUp || !films.isOut && model.isActive && !model.viewfinderCovered && model.exposing == nil && model.stillToCome == 0 }

    /// Down by its heading, or from the top of the films.
    private func pull(_ travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($touching) { _, on, _ in on = true }
            .onChanged { g in
                guard !busy, !scrolls else { return }
                let down = g.translation.height
                if grabbed == nil {
                    guard down > 0, down > abs(g.translation.width), atTop else { scrolls = true; return }
                    grabbed = down
                    // On its way up or down it's caught where it is.
                    base = films.seen * travel
                }
                films.drag(to: base - (down - (grabbed ?? 0)))
            }
            .onEnded { g in
                scrolls = false
                guard let from = grabbed else { return }
                grabbed = nil
                films.release(at: base - (g.translation.height - from), speed: -g.velocity.height)
            }
    }

    /// Round at the top, and on past the bottom of the screen.
    private struct Page: Shape {
        func path(in rect: CGRect) -> Path {
            UnevenRoundedRectangle(topLeadingRadius: Radius.sheet, topTrailingRadius: Radius.sheet, style: .continuous)
                .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 900))
        }
    }

    /// The camera goes into the shade as the page comes up. Touching it there puts the page away.
    private struct Shade: View {
        let films: FilmsLift
        var body: some View {
            Color.black.modifier(Dim(lift: films.lift, still: Motion.isReduced && !films.byHand)).contentShape(Rectangle())
                .onTapGesture { if films.isUp { films.close() } }.accessibilityHidden(true)
        }
    }
}

/// How dark the camera is behind the page. If the page fades in where it is, the camera is out of the way first: two pictures through each other are a mess.
private struct Dim: ViewModifier, Animatable {
    var lift: Double
    let still: Bool
    var animatableData: Double { get { lift } set { lift = newValue } }
    func body(content: Content) -> some View { content.opacity(still ? 0.88 * min(1, max(0, lift / 0.4)) : 0.55 * min(1, max(0, lift))) }
}

/// The boxes in the air. Under a finger they're moved by the page's own update, so that neither runs ahead of the other.
private struct Boxes: View {
    let films: FilmsLift
    var body: some View { Board(films: films, lift: films.lift) }
    private struct Board: UIViewRepresentable {
        let films: FilmsLift
        let lift: Double
        func makeUIView(context: Context) -> FilmsBoard { films.board }
        func updateUIView(_ v: FilmsBoard, context: Context) { films.follow(lift) }
    }
}

/// Only this follows the finger; the page isn't made again for every step.
private struct Lifted: ViewModifier {
    let films: FilmsLift
    let travel: CGFloat
    func body(content: Content) -> some View { content.modifier(Place(lift: films.lift, travel: travel, still: Motion.isReduced && !films.byHand)).opacity(films.isOut ? 1 : 0) }

    private struct Place: ViewModifier, Animatable {
        var lift: Double
        let travel: CGFloat, still: Bool
        var animatableData: Double { get { lift } set { lift = newValue } }
        func body(content: Content) -> some View {
            // It comes out of the films, so it's there before it has gone far.
            content.opacity(still ? min(1, max(0, (lift - 0.4) / 0.6)) : min(1, max(0, lift * travel / 18)))
                .offset(y: still ? (lift == 0 ? travel : 12 * (1 - lift)) : travel * (1 - lift))
        }
    }
}

extension View {
    /// Hears whether what this scrolls is at its top.
    @ViewBuilder func whenAtTop(_ heard: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 1 } action: { heard($1) }
        } else { self }
    }
}

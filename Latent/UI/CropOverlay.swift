import SwiftUI

/// Where the photo lies behind the frame on screen. The frame stays where the print is; the negative is moved, brought closer and turned under it.
struct CropPlan: Equatable {
    /// The whole print with its border, fitted in the view; the part of it that's photo; and all of the negative at that size, before it's turned about its middle.
    var print = CGRect.zero, window = CGRect.zero, photo = CGRect.zero
    /// Degrees clockwise.
    var angle = 0.0
    private var negative = CGSize.zero, aspect: AspectRatio?, crop = FreeCrop()
    /// Points for each of the negative's pixels.
    private var k: CGFloat = 1

    init(in area: CGSize, negative: CGSize, aspect: AspectRatio?, crop: FreeCrop, border: FrameStyle) {
        guard area.width > 0, area.height > 0, negative.width > 0, negative.height > 0 else { return }
        self.negative = negative; self.aspect = aspect; self.crop = crop
        let g = CropGeometry(negative: negative, aspect: aspect, crop: crop), cut = g.seenSize
        // A crop that's only slid is rounded to whole pixels a little differently, and a square one's border goes by that.
        let slid = crop == FreeCrop(x: crop.x, y: crop.x)
        let edge = Self.margins(border, of: slid ? FilmPipeline.cropRect(CGRect(origin: .zero, size: negative), to: aspect, shift: crop.x).size : cut)
        let whole = CGSize(width: cut.width + edge.leading + edge.trailing, height: cut.height + edge.top + edge.bottom)
        k = min(area.width / whole.width, area.height / whole.height)
        print = CGRect(x: (area.width - whole.width * k) / 2, y: (area.height - whole.height * k) / 2, width: whole.width * k, height: whole.height * k)
        window = CGRect(x: print.minX + edge.leading * k, y: print.minY + edge.top * k, width: cut.width * k, height: cut.height * k)
        angle = crop.tilt + Double(crop.turns * 90)
        photo = lies(centre: g.centre, k)
    }

    private func lies(centre: CGPoint, _ k: CGFloat) -> CGRect {
        let off = centre.turned(angle), size = CGSize(width: negative.width * k, height: negative.height * k)
        return CGRect(x: window.midX - off.x * k - size.width / 2, y: window.midY - off.y * k - size.height / 2, width: size.width, height: size.height)
    }

    /// What `Finisher` puts round a photo of this size.
    static func margins(_ border: FrameStyle, of photo: CGSize) -> EdgeInsets {
        let short = min(photo.width, photo.height), mm = short / 24
        switch border {
        case .none: return EdgeInsets()
        case .white, .black: return EdgeInsets(top: short * 0.045, leading: short * 0.045, bottom: short * 0.135, trailing: short * 0.045)
        case .film:
            let along = 3.7 * mm, across = 6.5 * mm
            return photo.height > photo.width ? EdgeInsets(top: along, leading: across, bottom: along, trailing: across)
                : EdgeInsets(top: across, leading: along, bottom: across, trailing: along)
        }
    }

    // MARK: in someone's fingers

    /// The crop as fingers have it: the frame's middle on the negative, in its pixels from its own, and how close. It may be further than there is room for.
    struct Hold: Equatable {
        var centre: CGPoint, zoom: Double
    }

    /// What's under the frame when the photo lies like this, which may be half-way to where it was going.
    func hold(_ photo: CGRect) -> Hold {
        let now = photo.width / negative.width, off = CGPoint(x: window.midX - photo.midX, y: window.midY - photo.midY).turned(-angle)
        return Hold(centre: CGPoint(x: off.x / now, y: off.y / now), zoom: crop.zoom * Double(now / k))
    }

    private func scale(_ zoom: Double) -> CGFloat { k * CGFloat(zoom / crop.zoom) }
    private func room(_ zoom: Double) -> CGSize {
        var c = crop; c.zoom = zoom.clamped(1, FreeCrop.closest)
        return CropGeometry(negative: negative, aspect: aspect, crop: c).room
    }

    /// Moved with a finger, by so much on the screen.
    func moved(_ h: Hold, by d: CGSize) -> Hold {
        let k = scale(h.zoom), by = CGPoint(x: d.width / k, y: d.height / k).turned(-angle)
        return Hold(centre: CGPoint(x: h.centre.x - by.x, y: h.centre.y - by.y), zoom: h.zoom)
    }

    /// Brought closer: what's between the fingers stays between them.
    func pinched(_ h: Hold, by s: Double, at p: CGPoint) -> Hold {
        let zoom = (h.zoom * s).clamped(0.25, FreeCrop.closest * 3), was = scale(h.zoom), now = scale(zoom)
        let to = CGPoint(x: p.x - window.midX, y: p.y - window.midY).turned(-angle)
        return Hold(centre: CGPoint(x: h.centre.x + to.x / was - to.x / now, y: h.centre.y + to.y / was - to.y / now), zoom: zoom)
    }

    /// Where it's shown: it catches in the middle, and gives past its ends.
    func shown(_ h: Hold) -> CropPlan {
        var p = self
        let near = h.zoom < 1 ? pow(h.zoom, 0.35) : h.zoom > FreeCrop.closest ? FreeCrop.closest * pow(h.zoom / FreeCrop.closest, 0.35) : h.zoom
        let k = scale(near), room = room(near)
        func give(_ v: CGFloat, _ room: CGFloat) -> CGFloat {
            if abs(v) * k < 4 { return 0 }
            let end = v.clamped(-room, room)
            return end + Motion.rubber((v - end) * k, limit: 48) / k
        }
        p.photo = lies(centre: CGPoint(x: give(h.centre.x, room.width), y: give(h.centre.y, room.height)), k)
        return p
    }

    /// Past an end, or as close as it goes: it's felt on the way there.
    func isPast(_ h: Hold) -> Bool {
        let room = room(h.zoom)
        return h.zoom < 0.999 || h.zoom > FreeCrop.closest || abs(h.centre.x) > room.width + 0.5 && room.width > 0 || abs(h.centre.y) > room.height + 0.5 && room.height > 0
    }
    /// Which way it lies in the middle, where there's somewhere else to be.
    func isCentred(_ h: Hold) -> (across: Bool, down: Bool) {
        let k = scale(h.zoom), room = room(h.zoom)
        return (room.width > 1 && abs(h.centre.x) * k < 4, room.height > 1 && abs(h.centre.y) * k < 4)
    }

    /// The crop it comes to rest at when it's let go, moving this fast.
    func landed(_ h: Hold, velocity v: CGPoint = .zero) -> FreeCrop {
        var c = crop
        c.zoom = h.zoom < 1.03 ? 1 : min(h.zoom, FreeCrop.closest)
        let k = scale(c.zoom), on = moved(Hold(centre: h.centre, zoom: c.zoom), by: CGSize(width: Motion.coast(v.x), height: Motion.coast(v.y))).centre
        let room = room(c.zoom)
        func settle(_ v: CGFloat, _ room: CGFloat) -> CGFloat { abs(v) * k < min(8, room * k / 4) ? 0 : v }
        return c.placed(at: CGPoint(x: settle(on.x, room.width), y: settle(on.y, room.height)), on: negative, aspect: aspect).tidied
    }

    /// Whether a finger can move it across the screen, and down.
    var free: (across: Bool, down: Bool) {
        let r = room(crop.zoom), a = r.width * k >= 1, d = r.height * k >= 1
        return crop.turns % 2 == 0 ? (a, d) : (d, a)
    }
}

/// Laid over the open photo while the Crop tool is out: the whole negative, with the frame on it, to be dragged and pinched. It covers exactly the area the photo is fitted in.
struct CropOverlay: View {
    @Environment(AppModel.self) private var model
    private var still: Bool { Motion.isReduced }
    @Environment(\.colorSchemeContrast) private var contrast
    let item: RollItem
    @Binding var edit: FrameEdit
    let negativeSize: CGSize?
    let apply: () -> Void
    /// The pager's own quick picture: with it, a new crop shows its border before it's developed.
    var preview: EditPreview?
    /// Zoomed in, the frame isn't on screen to be moved.
    var zoomed = false

    @State private var whole = EditPreview()
    /// The photo in someone's fingers.
    @State private var held: CropPlan.Hold?
    /// It's being made level.
    @State private var levelling = false
    @State private var seen = Seen()
    /// What the print underneath shows.
    @State private var printed: Framing?
    /// The crop that has come to rest: a quick picture doesn't take over while it's on its way.
    @State private var settled: Framing?
    /// They've moved one before; and what they can do is written on this one.
    @AppStorage("cropPinched") private var knowsHow = false
    @State private var telling = false

    /// Where the picture is drawn right now, also half-way through a movement, so that it can be caught there.
    fileprivate final class Seen { var photo: CGRect?, angle = 0.0; fileprivate var level: Levelling? }

    private struct Framing: Equatable {
        let aspect: AspectRatio?, crop: FreeCrop, border: FrameStyle
        init(_ e: FrameEdit) { aspect = e.aspect; crop = e.framing.tidied; border = e.border }
    }
    private struct Looks: Equatable { let edit: FrameEdit, item: RollItem }

    /// All of the negative, as the tools have it, without what's added to a print's edges.
    private var uncut: FrameEdit {
        var e = edit
        e.aspect = nil; e.framing = FreeCrop(); e.border = .none; e.dateStamp = false; e.leak = 0; e.dust = false
        return e
    }
    /// The quick picture, if it's of this crop.
    private var quick: UIImage? {
        guard let preview, preview.frame == item.id, let shown = preview.edit, Framing(shown) == Framing(edit) else { return nil }
        return preview.image
    }

    var body: some View {
        GeometryReader { geo in
            if let negativeSize, !zoomed {
                let plan = CropPlan(in: geo.size, negative: negativeSize, aspect: edit.aspect, crop: edit.framing, border: edit.border)
                let shown = held.map(plan.shown) ?? plan
                let picture = whole.frame == item.id ? whole.image : nil
                let covering = held != nil || levelling || (printed != nil && printed != Framing(edit) && (quick == nil || settled != Framing(edit)))
                ZStack(alignment: .topLeading) {
                    if let picture {
                        CropCanvas(photo: shown.photo, window: shown.window, print: shown.print, angle: nearest(plan.angle), picture: picture, quick: quick, covering: covering,
                                   bordered: edit.border != .none, held: held != nil || levelling, level: levelling, plain: contrast == .increased,
                                   seen: { seen.photo = $0 })
                            .transition(.opacity)
                    }
                    if levelling { degrees(plan) }
                    if telling, picture != nil, held == nil, !levelling { hint(plan) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                .allowsHitTesting(false)
                .animation(still ? Motion.fade : levelling ? Self.level : Motion.quiet, value: Framing(edit))
                .animation(Motion.fade, value: picture == nil)
                .animation(Motion.fade, value: telling)
                .overlay { if picture != nil { CropHands(free: plan.free, area: plan.window) { moved($0, plan) } } }
                .overlay(alignment: .topLeading) { spoken(plan) }
            }
        }
        .task(id: item) {
            // The page shows a new print once it's loaded; until then the overlay's own picture stands in for it.
            let now = Framing(FrameEdit(stockID: item.stockID, recipe: model.roll.recipe(for: item), blur: 0))
            if printed != nil { _ = await model.roll.thumbnail(for: item, maxPixel: 2400) }
            if !Task.isCancelled { printed = now }
        }
        .task(id: Looks(edit: uncut, item: item)) {
            if whole.frame != item.id { try? await Task.sleep(for: .milliseconds(200)) }        // not while flicking through the roll
            guard !Task.isCancelled else { return }
            let recipe = model.roll.recipe(for: item)
            guard let film = uncut.film(for: item, recipe: recipe) else { return }
            whole.show(uncut, of: item, recipe: recipe, stock: film)
        }
        .task(id: Framing(edit)) {
            let now = Framing(edit)
            try? await Task.sleep(for: .milliseconds(320))
            if !Task.isCancelled { settled = now }
        }
        .task {
            guard !knowsHow else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            telling = true
            try? await Task.sleep(for: .seconds(3.5))
            telling = false
        }
        .task(id: Levelling(photo: item.id, tilt: edit.framing.tilt)) {
            // For as long as the wheel turns, and a moment longer.
            guard seen.level?.photo == item.id, seen.level?.tilt != edit.framing.tilt else { seen.level = Levelling(photo: item.id, tilt: edit.framing.tilt); levelling = false; return }
            seen.level = Levelling(photo: item.id, tilt: edit.framing.tilt)
            levelling = true
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { withAnimation(Motion.fade) { levelling = false } }
        }
        .onChange(of: item.id) { whole.clear(); held = nil; printed = nil }
        .onDisappear { whole.clear() }
    }

    fileprivate struct Levelling: Equatable { let photo: String, tilt: Double }
    /// It follows the wheel closely.
    private static let level = Animation.easeOut(duration: 0.08)

    /// The same way up, by the shortest way from how it's shown: three quarters round and one more is a quarter on, not three back.
    private func nearest(_ angle: Double) -> Double {
        seen.angle = angle + 360 * ((seen.angle - angle) / 360).rounded()
        return seen.angle
    }

    // MARK: moving it

    private func moved(_ what: CropHands.Move, _ plan: CropPlan) {
        switch what {
        case .began:
            held = plan.hold(seen.photo ?? plan.photo)
            telling = false
            Feedback.lift()
        case .by(let d): feel(plan, held.map { plan.moved($0, by: d) })
        case .closer(let s, let at): feel(plan, held.map { plan.pinched($0, by: s, at: at) })
        case .ended(let velocity):
            guard let last = held else { return }
            let crop = plan.landed(last, velocity: velocity), moved = crop != edit.framing.tidied
            withAnimation(still ? Motion.fade : Motion.glide) {
                held = nil
                if moved { edit.framing = crop }
            }
            knowsHow = true
            if moved { apply() }
        }
    }

    private func feel(_ plan: CropPlan, _ now: CropPlan.Hold?) {
        if let old = held, let now {
            let was = plan.isCentred(old), its = plan.isCentred(now)
            if its.across && !was.across || its.down && !was.down { Feedback.click(.rest) }
            if plan.isPast(now), !plan.isPast(old) { Feedback.stop() }
        }
        held = now
    }

    private func set(_ change: (inout FreeCrop) -> Void) {
        guard let negativeSize else { return }
        let new = edit.framing.keepingPlace(on: negativeSize, from: edit.aspect, to: edit.aspect, change).tidied
        guard new != edit.framing.tidied else { Feedback.stop(); return }
        withAnimation(Motion.glide) { edit.framing = new }
        apply()
    }

    private func hint(_ plan: CropPlan) -> some View {
        Label("Pinch and drag the photo", systemImage: "hand.pinch")
            .font(Theme.button).foregroundStyle(.primary)
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            .floating()
            .fixedSize()
            .deckType()
            .position(x: plan.window.midX, y: plan.window.midY)
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    /// How far it's tilted, on the photo: the wheel has no room for tenths.
    private func degrees(_ plan: CropPlan) -> some View {
        Text(TiltDial.label(edit.framing.tilt)).font(Theme.value).foregroundStyle(edit.framing.tilt == 0 ? Theme.label : Theme.caramel)
            .contentTransition(.identity)
            .padding(.horizontal, Space.m).padding(.vertical, 6)
            .floating()
            .fixedSize()
            .deckType()
            .position(x: plan.window.midX, y: plan.window.maxY - 28)
            .animation(nil, value: Framing(edit))
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    private func spoken(_ plan: CropPlan) -> some View {
        Color.clear
            .frame(width: plan.window.width, height: plan.window.height)
            .offset(x: plan.window.minX, y: plan.window.minY)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Crop")
            .accessibilityValue(Self.place(edit.framing))
            .accessibilityHint("Swipe up or down to crop closer or less close")
            .accessibilityAdjustableAction { way in set { $0.zoom = ($0.zoom * (way == .increment ? 1.25 : 0.8)).clamped(1, FreeCrop.closest) } }
            .accessibilityActions {
                // As it's seen, whichever way it's been turned.
                if plan.free.across { Button("Show more of the left") { shift(-1, 0) }; Button("Show more of the right") { shift(1, 0) } }
                if plan.free.down { Button("Show more of the top") { shift(0, -1) }; Button("Show more of the bottom") { shift(0, 1) } }
                Button("Centre") { edit.framing.x = 0; edit.framing.y = 0; apply() }
            }
    }

    private func shift(_ across: Double, _ down: Double) {
        let by = CGPoint(x: across, y: down).turned(Double(-90 * edit.framing.turns)), old = edit.framing
        var c = old
        c.x = ((c.x + by.x * 0.25) * 100).rounded().clamped(-100, 100) / 100; c.y = ((c.y - by.y * 0.25) * 100).rounded().clamped(-100, 100) / 100
        guard c != old else { Feedback.stop(); return }
        withAnimation(Motion.glide) { edit.framing = c }
        apply()
    }

    /// "2 times closer, 30% towards the left"
    static func place(_ c: FreeCrop) -> String {
        let seen = CGPoint(x: c.x, y: -c.y).turned(Double(90 * c.turns))
        func side(_ v: Double, _ less: String, _ more: String) -> String? {
            guard abs(v) >= 0.01 else { return nil }
            return abs(v) > 0.99 ? "at the \(v > 0 ? more : less)" : "\(Int((abs(v) * 100).rounded()))% towards the \(v > 0 ? more : less)"
        }
        let places = [side(seen.x, "left", "right"), side(seen.y, "top", "bottom")].compactMap(\.self)
        let close = c.zoom > 1.01 ? ["\(c.zoom.formatted(.number.precision(.fractionLength(0...1)))) times closer"] : []
        let all = (close + (places.isEmpty ? ["centred"] : places)).joined(separator: ", ")
        return all.prefix(1).uppercased() + all.dropFirst()
    }
}

/// The drawing: the negative, dim outside the frame, with the print's part of it bright while it moves. At rest the frame is a hole: the print itself shows.
private struct CropCanvas: View, Animatable {
    var photo: CGRect, window: CGRect, print: CGRect, angle: Double
    let picture: UIImage
    let quick: UIImage?
    let covering, bordered, held, level: Bool
    /// Clear outlines, for Increase Contrast.
    let plain: Bool
    let seen: (CGRect) -> Void

    var animatableData: AnimatablePair<AnimatablePair<CGRect.AnimatableData, Double>, AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData>> {
        get { AnimatablePair(AnimatablePair(photo.animatableData, angle), AnimatablePair(window.animatableData, print.animatableData)) }
        set { photo.animatableData = newValue.first.first; angle = newValue.first.second; window.animatableData = newValue.second.first; print.animatableData = newValue.second.second }
    }

    var body: some View {
        let _ = seen(photo)
        ZStack(alignment: .topLeading) {
            // Under a border there's nothing to see round the photo until it's moved.
            Theme.surround.opacity(covering || quick != nil ? 1 : 0)                        // the old crop is still on the page until the quick picture goes
            // All there at once, under what fades off it: two halves of a fade would let the old print through.
            if let quick, !covering { Image(uiImage: quick).resizable().frame(width: print.width, height: print.height).offset(x: print.minX, y: print.minY).transition(.identity) }
            negative.opacity(covering ? (held ? 0.4 : 0.26) : bordered ? 0 : 0.26)
                .clipShape(Outside(hole: covering ? window : print), style: FillStyle(eoFill: true))
            negative.opacity(covering ? 1 : 0)
                .clipShape(Inside(rect: window))
            Outline(rect: window, parts: level ? 8 : 3)
                .stroke(.white.opacity(held ? (level ? 0.6 : 0.85) : 0), lineWidth: 0.5)
                .shadow(color: .black.opacity(0.5), radius: 1)
            if covering || !bordered {
                Corners(rect: window).stroke(Theme.cream, style: StrokeStyle(lineWidth: held || plain ? 4 : 3, lineCap: .round, lineJoin: .round)).opacity(held || plain ? 1 : 0.85)
                    .shadow(color: .black.opacity(0.4), radius: 1.5)
            }
        }
        // It lies exactly on the print as it takes over, so it does that at once: fading in while it moves off, there would be two photos.
        // And off it once the page underneath has changed to the new crop.
        .animation(covering ? nil : Motion.fade.delay(quick == nil ? 0.25 : 0), value: covering)
    }

    private var negative: some View {
        Image(uiImage: picture).resizable().frame(width: photo.width, height: photo.height)
            .rotationEffect(.degrees(angle))
            .position(x: photo.midX, y: photo.midY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private struct Outside: Shape {
        let hole: CGRect
        func path(in r: CGRect) -> Path { var p = Path(r); p.addRect(hole); return p }
    }
    private struct Inside: Shape {
        let rect: CGRect
        func path(in r: CGRect) -> Path { Path(rect) }
    }
    private struct Outline: Shape {
        let rect: CGRect
        /// Thirds to compose by, or a finer net to see what's level.
        let parts: Int
        func path(in _: CGRect) -> Path {
            var p = Path(rect)
            for i in 1..<parts {
                let x = rect.minX + rect.width * CGFloat(i) / CGFloat(parts), y = rect.minY + rect.height * CGFloat(i) / CGFloat(parts)
                p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            return p
        }
    }
    private struct Corners: Shape {
        let rect: CGRect
        func path(in _: CGRect) -> Path {
            let r = rect.insetBy(dx: 1.5, dy: 1.5), l = min(18, r.width / 5, r.height / 5)
            var p = Path()
            for (x, y, dx, dy) in [(r.minX, r.minY, l, l), (r.maxX, r.minY, -l, l), (r.maxX, r.maxY, -l, -l), (r.minX, r.maxY, l, -l)] {
                p.move(to: CGPoint(x: x + dx, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + dy))
            }
            return p
        }
    }
}

/// Moves the photo with one finger and brings it closer with two. A finger moving where there's no room goes on to what's underneath: turning the page,
/// putting the photo away.
private struct CropHands: UIViewRepresentable {
    enum Move { case began, by(CGSize), closer(Double, at: CGPoint), ended(velocity: CGPoint) }
    let free: (across: Bool, down: Bool)
    let area: CGRect
    let move: (Move) -> Void

    func makeUIView(context: Context) -> Pad { Pad() }
    func updateUIView(_ v: Pad, context: Context) { v.free = free; v.area = area; v.move = move }
    static func dismantleUIView(_ v: Pad, coordinator: ()) { v.letGo() }

    /// Touches go through it to the pages. Its gestures sit on the screen's own view, above both, so that they can take one from them.
    final class Pad: UIView, UIGestureRecognizerDelegate {
        var free = (across: false, down: false)
        var area = CGRect.zero
        var move: (Move) -> Void = { _ in }
        private lazy var pan: UIPanGestureRecognizer = {
            let p = UIPanGestureRecognizer(target: self, action: #selector(panned))
            p.maximumNumberOfTouches = 2; p.delegate = self
            return p
        }()
        private lazy var pinch: UIPinchGestureRecognizer = {
            let p = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
            p.delegate = self
            return p
        }()
        /// Which of the two are at it, and how fast the last one left.
        private var dragging = false, pinching = false, velocity = CGPoint.zero
        private var between = CGPoint.zero

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            letGo()
            guard window != nil else { return }
            var next: UIResponder? = self
            while let n = next, !(n is UIViewController) { next = n.next }
            for g in [pan, pinch] { (next as? UIViewController)?.view.addGestureRecognizer(g) }
        }

        func letGo() { for g in [pan, pinch] { g.view?.removeGestureRecognizer(g) } }

        private func begin() { if !dragging, !pinching { velocity = .zero; move(.began) } }
        private func end() { if !dragging, !pinching { move(.ended(velocity: velocity)) } }

        @objc private func panned() {
            switch pan.state {
            case .began, .changed:
                if !dragging { begin(); dragging = true }
                let t = pan.translation(in: self)
                pan.setTranslation(.zero, in: self)
                move(.by(CGSize(width: t.x, height: t.y)))
            case .ended, .cancelled, .failed:
                guard dragging else { return }
                dragging = false
                velocity = pan.state == .ended && !pinching ? pan.velocity(in: self) : .zero
                end()
            default: break
            }
        }

        @objc private func pinched() {
            switch pinch.state {
            case .began, .changed:
                let at = pinch.location(in: self)
                if !pinching { begin(); pinching = true; between = at }
                guard pinch.numberOfTouches > 1 else { return }                 // one has left: where the other is isn't between them
                if !dragging { move(.by(CGSize(width: at.x - between.x, height: at.y - between.y))) }
                between = at
                move(.closer(Double(pinch.scale), at: at))
                pinch.scale = 1
            case .ended, .cancelled, .failed:
                guard pinching else { return }
                pinching = false; velocity = .zero
                end()
            default: break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var under = touch.view
            while let v = under {
                if let s = v as? UIScrollView, s.zoomScale > s.minimumZoomScale + 0.01 { return false }        // moving about in a photo zoomed into
                under = v.superview
            }
            return (g === pinch ? bounds : area).contains(touch.location(in: self))
        }
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pan else { return true }
            if pan.numberOfTouches > 1 || free.across && free.down { return true }
            let v = pan.velocity(in: self)
            return abs(v.x) > abs(v.y) ? free.across : free.down
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g === pan && other === pinch || g === pinch && other === pan
        }
        /// The pages and the pull-down wait to see whether this is for the crop; it's known at the first movement. The pages' own zoom waits for the pinch.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if other === pan || other === pinch { return false }
            return g === pan ? other is UIPanGestureRecognizer : other is UIPinchGestureRecognizer
        }
    }
}

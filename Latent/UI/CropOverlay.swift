import SwiftUI

/// Where the photo lies behind the frame on screen. The frame stays where the print is; the negative slides under it.
struct CropPlan: Equatable {
    /// The whole print with its border, fitted in the view; the part of it that's photo; and all of the negative at that size.
    var print = CGRect.zero, window = CGRect.zero, photo = CGRect.zero
    var axis: FilmPipeline.SlideAxis?
    /// How far the photo can be slid either way from the middle.
    var room: CGFloat = 0

    init(in area: CGSize, negative: CGSize, aspect: AspectRatio?, shift: Double, border: FrameStyle) {
        guard area.width > 0, area.height > 0, negative.width > 0, negative.height > 0 else { return }
        // Core Image counts up from the bottom, the screen down from the top.
        var cut = FilmPipeline.cropRect(CGRect(origin: .zero, size: negative), to: aspect, shift: shift)
        cut.origin.y = negative.height - cut.maxY
        let edge = Self.margins(border, of: cut.size)
        let whole = CGSize(width: cut.width + edge.leading + edge.trailing, height: cut.height + edge.top + edge.bottom)
        let k = min(area.width / whole.width, area.height / whole.height)
        print = CGRect(x: (area.width - whole.width * k) / 2, y: (area.height - whole.height * k) / 2, width: whole.width * k, height: whole.height * k)
        window = CGRect(x: print.minX + edge.leading * k, y: print.minY + edge.top * k, width: cut.width * k, height: cut.height * k)
        photo = CGRect(x: window.minX - cut.minX * k, y: window.minY - cut.minY * k, width: negative.width * k, height: negative.height * k)
        axis = FilmPipeline.slideAxis(width: negative.width, height: negative.height, aspect: aspect)
        room = axis == .horizontal ? (photo.width - window.width) / 2 : axis == .vertical ? (photo.height - window.height) / 2 : 0
        if room < 1 { axis = nil }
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

    /// How far the photo lies from the middle for a crop, and back. Slid to the right it shows more of its left; slid down, more of its top.
    func offset(_ shift: Double) -> CGFloat { CGFloat(shift) * room * (axis == .horizontal ? -1 : 1) }
    func shift(_ offset: CGFloat) -> Double { room > 0 ? min(1, max(-1, Double(offset / room) * (axis == .horizontal ? -1 : 1))) : 0 }

    /// Where the photo goes for a finger this far from where it took hold: it catches in the middle and gives past the ends.
    func follow(_ offset: CGFloat) -> CGFloat {
        if abs(offset) < 5 { return 0 }
        return abs(offset) <= room ? offset : (offset < 0 ? -room : room) + Motion.rubber(offset - (offset < 0 ? -room : room), limit: 48)
    }
    /// Where it comes to rest when it's let go.
    func land(_ offset: CGFloat, velocity: CGFloat) -> CGFloat {
        let there = min(room, max(-room, offset + Motion.coast(velocity)))
        return abs(there) < min(10, room / 4) ? 0 : there
    }

    func slid(to offset: CGFloat) -> CropPlan {
        var p = self
        if axis == .horizontal { p.photo.origin.x = window.midX - photo.width / 2 + offset }
        if axis == .vertical { p.photo.origin.y = window.midY - photo.height / 2 + offset }
        return p
    }
}

/// Laid over the open photo while the Crop tool is out: the whole negative, with the frame on it to drag. It covers exactly the area the photo is fitted in.
struct CropOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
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
    /// How far from the middle the photo is while it's held, and until it has come to rest.
    @State private var held: CGFloat?
    @State private var from: CGFloat = 0
    @State private var seen = Seen()
    /// What the print underneath shows.
    @State private var printed: Framing?
    @AppStorage("cropDragged") private var knowsHow = false

    /// Where the picture is drawn right now, also half-way through a movement, so that it can be caught there.
    final class Seen { var plan: CropPlan? }

    private struct Framing: Equatable {
        let aspect: AspectRatio?, shift: Double, border: FrameStyle
        init(_ e: FrameEdit) { aspect = e.aspect; shift = (e.cropShift * 1000).rounded(); border = e.border }
    }
    private struct Looks: Equatable { let edit: FrameEdit, item: RollItem }

    /// All of the negative, as the tools have it, without what's added to a print's edges.
    private var uncut: FrameEdit {
        var e = edit
        e.aspect = nil; e.cropShift = 0; e.border = .none; e.dateStamp = false; e.leak = 0; e.dust = false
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
                let plan = CropPlan(in: geo.size, negative: negativeSize, aspect: edit.aspect, shift: edit.cropShift, border: edit.border)
                let shown = held.map(plan.slid) ?? plan
                let picture = whole.frame == item.id ? whole.image : nil
                let covering = held != nil || (quick == nil && printed != nil && printed != Framing(edit))
                ZStack(alignment: .topLeading) {
                    if let picture {
                        CropCanvas(photo: shown.photo, window: shown.window, print: shown.print, picture: picture, quick: quick, covering: covering,
                                   bordered: edit.border != .none, held: held != nil, axis: plan.axis, plain: contrast == .increased,
                                   seen: { seen.plan = shown.moved($0) })
                            .transition(.opacity)
                    }
                    if plan.axis != nil, picture != nil, !knowsHow, held == nil { hint(plan) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipped()
                .allowsHitTesting(false)
                .animation(still ? Motion.fade : Motion.snap, value: Framing(edit))
                .animation(Motion.fade, value: covering)
                .animation(Motion.fade, value: picture == nil)
                .overlay {
                    if let axis = plan.axis, picture != nil {
                        SlidePan(axis: axis, area: plan.window) { slide($0, plan) }
                    }
                }
                .overlay(alignment: .topLeading) { if plan.axis != nil { spoken(plan) } }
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
        .onChange(of: item.id) { whole.clear(); held = nil; printed = nil }
        .onDisappear { whole.clear() }
        #if DEBUG
        .task { if let d = UserDefaults.standard.string(forKey: "cropHeld").flatMap(Double.init) { try? await Task.sleep(for: .seconds(1)); held = d } }
        #endif
    }

    // MARK: sliding it

    private func slide(_ phase: SlidePan.Phase, _ plan: CropPlan) {
        switch phase {
        case .began:
            // From where it is on screen, which may be half-way to where it was going.
            from = seen.plan.map { plan.axis == .horizontal ? $0.photo.midX - $0.window.midX : $0.photo.midY - $0.window.midY } ?? plan.offset(edit.cropShift)
            held = from
            Feedback.lift()
        case .moved(let by):
            let before = held ?? from, now = plan.follow(from + by)
            if now == 0, before != 0 { Feedback.click(.rest) }
            if abs(now) >= plan.room, abs(before) < plan.room { Feedback.stop() }
            held = now
        case .ended(let by, let velocity):
            let there = plan.land(from + by, velocity: velocity), shift = plan.shift(there)
            let moved = abs(shift - edit.cropShift) > 0.001
            withAnimation(still ? Motion.fade : Motion.move) {
                held = nil
                if moved { edit.cropShift = shift }
            }
            knowsHow = true
            if moved { apply() }
        }
    }

    private func set(_ shift: Double) {
        guard shift != edit.cropShift else { Feedback.stop(); return }
        withAnimation(Motion.move) { edit.cropShift = shift }
        apply()
    }

    private func hint(_ plan: CropPlan) -> some View {
        Label("Drag the photo", systemImage: plan.axis == .horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
            .font(Theme.button).foregroundStyle(.primary)
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            .floating()
            .fixedSize()
            .deckType()
            .position(x: plan.window.midX, y: plan.window.midY)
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
            .accessibilityValue(Self.place(edit.cropShift, plan.axis))
            .accessibilityAdjustableAction { way in
                let step = way == .increment ? 0.1 : -0.1
                set(min(1, max(-1, ((edit.cropShift + step) * 10).rounded() / 10)))
            }
            .accessibilityAction(named: "Centre") { set(0) }
    }

    static func place(_ shift: Double, _ axis: FilmPipeline.SlideAxis?) -> String {
        guard abs(shift) >= 0.01 else { return "Centred" }
        let side = axis == .vertical ? (shift > 0 ? "top" : "bottom") : (shift > 0 ? "right" : "left")
        return abs(shift) > 0.99 ? "At the \(side)" : "\(Int((abs(shift) * 100).rounded()))% towards the \(side)"
    }
}

private extension CropPlan {
    func moved(_ rects: (photo: CGRect, window: CGRect)) -> CropPlan { var p = self; p.photo = rects.photo; p.window = rects.window; return p }
}

/// The drawing: the negative, dim outside the frame, with the print's part of it bright while it moves. At rest the frame is a hole: the print itself shows.
private struct CropCanvas: View, Animatable {
    var photo: CGRect, window: CGRect, print: CGRect
    let picture: UIImage
    let quick: UIImage?
    let covering, bordered, held: Bool
    let axis: FilmPipeline.SlideAxis?
    /// Clear outlines, for Increase Contrast.
    let plain: Bool
    let seen: ((photo: CGRect, window: CGRect)) -> Void

    var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData>> {
        get { AnimatablePair(photo.animatableData, AnimatablePair(window.animatableData, print.animatableData)) }
        set { photo.animatableData = newValue.first; window.animatableData = newValue.second.first; print.animatableData = newValue.second.second }
    }

    var body: some View {
        let _ = seen((photo, window))
        ZStack(alignment: .topLeading) {
            // Under a border there's nothing to see round the photo until it's moved.
            Theme.surround.opacity(covering ? 1 : 0)
            if let quick, !covering { Image(uiImage: quick).resizable().frame(width: print.width, height: print.height).offset(x: print.minX, y: print.minY) }
            negative.opacity(covering ? (held ? 0.4 : 0.26) : bordered ? 0 : 0.26)
                .clipShape(Outside(hole: covering ? window : print), style: FillStyle(eoFill: true))
            negative.opacity(covering ? 1 : 0)
                .clipShape(Inside(rect: window))
            Outline(rect: window, thirds: held)
                .stroke(.white.opacity(held ? 0.85 : 0), lineWidth: 0.5)
                .shadow(color: .black.opacity(0.5), radius: 1)
            if covering || !bordered {
                Corners(rect: window).stroke(Theme.cream, style: StrokeStyle(lineWidth: held || plain ? 4 : 3, lineCap: .round, lineJoin: .round)).opacity(held || plain ? 1 : 0.85)
                    .shadow(color: .black.opacity(0.4), radius: 1.5)
            }
        }
    }

    private var negative: some View {
        Image(uiImage: picture).resizable().frame(width: photo.width, height: photo.height).offset(x: photo.minX, y: photo.minY)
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
        let thirds: Bool
        func path(in _: CGRect) -> Path {
            var p = Path(rect)
            for i in 1...2 {
                let x = rect.minX + rect.width * CGFloat(i) / 3, y = rect.minY + rect.height * CGFloat(i) / 3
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

/// Slides the photo along its one free direction. Anything across that goes on to what's underneath: turning the page, putting the photo away.
private struct SlidePan: UIViewRepresentable {
    enum Phase { case began, moved(CGFloat), ended(CGFloat, velocity: CGFloat) }
    let axis: FilmPipeline.SlideAxis
    let area: CGRect
    let slide: (Phase) -> Void

    func makeUIView(context: Context) -> Pad { Pad() }
    func updateUIView(_ v: Pad, context: Context) { v.axis = axis; v.area = area; v.slide = slide }
    static func dismantleUIView(_ v: Pad, coordinator: ()) { v.letGo() }

    /// Touches go through it to the pages. Its gesture sits on the screen's own view, above both, so that it can take one from them.
    final class Pad: UIView, UIGestureRecognizerDelegate {
        var axis = FilmPipeline.SlideAxis.horizontal
        var area = CGRect.zero
        var slide: (Phase) -> Void = { _ in }
        private lazy var pan: UIPanGestureRecognizer = {
            let p = UIPanGestureRecognizer(target: self, action: #selector(panned))
            p.maximumNumberOfTouches = 1; p.delegate = self
            return p
        }()

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            letGo()
            guard window != nil else { return }
            var next: UIResponder? = self
            while let n = next, !(n is UIViewController) { next = n.next }
            (next as? UIViewController)?.view.addGestureRecognizer(pan)
        }

        func letGo() { pan.view?.removeGestureRecognizer(pan) }

        @objc private func panned() {
            let t = pan.translation(in: self), v = pan.velocity(in: self), across = axis == .horizontal
            let by = across ? t.x : t.y
            switch pan.state {
            case .began: slide(.began); slide(.moved(by))
            case .changed: slide(.moved(by))
            case .ended: slide(.ended(by, velocity: across ? v.x : v.y))
            case .cancelled, .failed: slide(.ended(by, velocity: 0))
            default: break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var under = touch.view
            while let v = under {
                if let s = v as? UIScrollView, s.zoomScale > s.minimumZoomScale + 0.01 { return false }        // moving about in a photo zoomed into
                under = v.superview
            }
            return area.contains(touch.location(in: self))
        }
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            let v = pan.velocity(in: self)
            return axis == .horizontal ? abs(v.x) > abs(v.y) : abs(v.y) > abs(v.x)
        }
        /// The pages and the pull-down wait to see whether this is for the crop; it's known at the first movement.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
}

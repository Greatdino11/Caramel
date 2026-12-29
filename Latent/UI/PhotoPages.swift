import SwiftUI

/// How the open photo is being looked at. Only small views draw from it, so that a finger on the photo doesn't redraw the whole screen.
@MainActor @Observable
final class Viewing {
    /// Everything but the photo is put away.
    var alone = false
    /// It was zooming in that put it away, so zooming out brings it back.
    @ObservationIgnored var byZooming = false
    /// Held sideways, with a wide photo filling the screen.
    var turned = false
    /// How far the photo has been pulled off the page, 0…1.
    var pull = 0.0
    /// The photo going by under a finger, until it's the one that's open.
    var passing: String?
    var zoomed = false
    /// How large it's shown, while that changes: "1:1".
    var size: String?

    /// The photo is on its way home.
    var leaving = false

    /// How much there is to see of what's round the photo.
    var controls: Double { alone || turned || leaving ? 0 : 1 - min(pull * 2.4, 1) }

    @ObservationIgnored weak var pages: PhotoPages?
    @ObservationIgnored weak var strip: PhotoStripView?
}

/// The roll's photos side by side, one to a page, over the whole screen: swipe between them, pull one off the page, zoom, turn the phone.
/// UIKit's own scrolling underneath, for its feel and its speed.
final class PhotoPages: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// What the pages ask of the screen they're on.
    struct Actions {
        var open: (String) -> Void = { _ in }
        var close: (PhotoFlight?) -> Void = { _ in }
        var pulling: (Bool) -> Void = { _ in }
        var compare: (Bool) -> Void = { _ in }
        var info: () -> Void = {}
    }

    static let tray = RollView.developingID
    private static let gap: CGFloat = 24

    let viewing: Viewing
    let roll: RollStore
    var actions = Actions()

    private let turner = UIView(), scroller = UIScrollView()
    private var pages: [String: PhotoPage] = [:], spare: [PhotoPage] = []
    /// Which print each page shows or is about to, and the work of getting it.
    private var loaded: [ObjectIdentifier: RollItem] = [:], loading: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// The last print each page has shown, for when a quick picture or the full size is let go of.
    private var prints: [ObjectIdentifier: UIImage] = [:]

    private(set) var items: [RollItem] = []
    private var hasTray = false
    private(set) var current = 0
    /// The photo the screen was last told about, or told us about.
    private var told = ""
    /// Where photos go when the controls are out, in this view.
    private var area = CGRect.zero
    private var angle = CGFloat.zero
    /// How the pages lie on the screen now, and the photo that's in the air while they're being turned.
    private var lying = CGFloat.zero
    private var swing: PhotoSwing?
    /// How the phone was held when the photo was last turned with it.
    private var facing: CGFloat = 0
    /// Put upright by hand while the phone is still held this way.
    private var keptUpright: CGFloat?
    private var arranging = false
    private var scrubbing = false
    private var quick: (id: String, image: UIImage)?
    private var busy = false
    private var developed: TrayModel?
    /// Set for a photo that comes in by itself: from the side when the one before was deleted, or up when it's put back.
    private var entrance: CGVector?
    /// A photo has been up since this was opened.
    private var shownOne = false

    private let pull = UIPanGestureRecognizer(), tap = UITapGestureRecognizer(), press = UILongPressGestureRecognizer()
    private var grip = CGPoint.zero, slack = CGPoint.zero
    private var tappedAt = Date.distantPast

    init(viewing: Viewing, roll: RollStore) {
        self.viewing = viewing; self.roll = roll
        super.init(frame: .zero)
        viewing.pages = self
        scroller.isPagingEnabled = true
        scroller.showsHorizontalScrollIndicator = false; scroller.showsVerticalScrollIndicator = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.clipsToBounds = false; scroller.scrollsToTop = false
        scroller.delegate = self
        scroller.plainEdges()
        addSubview(turner); turner.addSubview(scroller)
        pull.addTarget(self, action: #selector(pulled)); pull.maximumNumberOfTouches = 1
        tap.addTarget(self, action: #selector(tapped))
        press.addTarget(self, action: #selector(held)); press.minimumPressDuration = 0.28
        for g in [pull, tap, press] { g.delegate = self; addGestureRecognizer(g) }
        scroller.panGestureRecognizer.require(toFail: pull)
        NotificationCenter.default.addObserver(self, selector: #selector(lowOnMemory), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    // MARK: what's on the pages

    private var count: Int { items.count + (hasTray ? 1 : 0) }
    private func id(at i: Int) -> String? {
        if hasTray, i == 0 { return Self.tray }
        let n = i - (hasTray ? 1 : 0)
        return items.indices.contains(n) ? items[n].id : nil
    }
    private func item(at i: Int) -> RollItem? {
        let n = i - (hasTray ? 1 : 0)
        return items.indices.contains(n) ? items[n] : nil
    }
    private func index(of id: String) -> Int? {
        if id == Self.tray { return hasTray ? 0 : nil }
        return items.firstIndex { $0.id == id }.map { $0 + (hasTray ? 1 : 0) }
    }
    var page: PhotoPage? { id(at: current).flatMap { pages[$0] } }
    private var item: RollItem? { item(at: current) }

    /// The roll, and which photo is open, as the screen has them. `quick`: a picture of the open photo as the tools now have it.
    func update(items new: [RollItem], tray: Bool, open: String, area: CGRect, angle: CGFloat, quick: (String, UIImage)?, busy: Bool) {
        let was = id(at: current), before = current, old = items, landed = open != Self.tray && was == Self.tray && told == Self.tray
        let changed = items != new || hasTray != tray
        self.busy = busy
        if changed {
            let place = scroller.contentOffset.x - CGFloat(current) * step
            items = new; hasTray = tray
            if let was, let i = self.index(of: was) { current = i } else { current = min(current, max(count - 1, 0)) }
            quietly {
                scroller.contentSize = CGSize(width: CGFloat(count) * step, height: scroller.bounds.height)
                scroller.contentOffset.x = CGFloat(current) * step + (was == id(at: current) ? place : 0)
            }
        }
        if open != told, let i = self.index(of: open) {
            let opened = told.isEmpty
            told = open
            if landed { land(as: open) } else if changed, !opened, !old.contains(where: { $0.id == open }) {
                entrance = CGVector(dx: 0, dy: 0.35)        // put back: up from where it fell
            }
            if i != current || changed {
                if let entrance, entrance.dx != 0, i < before { self.entrance = CGVector(dx: -entrance.dx, dy: 0) }
                go(to: i)
            }
        }
        if self.area != area {
            let first = self.area == .zero
            self.area = area
            // The next moment: SwiftUI lets nothing move by itself while it's drawing the screen, and the photo jumped.
            if !first, !viewing.alone, !viewing.turned { DispatchQueue.main.async { self.arrange() } } else { arrange(animated: false) }
        }
        if self.angle != angle {
            self.angle = angle; keptUpright = nil
            nod(angle)
            DispatchQueue.main.async { self.turn() }            // not in the middle of drawing the screen
        }
        fill()
        show(quick: quick)
    }

    /// Between photos, or on its way to one.
    var isMoving: Bool { scroller.isDragging || scroller.isDecelerating }

    /// Straight to a photo, without the ones between.
    private func go(to i: Int) {
        if let page, page.isZoomed {
            page.fit()
            scroller.isScrollEnabled = true
            DispatchQueue.main.async { self.viewing.zoomed = false; self.zoomStops() }
        }
        current = i
        quietly { scroller.contentOffset.x = CGFloat(i) * step }
        fill()
        if let entrance, let page {
            self.entrance = nil
            page.alpha = 0
            if !Motion.isReduced { page.transform = CGAffineTransform(translationX: entrance.dx * bounds.width, y: entrance.dy * bounds.height) }
            UIView.animate(springDuration: 0.42, bounce: 0.1, options: [.allowUserInteraction]) { page.alpha = 1; page.transform = .identity }
        }
    }

    /// The page open and the ones beside it.
    private func fill() {
        let near = (scrubbing ? [current] : [current, current + 1, current - 1]).filter { (0..<count).contains($0) }
        let wanted = Set(near.compactMap { id(at: $0) })
        for (id, page) in pages where !wanted.contains(id) {
            pages[id] = nil
            // Scrubbing, one page shows them all, each until the next is ready.
            if scrubbing, let now = self.id(at: current), pages[now] == nil { pages[now] = page } else { letGo(of: page) }
        }
        for i in near {
            guard let id = self.id(at: i) else { continue }
            let page = pages[id] ?? newPage()
            pages[id] = page
            put(page, at: i)
            if let item = self.item(at: i) { load(page, item, soon: i == current) } else { fillTray(page) }
        }
        let one = page
        for p in pages.values { p.accessibilityElementsHidden = p !== one }
    }

    private func newPage() -> PhotoPage {
        let page = spare.popLast() ?? {
            let page = PhotoPage()
            page.zoomStarts = { [weak self] in self?.zoomStarts() }
            page.zoomStops = { [weak self] in self?.zoomStops() }
            page.zoomChanged = { [weak self, weak page] in if let self, let page, page === self.page { self.zoomChanged(page) } }
            return page
        }()
        page.bounds.size = scroller.bounds.insetBy(dx: Self.gap / 2, dy: 0).size
        page.arrange(home: home, room: page.whole)
        scroller.addSubview(page)
        return page
    }

    private func letGo(of page: PhotoPage) {
        let key = ObjectIdentifier(page)
        loading.removeValue(forKey: key)?.cancel()
        loaded[key] = nil; prints[key] = nil
        page.subviews.compactMap { $0 as? TrayHolder }.forEach { $0.removeFromSuperview() }
        page.clear(); page.transform = .identity; page.alpha = 1
        page.removeFromSuperview()
        spare.append(page)
    }

    /// First the small picture the roll already has, then a sharp one. A new print of the same photo comes up over the one before.
    private func load(_ page: PhotoPage, _ item: RollItem, soon: Bool) {
        let key = ObjectIdentifier(page)
        guard loaded[key] != item else { return }
        let again = loaded[key]?.id == item.id, hurry = scrubbing
        loaded[key] = item
        loading[key]?.cancel()
        // Under a moving finger every photo is seen, if only small at first: whatever's at hand, at once.
        let ready = again ? nil : roll.picture(at: item, 2400) ?? roll.picture(at: item, PrintPictures.grid) ?? roll.picture(at: item, 400)
        if let ready { page.show(ready) } else if hurry, !again, let tiny = roll.picture(at: item, PhotoStripView.pixels) { page.show(tiny) }
        loading[key] = Task { [weak self, weak page, roll] in
            var small = ready
            if !again, small == nil { small = await roll.thumbnail(for: item) }
            if !again, let small, !Task.isCancelled, let page {
                page.show(small)
                // The first one has turned on its way here.
                if let self, page === self.page, !self.shownOne { self.shownOne = true; self.turn(animated: false) }
            }
            // Reading and drawing a whole print takes its time: not for one that's only passing.
            if hurry || !soon { try? await Task.sleep(for: .milliseconds(hurry ? 220 : 140)) }
            guard !Task.isCancelled else { return }
            async let size = Task.detached(priority: .userInitiated) { PhotoPager.pixelSize(item.url) }.value
            let sharp = await roll.thumbnail(for: item, maxPixel: 2400)
            let pixels = await size
            // Millions of pixels to hand over: not while a finger or a throw is moving the pages.
            while !Task.isCancelled, let self, self.isMoving { try? await Task.sleep(for: .milliseconds(30)) }
            guard !Task.isCancelled, let self, let page else { return }
            self.loading[key] = nil
            if let pixels { page.pixels = pixels }
            if let sharp {
                self.prints[key] = sharp
                if self.quick?.id != item.id || self.page !== page { page.show(sharp, fading: again) }
            }
            if page === self.page { self.sharpen(page); self.turn() }
        }
    }

    /// While a tool moves, its quick picture; then the print again, but not the old one if a new one is on its way.
    private func show(quick new: (String, UIImage)?) {
        let had = quick
        quick = new.map { (id: $0.0, image: $0.1) }
        guard let page, let item else { return }
        let key = ObjectIdentifier(page)
        if let quick, quick.id == item.id { page.show(quick.image, fading: had?.id != item.id) }
        else if !busy, loading[key] == nil, let print = prints[key], let shown = page.image, shown !== print, had?.id == item.id || shown.size.width < print.size.width {
            page.show(print, fading: true)
            sharpen(page)
        }
    }

    /// Larger than the picture has pixels for: the whole print, up to 48 megapixels, for as long as this page is open.
    private func sharpen(_ page: PhotoPage) {
        let key = ObjectIdentifier(page)
        guard loading[key] == nil, let item = loaded[key], let print = prints[key], page.image === print,
              page.pixelsAcross > print.size.width * 1.1, page.pixels.width > print.size.width * 1.05 else { return }
        loading[key] = Task { [weak self, weak page] in
            let url = item.url
            let full = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
            guard !Task.isCancelled, let self, let page else { return }
            self.loading[key] = nil
            if let full, page === self.page, page.image === print { page.show(full) }
        }
    }

    /// Lets go of the whole print.
    private func soften(_ page: PhotoPage) {
        if let print = prints[ObjectIdentifier(page)], let shown = page.image, shown.size.width > print.size.width { page.show(print) }
    }

    @objc private func lowOnMemory() { for page in pages.values where !page.isZoomed { soften(page) } }

    // MARK: where it goes

    private var step: CGFloat { max(scroller.bounds.width, 1) }

    /// Where a photo rests on its page.
    private var home: CGRect {
        let whole = CGRect(origin: .zero, size: turner.bounds.size)
        if viewing.turned { return PhotoStage.sideways(bounds.size, safe: safeAreaInsets) }
        return viewing.alone && !viewing.byZooming ? whole.insetBy(dx: 0, dy: max(safeAreaInsets.top, safeAreaInsets.bottom)) : area
    }

    private func put(_ page: PhotoPage, at i: Int) {
        let size = turner.bounds.size
        if page.bounds.size != size { page.bounds.size = size }
        page.center = CGPoint(x: (CGFloat(i) + 0.5) * step, y: size.height / 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if turner.bounds.size == .zero || turner.center != CGPoint(x: bounds.midX, y: bounds.midY) { arrange(animated: false) }
    }

    /// Everything to where it belongs now: beside the controls, alone, or turned.
    func arrange(animated: Bool = true) {
        guard bounds.width > 0 else { return }
        let work = {
            self.quietly {
                let turned = self.viewing.turned, size = self.bounds.size
                self.lying = turned ? self.angle : 0
                self.turner.transform = turned ? CGAffineTransform(rotationAngle: self.angle) : .identity
                self.turner.bounds.size = turned ? CGSize(width: size.height, height: size.width) : size
                self.turner.center = CGPoint(x: size.width / 2, y: size.height / 2)
                self.scroller.frame = self.turner.bounds.insetBy(dx: -Self.gap / 2, dy: 0)
                self.scroller.contentSize = CGSize(width: CGFloat(self.count) * self.step, height: self.turner.bounds.height)
                self.scroller.contentOffset = CGPoint(x: CGFloat(self.current) * self.step, y: 0)
                for i in [self.current - 1, self.current, self.current + 1] {
                    guard let id = self.id(at: i), let page = self.pages[id] else { continue }
                    self.put(page, at: i)
                    page.arrange(home: self.home, room: self.viewing.alone || self.viewing.turned ? page.whole : self.home)
                    page.subviews.compactMap { $0 as? TrayHolder }.forEach { $0.frame = self.home; $0.layoutIfNeeded() }
                }
            }
        }
        animated && window != nil ? PhotoPage.move(work) : work()
    }

    private func quietly(_ work: () -> Void) {
        let was = arranging
        arranging = true; work(); arranging = was
    }

    // MARK: alone, zoomed, turned

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        tappedAt = Date()
        if let page {
            let p = g.location(in: page)
            page.aim(at: CGPoint(x: p.x - page.bounds.minX, y: p.y - page.bounds.minY))
        }
        setAlone(!viewing.alone && !viewing.turned)
    }

    /// Everything but the photo away, or back.
    func setAlone(_ alone: Bool) {
        viewing.byZooming = false
        if viewing.turned { keptUpright = angle; turnPages(false, from: swing?.now ?? flight().map { ($0.frame, $0.turn) }); return }
        withAnimation(Motion.fade) { viewing.alone = alone; viewing.turned = false; viewing.size = nil }
        arrange()
    }

    private func zoomStarts() {
        putDown()
        // The first tap of a double tap has just put the controls away: that was the zoom's doing too.
        if viewing.alone, Date().timeIntervalSince(tappedAt) < 0.5 { viewing.byZooming = true }
        guard !viewing.alone, !viewing.turned else { return }
        viewing.byZooming = true
        withAnimation(Motion.fade) { viewing.alone = true }
        page?.arrange(home: home, room: CGRect(origin: .zero, size: turner.bounds.size))
    }

    private func zoomStops() {
        guard viewing.byZooming else { return }
        viewing.byZooming = false
        withAnimation(Motion.fade) { viewing.alone = false; viewing.size = nil }
        if let page, page.isZoomed { page.arrange(home: home, room: home) } else { arrange() }
    }

    private func zoomChanged(_ page: PhotoPage) {
        scroller.isScrollEnabled = !page.isZoomed
        if viewing.zoomed != page.isZoomed { viewing.zoomed = page.isZoomed }
        sharpen(page)
        let m = page.magnification
        let said = !page.isZoomed || m <= 0 ? nil : abs(m - 1) < 0.01 ? "1:1" : abs(m - 2) < 0.02 ? "2:1" : "\(Int((m * 100).rounded()))%"
        if viewing.size != said { viewing.size = said }
        if !page.isZoomed, loading[ObjectIdentifier(page)] == nil { soften(page) }
    }

    /// A wide photo fills the screen when the phone is held sideways, and goes back when it's upright.
    private func turn(animated: Bool = true) {
        let wide = page?.image.map { PhotoStage.isWide($0.size) } ?? false
        let want = angle != 0 && keptUpright != angle && (wide || viewing.turned)
        guard want != viewing.turned || (want && facing != angle) else { return }
        facing = angle
        let from = swing?.now ?? flight().map { ($0.frame, $0.turn) }        // before a zoomed one is made to fit
        if let page, page.isZoomed { page.fit(); scroller.isScrollEnabled = true; viewing.zoomed = false }
        viewing.byZooming = false
        guard animated else { viewing.turned = want; viewing.alone = false; arrange(animated: false); return }
        turnPages(want, from: from)
    }

    /// The photo is picked up, turned with the phone and put down again, a little past level and back; what was round it steps out of its way.
    /// Everything else is already in its new place underneath.
    private func turnPages(_ want: Bool, from: (CGRect, CGFloat)?) {
        let image = page?.image
        swing?.end(); swing = nil
        withAnimation(want ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2).delay(Motion.isReduced ? 0.1 : 0.2)) { viewing.turned = want; viewing.alone = false; viewing.size = nil }
        guard window != nil, let from, let image, let page, bounds.width > 0 else { arrange(animated: false); return }
        if Motion.isReduced {
            // Out of sight while it changes places: nothing sweeps past.
            UIView.animate(withDuration: 0.10, delay: 0, options: .curveEaseIn) { self.turner.alpha = 0 } completion: { _ in
                self.arrange(animated: false)
                page.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
                UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.turner.alpha = 1; page.transform = .identity }
            }
            Feedback.land(in: 0.2)
            return
        }
        arrange(animated: false)
        for p in pages.values { p.photoIsHidden = true }
        let to = want ? PhotoStage.turned(image.size, on: bounds.size, safe: safeAreaInsets) : PhotoStage.fit(image.size, in: area)
        let swing = PhotoSwing(image, from: from.0, turn: from.1, in: self)
        self.swing = swing
        swing.go(to: to, turn: lying) { [weak self] in
            guard let self, self.swing === swing else { return }
            self.putDown()
        }
        Feedback.land(in: PhotoSwing.contact)
    }

    /// The turned photo is the page's own again: it's there, or a finger wants it.
    private func putDown() {
        guard let swing else { return }
        for p in pages.values { p.photoIsHidden = false }
        swing.end(); self.swing = nil
    }

    /// A tall photo stays as it is when the phone is turned: it only shows that it noticed.
    private func nod(_ to: CGFloat) {
        guard to != 0, !viewing.turned, !Motion.isReduced, window != nil, let page, !page.isZoomed, !isMoving, let size = page.image?.size, !PhotoStage.isWide(size) else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z"), way = to > 0 ? 1.0 : -1.0
        a.values = [0, 0.055 * way, -0.020 * way, 0.006 * way, 0]; a.keyTimes = [0, 0.28, 0.58, 0.82, 1]
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut)] + Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        a.duration = 0.5
        page.layer.add(a, forKey: "nod")
    }

    // MARK: swiping

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !arranging, count > 0 else { return }
        let at = scroller.contentOffset.x / step, near = min(max(Int(at.rounded()), 0), count - 1)
        viewing.strip?.follow(at)
        guard near != current else { return }
        if let page { soften(page) }
        current = near
        fill()
        viewing.passing = id(at: near)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { putDown() }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        tell(min(max(Int((targetContentOffset.pointee.x / step).rounded()), 0), count - 1))
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) { if !willDecelerate { rest() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rest() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { rest() }

    private func rest() {
        tell(current)
        if viewing.passing != nil { viewing.passing = nil }
        turn()
    }

    private func tell(_ i: Int) {
        guard let id = self.id(at: i), id != told else { return }
        told = id
        actions.open(id)
    }

    /// One photo on or back, for VoiceOver.
    func turnPage(by n: Int) {
        guard (0..<count).contains(current + n) else { Feedback.stop(); return }
        go(to: current + n); rest()
    }

    // MARK: scrubbing

    /// The strip has moved on to a photo; the finger is still on it.
    func scrub(to i: Int) {
        guard i != current, (0..<count).contains(i) else { return }
        scrubbing = true
        go(to: i)
        viewing.passing = id(at: i)
    }

    func scrubbed() {
        guard scrubbing else { return }
        scrubbing = false
        fill()
        rest()
    }

    // MARK: pulling it off

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let page else { return g === tap }
        if g !== tap { putDown() }
        switch g {
        case pull:
            let v = pull.velocity(in: turner)
            return !page.isZoomed && !scroller.isDecelerating && abs(v.y) > abs(v.x) * 1.2
        case press: return id(at: current) != Self.tray && !scroller.isDragging
        default: return true
        }
    }

    // With the controls out a tap is answered at once: a second one zooms, which puts them away as well.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        g === tap && (viewing.alone || viewing.turned || page?.isZoomed == true) && other === page?.doubleTap
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g === tap && other === page?.doubleTap
    }

    @objc private func pulled(_ g: UIPanGestureRecognizer) {
        guard let page else { return }
        switch g.state {
        case .began:
            // Caught on its way back: on from where it is.
            let now = page.layer.presentation()?.affineTransform() ?? .identity
            page.layer.removeAllAnimations()
            page.transform = now
            let p = g.location(in: turner)
            grip = CGPoint(x: p.x - turner.bounds.midX, y: p.y - turner.bounds.midY)
            slack = CGPoint(x: now.tx - grip.x * (1 - now.a), y: now.ty - grip.y * (1 - now.a))
            Feedback.lift()
            actions.pulling(true)
            follow(page, g)
        case .changed: follow(page, g)
        case .ended, .cancelled, .failed:
            let v = g.velocity(in: turner), to = Self.landing(y: slack.y + g.translation(in: turner).y, speed: v.y)
            if g.state == .ended, to == .away { leave(page, v); return }
            if g.state == .ended, to == .info { actions.info() }
            putBack(page, v)
        default: break
        }
    }

    enum Landing { case page, away, info }
    /// Where a photo let go of ends up: judged by where it would coast to, not by where it was let go.
    static func landing(y: CGFloat, speed: CGFloat) -> Landing {
        let end = y + Motion.coast(speed)
        return end > 130 && speed > -100 ? .away : end < -110 && speed < 100 ? .info : .page
    }

    /// The point held stays under the finger, whatever size the photo is by then.
    private func follow(_ page: PhotoPage, _ g: UIPanGestureRecognizer) {
        let d = g.translation(in: turner)
        let x = slack.x + d.x, down = slack.y + d.y
        let y = down < 0 ? Motion.rubber(down, limit: 120) : down
        // It comes away at once, and less the further it goes.
        let far = min(max(y, 0) / (turner.bounds.height * 0.55), 1), s = 1 - 0.44 * far * (2 - far)
        page.transform = CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: (down < 0 ? x * 0.3 : x) + grip.x * (1 - s), ty: y + grip.y * (1 - s))
        let p = min(max(y, 0) / 180, 1)
        if viewing.pull != p { viewing.pull = p }
        page.lifted = min(p * 2.5, 1)
    }

    private func putBack(_ page: PhotoPage, _ v: CGPoint) {
        let away = page.transform.ty
        withAnimation(Motion.settle) { viewing.pull = 0 }
        let spring = Spring(duration: 0.38, bounce: Motion.isReduced ? 0 : 0.14)
        UIView.animate(springDuration: spring.duration, bounce: spring.bounce, initialSpringVelocity: abs(away) > 1 ? min(max(-v.y / away, -20), 20) : 0,
                       options: [.allowUserInteraction]) { page.transform = .identity; page.lifted = 0 } completion: { [weak self] done in
            if done { self?.actions.pulling(false) }
        }
        Feedback.land(in: Motion.contact(spring))
    }

    private func leave(_ page: PhotoPage, _ v: CGPoint) {
        isUserInteractionEnabled = false
        // The finger's own directions, on the screen.
        let on = v.applying(CGAffineTransform(rotationAngle: viewing.turned ? angle : 0))
        let flight = self.flight(velocity: CGSize(width: on.x, height: on.y))
        withAnimation(Motion.fade) { viewing.pull = 1 }
        actions.close(flight)
        page.photoIsHidden = flight != nil
    }

    /// The photo as it is now, to go on from here on its own.
    func flight(velocity: CGSize = .zero) -> PhotoFlight? {
        putDown()
        guard let page, let item, let image = prints[ObjectIdentifier(page)] ?? page.image else { return nil }
        return PhotoFlight(id: item.id, image: image, frame: place(of: page).frame, velocity: velocity, lifted: page.lifted, corner: page.corner, turn: lying)
    }

    /// Where a page's photo is on the screen now, as if it weren't turned, and how it's turned.
    func place(of page: PhotoPage) -> (frame: CGRect, turn: CGFloat) {
        let f = page.photoOnScreen
        // Lying on its side, it's as wide on the screen as it is high.
        return (lying == 0 ? f : CGRect(x: f.midX - f.height / 2, y: f.midY - f.width / 2, width: f.height, height: f.width), lying)
    }

    /// Closed with the button: it goes from where it is.
    func close() {
        let flight = Motion.isReduced ? nil : flight()
        isUserInteractionEnabled = false
        actions.close(flight)
        page?.photoIsHidden = flight != nil
    }

    // MARK: without its film

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began: actions.compare(true)
        case .ended, .cancelled, .failed: actions.compare(false)
        default: break
        }
    }

    // MARK: deleted, put back, developed

    /// The open photo has been deleted: it falls out of sight, and the next one comes in from the side.
    func drop() {
        guard let page, let image = page.image else { return }
        let ghost = UIImageView(image: image)
        ghost.contentMode = .scaleAspectFill; ghost.clipsToBounds = true
        ghost.frame = page.photoOnScreen
        addSubview(ghost)
        page.photoIsHidden = true
        entrance = CGVector(dx: 0.6, dy: 0)
        UIView.animate(withDuration: Motion.isReduced ? 0.2 : 0.34, delay: 0, options: .curveEaseIn) {
            ghost.alpha = 0
            if !Motion.isReduced { ghost.transform = CGAffineTransform(translationX: 0, y: self.bounds.height * 0.45).scaledBy(x: 0.66, y: 0.66).rotated(by: 0.16) }
        } completion: { _ in ghost.removeFromSuperview() }
    }

    #if DEBUG
    func posePull(_ y: CGFloat) {
        guard let page else { return }
        page.transform = CGAffineTransform(translationX: 24, y: y).scaledBy(x: 0.8, y: 0.8)
        viewing.pull = min(y / 180, 1); actions.pulling(true)
    }
    #endif

    private func fillTray(_ page: PhotoPage) {
        guard !page.subviews.contains(where: { $0 is TrayHolder }) else { return }
        let tray = TrayModel()
        developed = tray
        page.addSubview(TrayHolder(tray, frame: home))
    }

    /// The photo that was in the tray has landed on the roll: it comes up right there.
    private func land(as id: String) {
        guard let page = pages.removeValue(forKey: Self.tray), let tray = developed, let item = items.first(where: { $0.id == id }) else { return }
        if let other = pages[id] { letGo(of: other) }
        pages[id] = page
        developed = nil
        let key = ObjectIdentifier(page)
        loaded[key] = item
        loading[key] = Task { [weak self, weak page, roll] in
            async let size = Task.detached(priority: .userInitiated) { PhotoPager.pixelSize(item.url) }.value
            let image = await roll.thumbnail(for: item, maxPixel: 2400), pixels = await size
            guard !Task.isCancelled, let self, let page, let image else { return }
            tray.develop(image)
            Feedback.developing()
            try? await Task.sleep(for: .seconds(Motion.isReduced ? 0.4 : 2.65))
            guard !Task.isCancelled else { return }
            self.loading[key] = nil; self.prints[key] = image
            page.show(image)
            if let pixels { page.pixels = pixels }
            page.subviews.compactMap { $0 as? TrayHolder }.forEach { $0.removeFromSuperview() }
            Feedback.developed()
            self.turn()
        }
    }

    func showPlain(_ image: UIImage?, opening: CGRect) { page?.showPlain(image, opening: opening) }
}

/// The open photo while it's being turned with the phone. Core Animation carries it, each part on a spring of its own.
@MainActor
final class PhotoSwing {
    private let card = UIView(), photo = UIImageView()
    private var landed: DispatchWorkItem?
    /// When it's seen to have its new size.
    static let contact = 0.34

    init(_ image: UIImage, from: CGRect, turn: CGFloat, in view: UIView) {
        card.isUserInteractionEnabled = false
        photo.image = image; photo.contentMode = .scaleAspectFill; photo.clipsToBounds = true
        photo.layer.minificationFilter = .trilinear
        card.addSubview(photo); view.addSubview(card)
        card.layer.position = CGPoint(x: from.midX, y: from.midY)
        photo.bounds.size = from.size; photo.center = .zero
        card.layer.setValue(turn, forKeyPath: "transform.rotation.z")
    }

    /// Where it's seen to be, as if it weren't turned, and how far it is.
    var now: (CGRect, CGFloat) {
        let c = card.layer.presentation() ?? card.layer, p = photo.layer.presentation() ?? photo.layer, s = p.bounds.size
        return (CGRect(x: c.position.x - s.width / 2, y: c.position.y - s.height / 2, width: s.width, height: s.height), c.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0)
    }

    func go(to place: CGRect, turn: CGFloat, landed done: @escaping () -> Void) {
        func spring(_ layer: CALayer, _ key: String, _ to: Any, _ duration: Double, _ bounce: Double) {
            let a = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
            a.keyPath = key; a.fromValue = layer.value(forKeyPath: key); a.toValue = to
            a.duration = a.settlingDuration
            layer.setValue(to, forKeyPath: key)
            layer.add(a, forKey: key)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        spring(card.layer, "transform.rotation.z", turn, 0.48, 0.24)
        spring(card.layer, "position", CGPoint(x: place.midX, y: place.midY), 0.44, 0.10)
        spring(photo.layer, "bounds.size", place.size, 0.44, 0.10)
        let dip = CAKeyframeAnimation(keyPath: "transform.scale")
        dip.values = [1, 0.93, 1.012, 1]; dip.keyTimes = [0, 0.28, 0.72, 1]
        dip.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        dip.duration = 0.52
        photo.layer.add(dip, forKey: "dip")
        CATransaction.commit()
        let work = DispatchWorkItem(block: done)
        landed = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60, execute: work)
    }

    func end() { landed?.cancel(); card.removeFromSuperview() }
}

extension UIScrollView {
    /// iOS softens the top edge of whatever scrolls. A photo is never to be softened; turned on its side, half of it was.
    func plainEdges() {
        if #available(iOS 26, *) { for edge in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { edge.isHidden = true } }
    }
}

private extension UIView {
    /// All of it, wherever it's scrolled to.
    var whole: CGRect { CGRect(origin: .zero, size: bounds.size) }
}

extension Motion {
    /// Something large finding its new place after a tap: no overshoot. The same on the photo (UIKit) as on what's round it.
    static let settleTime = 0.32
    static let settle = Animation.spring(duration: settleTime, bounce: 0)
}

/// `PhotoPages` on the screen. Its own view, so that only it is redrawn when a quick picture comes in.
struct PhotoPagesView: View {
    @Environment(AppModel.self) private var model
    let viewing: Viewing
    let preview: EditPreview
    let open: String
    let area: CGRect
    let actions: PhotoPages.Actions

    var body: some View {
        let quick = preview.frame.flatMap { id in preview.image.map { (id, $0) } }
        Holder(stage: model.stage, viewing: viewing, roll: model.roll, items: model.roll.items, tray: open == PhotoPages.tray || model.isDeveloping, open: open, area: area,
               angle: Self.held(model), quick: quick, busy: model.isDeveloping(open), actions: actions)
    }

    /// How the phone is held, in radians.
    static func held(_ model: AppModel) -> CGFloat { pose ?? model.orientation.angle.radians }

    /// "-turn 90": as if the phone were held sideways.
    static var pose: CGFloat? {
        #if DEBUG
        let d = UserDefaults.standard.double(forKey: "turn")
        return d == 0 ? nil : d * .pi / 180
        #else
        nil
        #endif
    }

    private struct Holder: UIViewRepresentable {
        let stage: PhotoStage, viewing: Viewing, roll: RollStore, items: [RollItem], tray: Bool, open: String, area: CGRect, angle: CGFloat
        let quick: (String, UIImage)?, busy: Bool, actions: PhotoPages.Actions

        func makeUIView(context: Context) -> PhotoPages {
            let v = PhotoPages(viewing: viewing, roll: roll)
            stage.pages = v
            return v
        }
        func updateUIView(_ v: PhotoPages, context: Context) {
            v.actions = actions
            v.update(items: items, tray: tray, open: open, area: area, angle: angle, quick: quick, busy: busy)
        }
    }
}

import AVFoundation
import SwiftUI

/// A picture on its own, to zoom into: pinch, or double-tap a point and back.
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage?
    @Binding var zoomed: Bool

    func makeUIView(context: Context) -> PhotoPage {
        let page = PhotoPage()
        page.fillsItself = true
        return page
    }

    func updateUIView(_ page: PhotoPage, context: Context) {
        page.zoomChanged = { [weak page] in
            guard let now = page?.isZoomed, now != zoomed else { return }
            zoomed = now
        }
        if let image { page.show(image) }
    }
}

/// One photo that can be zoomed into. At rest it's fitted in `home`; larger than that, it may cover `room`.
final class PhotoPage: UIScrollView, UIScrollViewDelegate {
    /// What's zoomed: the print, and over it the same photo without its film.
    private final class Sheet: UIView {
        let print = UIImageView(), plain = UIImageView()
        private let shade = PhotoShade()
        /// Off the page, 0…1: there's a shadow under it, and its corners soften.
        var lifted: CGFloat = 0 {
            didSet {
                guard lifted != oldValue else { return }
                shade.alpha = lifted
                for v in [shade, print, plain] { v.layer.cornerRadius = corner }
            }
        }
        var corner: CGFloat { 16 * lifted }
        /// Where the photo is inside the print's border, as fractions of the print.
        var opening = CGRect(x: 0, y: 0, width: 1, height: 1) { didSet { setNeedsLayout() } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(shade)
            shade.alpha = 0
            for v in [print, plain] { v.contentMode = .scaleAspectFill; v.clipsToBounds = true; v.layer.cornerCurve = .continuous; addSubview(v) }
            plain.alpha = 0
        }
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            shade.frame = bounds.insetBy(dx: min(1, bounds.width / 2), dy: min(1, bounds.height / 2))
            for case let v as UIImageView in subviews where v !== plain { v.frame = bounds }
            plain.frame = CGRect(x: opening.minX * bounds.width, y: opening.minY * bounds.height,
                                 width: opening.width * bounds.width, height: opening.height * bounds.height)
        }
    }

    private let sheet = Sheet()
    /// It's the size of its view, with nothing round it.
    var fillsItself = false
    private(set) var home = CGRect.zero
    private var room = CGRect.zero
    /// The whole print in pixels, however large the picture shown is: what 1:1 is measured by.
    var pixels = CGSize.zero { didSet { limit() } }

    /// Zooming in is about to start; it's on its way back to fitting; it changed.
    var zoomStarts: (() -> Void)?, zoomStops: (() -> Void)?, zoomChanged: (() -> Void)?
    let doubleTap = UITapGestureRecognizer()
    private var arranging = false, travelling = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1; maximumZoomScale = 4
        showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .normal
        clipsToBounds = false
        scrollsToTop = false
        plainEdges()
        addSubview(sheet)
        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(doubleTapped))
        addGestureRecognizer(doubleTap)
        pinchGestureRecognizer?.addTarget(self, action: #selector(pinched))
    }
    required init?(coder: NSCoder) { nil }

    var isZoomed: Bool { zoomScale > 1.01 }
    var image: UIImage? { sheet.print.image }
    /// The photo where it is now, in this view's window.
    var photoOnScreen: CGRect { sheet.convert(sheet.bounds, to: nil) }
    var photoIsHidden: Bool { get { sheet.isHidden } set { sheet.isHidden = newValue } }
    /// How far a finger has lifted it off the page, 0…1.
    var lifted: CGFloat { get { sheet.lifted } set { sheet.lifted = newValue } }
    /// How round its corners are seen to be.
    var corner: CGFloat { sheet.corner * transform.a }
    /// How large it's shown: 1 is one pixel of the print on one of the screen's.
    var magnification: CGFloat { pixels.width > 0 ? sheet.frame.width * traitCollection.displayScale / pixels.width : 0 }
    /// Pixels across the photo as it's shown.
    var pixelsAcross: CGFloat { sheet.frame.width * traitCollection.displayScale }

    // MARK: the picture

    /// `fading`: it's the same photo printed differently, so one becomes the other; its shape may have changed with it.
    func show(_ image: UIImage, fading: Bool = false) {
        guard let old = sheet.print.image else { sheet.print.image = image; reshape(); return }
        guard old !== image else { return }
        sheet.print.image = image
        let reshaped = abs(old.size.width / old.size.height - image.size.width / image.size.height) > 0.004
        guard fading, window != nil else { if reshaped { reshape() }; return }
        let ghost = UIImageView(image: old)
        ghost.contentMode = .scaleAspectFill; ghost.clipsToBounds = true
        ghost.frame = sheet.bounds
        sheet.insertSubview(ghost, aboveSubview: sheet.print)
        UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { ghost.alpha = 0 } completion: { _ in ghost.removeFromSuperview() }
        if reshaped { Self.move { self.reshape(); self.sheet.layoutIfNeeded() } }
    }

    func clear() {
        sheet.print.image = nil; sheet.plain.image = nil; sheet.plain.alpha = 0
        sheet.isHidden = false; sheet.lifted = 0; pixels = .zero
        reshape()
    }

    /// The photo without its film, for as long as it's asked for. `opening`: where it belongs in the print.
    func showPlain(_ image: UIImage?, opening: CGRect) {
        if let image { sheet.plain.image = image; sheet.opening = opening; UIView.performWithoutAnimation { sheet.layoutIfNeeded() } }
        UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.sheet.plain.alpha = image == nil ? 0 : 1 }
    }

    private func reshape() { place(); limit() }

    /// Back to fitting, at once and without telling anyone.
    func fit() { place() }

    // MARK: its place

    /// Moves it to a new resting place. While it's zoomed what's on screen stays as it is, and only where it goes back to changes.
    func arrange(home new: CGRect, room: CGRect) {
        self.room = room
        guard isZoomed else { home = new; place(); return }
        guard new != home else { inset(); return }
        let scale = zoomScale, before = sheet.bounds.width, offset = contentOffset
        arranging = true
        zoomScale = 1
        home = new
        sheet.frame = CGRect(origin: .zero, size: fitted); contentSize = fitted
        limit()
        zoomScale = min(max(scale * before / max(fitted.width, 1), 1), maximumZoomScale)
        arranging = false
        inset()
        contentOffset = within(offset)
    }

    private var fitted: CGSize {
        guard let size = sheet.print.image?.size, size.width > 0, size.height > 0, home.width > 0, home.height > 0 else { return .zero }
        return AVMakeRect(aspectRatio: size, insideRect: home).size
    }

    private func place() {
        arranging = true
        if zoomScale != 1 { zoomScale = 1 }
        let size = fitted
        sheet.frame = CGRect(origin: .zero, size: size)
        sheet.layoutIfNeeded()          // now, along with the page: left for later, the picture itself was there at once
        contentSize = size
        arranging = false
        // Without a photo there's nothing to centre: what's laid on the page instead is placed as on any view.
        if size == .zero { contentInset = .zero } else { inset() }
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    /// Keeps it in the middle of the space it has, and its edges from coming inside that when it's larger. The space grows from `home` to
    /// `room` with it.
    private func inset() {
        let grown = min(max((zoomScale - 1) / 0.5, 0), 1)
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * grown }
        let left = between(home.minX, room.minX), right = between(home.maxX, room.maxX)
        let top = between(home.minY, room.minY), bottom = between(home.maxY, room.maxY)
        let x = max(0, (right - left - contentSize.width) / 2), y = max(0, (bottom - top - contentSize.height) / 2)
        let new = UIEdgeInsets(top: top + y, left: left + x, bottom: bounds.height - bottom + y, right: bounds.width - right + x)
        if new != contentInset { contentInset = new }
    }

    private func within(_ p: CGPoint) -> CGPoint {
        let x = -contentInset.left, y = -contentInset.top
        return CGPoint(x: min(max(p.x, x), max(x, contentSize.width + contentInset.right - bounds.width)),
                       y: min(max(p.y, y), max(y, contentSize.height + contentInset.bottom - bounds.height)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fillsItself, bounds.size != home.size { arrange(home: CGRect(origin: .zero, size: bounds.size), room: CGRect(origin: .zero, size: bounds.size)) }
    }

    // MARK: zoom

    /// The zoom at which the print is shown 1:1.
    private var oneToOne: CGFloat { sheet.bounds.width > 0 && pixels.width > 0 ? pixels.width / (sheet.bounds.width * traitCollection.displayScale) : 0 }
    private func limit() { maximumZoomScale = max(oneToOne * 2, 3) }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet.print.image == nil ? nil : sheet }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { hold(); zoomStarts?() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { hold() }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !arranging else { return }
        inset()
        zoomChanged?()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        // Close to 1:1 or 2:1 is meant to be that: then a pixel of the photo is a whole number of the screen's.
        for step in [oneToOne, oneToOne * 2] where step > 1.05 && scale != step && abs(scale / step - 1) < 0.09 {
            let middle = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            zoom(to: step, keeping: sheetPoint(middle), at: middle)
            Feedback.click(.rest)
            return
        }
        zoomChanged?()
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .ended || g.state == .cancelled, zoomScale < 1.02 { zoomStops?() }
    }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        toggleZoom(at: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY))
    }

    /// In to 1:1 at a point of this view, or back out.
    func toggleZoom(at spot: CGPoint, animated: Bool = true) {
        guard sheet.print.image != nil else { return }
        if isZoomed {
            zoomStops?()
            let work = { self.place(); self.zoomChanged?() }
            animated ? travel(work) : work()
        } else {
            let unit = aim.flatMap { Date().timeIntervalSince($0.at) < 0.5 ? $0.unit : nil } ?? unitPoint(spot)
            aim = nil
            zoomStarts?()
            let point = CGPoint(x: unit.x * sheet.bounds.width, y: unit.y * sheet.bounds.height)
            zoom(to: oneToOne > 1.6 ? oneToOne : 2.5, keeping: point, at: spot, animated: animated)
        }
    }

    /// Remembers what was under the finger: the first tap of a double tap moves the photo before the second lands.
    func aim(at spot: CGPoint) {
        guard !isZoomed, sheet.bounds.width > 0 else { return }
        aim = (unitPoint(spot), Date())
    }
    private var aim: (unit: CGPoint, at: Date)?

    private func unitPoint(_ spot: CGPoint) -> CGPoint {
        let p = sheetPoint(spot)
        return CGPoint(x: p.x / max(sheet.bounds.width, 1), y: p.y / max(sheet.bounds.height, 1))
    }

    private func sheetPoint(_ spot: CGPoint) -> CGPoint {
        let p = sheet.convert(CGPoint(x: spot.x + bounds.minX, y: spot.y + bounds.minY), from: self)
        return CGPoint(x: min(max(p.x, 0), sheet.bounds.width), y: min(max(p.y, 0), sheet.bounds.height))
    }

    private func zoom(to scale: CGFloat, keeping point: CGPoint, at spot: CGPoint, animated: Bool = true) {
        let work = {
            self.zoomScale = scale
            self.inset()
            self.contentOffset = self.within(CGPoint(x: point.x * scale - spot.x, y: point.y * scale - spot.y))
            self.zoomChanged?()
        }
        animated ? travel(work) : work()
    }

    private func travel(_ work: @escaping () -> Void) {
        guard !Motion.isReduced else {
            UIView.transition(with: self, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: work)
            return
        }
        travelling = true
        Self.move(work) { self.travelling = false }
    }

    /// Touched while it's on its way: it stops where it's seen to be.
    private func hold() {
        guard travelling, let seen = layer.presentation(), let photo = sheet.layer.presentation() else { return }
        travelling = false
        let origin = seen.bounds.origin, scale = photo.affineTransform().a
        for l in [layer, sheet.layer] { l.removeAllAnimations() }
        zoomScale = min(max(scale, 1), maximumZoomScale)
        inset()
        contentOffset = origin
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        // Fitted, there's nowhere to go: one finger turns the page or pulls the photo off it.
        if g === panGestureRecognizer, g.numberOfTouches < 2, !isZoomed { return false }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// `Motion.settle` for UIKit, so that both arrive together. With Reduce Motion as short as can be, but never from one moment to the next.
    static func move(in seconds: Double? = nil, _ work: @escaping () -> Void, done: @escaping () -> Void = {}) {
        UIView.animate(springDuration: seconds ?? (Motion.isReduced ? 0.22 : Motion.settleTime), bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: work) { _ in done() }
    }
}

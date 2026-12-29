import AVFoundation
import SwiftUI
import UIKit

/// Where photos are on screen, and what carries one from where it lives to the whole screen and back. All in the screen's coordinates.
@MainActor @Observable
final class PhotoStage {
    /// The roll's thumbnail beside the shutter.
    @ObservationIgnored var thumb = CGRect.zero
    /// What the photo will hold, in the finder.
    @ObservationIgnored var gate = CGRect.zero
    /// Counts what has dropped into the roll's thumbnail: it's felt, each time.
    private(set) var caught = 0
    /// Where the viewer shows photos (they're fitted inside it). Watched: the first time a photo is opened it isn't known yet, and what covers that place
    /// covered the controls as well until the photo had landed.
    var viewer = CGRect.zero
    /// The roll, while it's open.
    @ObservationIgnored weak var grid: PhotoGridView?
    /// The viewer's pages, while they're there.
    @ObservationIgnored weak var pages: PhotoPages?
    /// The photos in sight on the roll, by id.
    var cells: [String: CGRect] { grid?.inSight ?? [:] }

    @ObservationIgnored private var flying: [String: Flight] = [:]

    func isFlying(_ id: String) -> Bool { flying[id] != nil }

    /// How a photo sits in the viewer.
    static func fit(_ size: CGSize, in room: CGRect) -> CGRect {
        size.width > 0 && size.height > 0 && room.width > 0 ? AVMakeRect(aspectRatio: size, insideRect: room) : room
    }

    /// Wide enough to fill the screen when the phone is held sideways.
    static func isWide(_ size: CGSize) -> Bool { size.width > size.height * 1.05 }

    /// Where photos go on a screen held sideways: as wide as this one is tall, clear of the camera's island.
    static func sideways(_ screen: CGSize, safe: UIEdgeInsets) -> CGRect {
        CGRect(x: 0, y: 0, width: screen.height, height: screen.width).insetBy(dx: max(safe.top, safe.bottom), dy: 0)
    }

    /// How a photo sits on the screen when it's turned with the phone: its own size, about the middle it's turned round.
    static func turned(_ size: CGSize, on screen: CGSize, safe: UIEdgeInsets) -> CGRect {
        let s = fit(size, in: sideways(screen, safe: safe)).size
        return CGRect(x: (screen.width - s.width) / 2, y: (screen.height - s.height) / 2, width: s.width, height: s.height)
    }
    static func turned(_ size: CGSize) -> CGRect { window.map { turned(size, on: $0.bounds.size, safe: $0.safeAreaInsets) } ?? .zero }

    /// Lifts a photo off whatever shows it now. It hangs there, over everything, until it's told where to go, and its place on the roll is empty. One
    /// already in the air is taken from where it is.
    func lift(_ photo: PhotoFlight) {
        if let up = flying[photo.id] { up.freed(photo.velocity); return }
        guard let window = Self.window, photo.frame.width > 0 else { return }
        flying[photo.id] = Flight(photo, in: window)
        grid?.set(photo.id, away: true)
    }

    /// Sends a lifted photo somewhere, keeping its speed. `onRoll`: to its place on the roll, which may be scrolled meanwhile. It's taken down when it's
    /// there, unless it's to `stay` until `land`. `turn`: how it lies there, in radians; `place` is as if it weren't turned. Returns how long until it gets there; it settles a little longer.
    @discardableResult
    func send(_ id: String, to place: CGRect, corner: CGFloat = 0, turn: CGFloat = 0, by carry: Carry, onRoll: Bool = false, stay: Bool = false,
              landed: @escaping () -> Void = {}) -> Double {
        guard let flight = flying[id] else { landed(); return 0 }
        flight.go(to: place, corner: corner, turn: turn, by: carry, scroll: onRoll ? grid?.scrolled : nil) { [weak self] in
            if !stay, self?.flying[id] === flight { self?.land(id) }
            landed()
        }
        return Motion.contact(carry.spring)
    }

    /// A sharper picture of a photo that's in the air.
    func sharpen(_ id: String, _ image: UIImage) { flying[id]?.photo.image = image }

    /// Takes a photo down: what it was carried to shows it now. However a flight ends it ends here, or the photo's place on the roll would stay empty.
    func land(_ id: String, softly: Bool = true) {
        guard let flight = flying.removeValue(forKey: id) else { return }
        flight.freed(.zero)
        grid?.set(id, away: false)
        guard softly else { flight.board.removeFromSuperview(); return }
        UIView.animate(withDuration: 0.12) { flight.board.alpha = 0 } completion: { _ in flight.board.removeFromSuperview() }
    }

    /// A finger wants the photo while it's still on its way to the viewer. Its page goes with the finger at once, without its photo: that closes in on it from
    /// the air, wherever the page is by then, and becomes the page's own when they meet.
    func hurry(_ id: String) {
        guard let flight = flying[id], let page = pages?.page, let pages else { land(id); return }
        page.photoIsHidden = true
        flight.close(in: { [weak pages, weak page] in page.flatMap { $0.image == nil ? nil : pages?.place(of: $0) } }) { [weak self, weak page] in
            page?.photoIsHidden = false
            if self?.flying[id] === flight { self?.land(id, softly: false) }
        }
    }

    /// The frame that was just exposed goes from the finder into the roll. `closing`: the shutter's curtain is coming down, and it leaves from under it.
    func windOn(closing: Bool) {
        guard !Motion.isReduced, gate.width > 0, thumb.width > 0, let window = Self.window else { return }
        let wait = closing ? ShotFlight.leaves : 0
        ShotFlight.fly(from: gate, to: thumb, corner: Radius.m, in: window, closing: closing)
        Feedback.caught(in: wait + ShotFlight.lasts)
        catches(in: wait + ShotFlight.lasts - 0.05)          // it takes a few frames to be seen
    }

    /// Something arrives in the thumbnail `seconds` from now.
    func catches(in seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { self.caught += 1 }
    }

    /// Another photo is coming up: any that's still in the air is put down at once, or it would lie on top of it.
    func clear(for id: String) {
        for other in flying.keys where other != id { land(other) }
    }

    func scrolled(to y: CGFloat) { for flight in flying.values { flight.scrolled(to: y) } }

    private static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow
    }
}

/// A photo let go of in the viewer: what it looked like, where it was, and how fast it was going. All in the screen's coordinates.
struct PhotoFlight {
    let id: String
    let image: UIImage
    let frame: CGRect
    var velocity = CGSize.zero
    /// How far a finger had lifted it off its page, 0…1, and how round its corners were.
    var lifted: CGFloat = 0
    var corner: CGFloat = 0
    /// Turned on its middle, in radians. `frame` is as if it weren't.
    var turn: CGFloat = 0
}

/// How a photo travels.
enum Carry {
    /// From where it lives to the whole screen; back by a button; let go of by a finger, when it lies down a little crooked and is straight a moment later.
    case up, back, dropped

    /// With Reduce Motion only what a finger let go of still travels, to finish what the finger began: shorter, and straight to its place.
    @MainActor var spring: Spring {
        if Motion.isReduced { return Spring(duration: 0.32, bounce: 0) }
        return switch self {
        case .up: Spring(duration: 0.4, bounce: 0.06)
        case .back: Spring(duration: 0.38, bounce: 0)
        case .dropped: Spring(duration: 0.40, bounce: 0.06)
        }
    }
}

/// A photo in the air. Core Animation carries it, so it stays smooth while the screen underneath is being built, and touches go through it.
@MainActor
private final class Flight {
    let board = UIView()
    let photo = UIImageView()
    /// What moves: the photo, and its shadow on what's underneath.
    private let card = UIView(), shade = PhotoShade()
    private var from: CGRect, to: CGRect
    private var speed: CGSize
    private var began = CACurrentMediaTime()
    private var spring = Spring(duration: 0.42, bounce: 0)
    private var work: [UIViewPropertyAnimator] = []
    private var scroll: CGFloat?
    private var chase: Chase?

    init(_ p: PhotoFlight, in window: UIWindow) {
        from = p.frame; to = p.frame; speed = p.velocity
        board.frame = window.bounds
        board.isUserInteractionEnabled = false
        board.accessibilityElementsHidden = true
        card.frame = p.frame
        for v in [shade, photo] { v.frame = v === shade ? card.bounds.insetBy(dx: 1, dy: 1) : card.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; card.addSubview(v) }
        photo.image = p.image
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerCurve = .continuous
        photo.layer.minificationFilter = .trilinear         // a large picture drawn small: it would glitter on the way
        round(p.corner)
        shade.alpha = p.lifted
        card.transform = CGAffineTransform(rotationAngle: p.turn)
        board.addSubview(card)
        window.addSubview(board)
    }

    private func round(_ corner: CGFloat) { photo.layer.cornerRadius = corner; shade.layer.cornerRadius = corner }

    /// Where it is and how fast it's going, worked out rather than looked up: it has to be right when it's caught half-way.
    private func now() -> (frame: CGRect, speed: CGSize) {
        guard !work.isEmpty else { return (from, speed) }
        let t = CACurrentMediaTime() - began
        func at(_ a: CGFloat, _ b: CGFloat, _ v: CGFloat) -> (CGFloat, CGFloat) {
            (CGFloat(spring.value(fromValue: Double(a), toValue: Double(b), initialVelocity: Double(v), time: t)),
             CGFloat(spring.velocity(fromValue: Double(a), toValue: Double(b), initialVelocity: Double(v), time: t)))
        }
        let x = at(from.midX, to.midX, speed.width), y = at(from.midY, to.midY, speed.height)
        let w = max(1, at(from.width, to.width, 0).0), h = max(1, at(from.height, to.height, 0).0)
        return (CGRect(x: x.0 - w / 2, y: y.0 - h / 2, width: w, height: h), CGSize(width: x.1, height: y.1))
    }

    func go(to place: CGRect, corner: CGFloat, turn: CGFloat, by carry: Carry, scroll: CGFloat?, landed: @escaping () -> Void) {
        var (start, speed) = now()
        start = start.offsetBy(dx: 0, dy: board.transform.ty)
        stop()
        card.layer.removeAnimation(forKey: "crook")
        board.transform = .identity
        self.scroll = scroll
        spring = carry.spring
        (from, to, self.speed, began) = (start, place, speed, CACurrentMediaTime())
        card.bounds.size = start.size
        card.center = CGPoint(x: start.midX, y: start.midY)
        // Over the roll it's above it from the start, and it's down when it's there.
        if carry != .up { shade.alpha = max(shade.alpha, 0.7) }

        func part(_ v: CGFloat, _ way: CGFloat) -> CGFloat { abs(way) < 1 ? 0 : max(-40, min(40, v / way)) }
        let v = CGVector(dx: part(speed.width, place.midX - start.midX), dy: part(speed.height, place.midY - start.midY))
        let move = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(duration: spring.duration, bounce: spring.bounce, initialVelocity: v))
        move.addAnimations { self.card.center = CGPoint(x: place.midX, y: place.midY) }
        let size = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(duration: spring.duration, bounce: spring.bounce, initialVelocity: .zero))
        size.addAnimations { self.card.bounds.size = place.size; self.round(corner); self.shade.alpha = carry == .up ? 1 : 0 }
        if carry == .dropped, !Motion.isReduced { crook(speed.width != 0 ? speed.width : place.midX - start.midX) }
        let level = UIViewPropertyAnimator(duration: 0, timingParameters: UISpringTimingParameters(duration: spring.duration, bounce: 0, initialVelocity: .zero))
        level.addAnimations { self.card.transform = CGAffineTransform(rotationAngle: turn) }
        move.addCompletion { end in if end == .end { landed() } }
        work = [move, size, level]
        work.forEach { $0.startAnimation() }
    }

    /// Closes in on something that moves, evenly, and is with it after a fifth of a second. `target` is nil for as long as there's nothing to become.
    func close(in target: @escaping () -> (frame: CGRect, turn: CGFloat)?, met: @escaping () -> Void) {
        let start = now().frame, lay = card.layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0, round = photo.layer.presentation()?.cornerRadius ?? 0
        stop()
        var last = start
        card.transform = .identity; card.frame = start; card.transform = CGAffineTransform(rotationAngle: lay); self.round(round)
        (from, speed) = (start, .zero)
        chase = Chase { [weak self] t in
            guard let self else { return }
            let there = target(), x = min(t / 0.2, 1), k = x * x * (3 - 2 * x), to = there?.frame ?? last
            last = to
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
            let w = mix(start.width, to.width), h = mix(start.height, to.height)
            card.bounds.size = CGSize(width: w, height: h)
            card.center = CGPoint(x: mix(start.midX, to.midX), y: mix(start.midY, to.midY))
            card.transform = CGAffineTransform(rotationAngle: mix(lay, there?.turn ?? lay))
            from = CGRect(x: card.center.x - w / 2, y: card.center.y - h / 2, width: w, height: h)
            // Its page may be gone by now, or have another photo: then it isn't to hang here for good.
            if x == 1, there != nil || t > 0.6 { stop(); met() }
        }
    }

    /// Let go of before it was with its page: it goes on from where it is, as fast as the finger went.
    func freed(_ v: CGSize) {
        guard chase != nil else { return }
        stop(); speed = v
    }

    private func stop() {
        chase?.end(); chase = nil
        work.forEach { $0.stopAnimation(true) }
        work = []
    }

    /// A print that's let go of turns a little the way it's thrown, and straightens as it lies down.
    private func crook(_ way: CGFloat) {
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z"), lean = 0.10 * max(-1, min(1, way / 500))
        a.values = [0, lean, -0.22 * lean, 0]; a.keyTimes = [0, 0.32, 0.74, 1]
        a.timingFunctions = [.easeOut, .easeInEaseOut, .easeInEaseOut].map { CAMediaTimingFunction(name: $0) }
        a.duration = 0.44; a.isAdditive = true
        card.layer.add(a, forKey: "crook")
    }

    /// The roll moved under it: so does the place it's going to.
    func scrolled(to y: CGFloat) { if let scroll { board.transform.ty = scroll - y } }
}

/// Says at every frame how long it has been going.
@MainActor
private final class Chase {
    private var link: CADisplayLink?, began: CFTimeInterval?
    private let step: (Double) -> Void
    init(_ step: @escaping (Double) -> Void) {
        self.step = step
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ l: CADisplayLink) {
        began = began ?? l.timestamp
        step(l.targetTimestamp - (began ?? l.timestamp))
    }
    func end() { link?.invalidate(); link = nil }
}

/// The shadow of a photo that's off the page. Its `alpha` says how far.
final class PhotoShade: UIView {
    private let blur = UIView()
    /// How far the picture of it reaches past the photo, and where in it the stretching part begins.
    private static let reach: CGFloat = 60, side: CGFloat = 200

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        blur.frame = bounds.insetBy(dx: -Self.reach, dy: -Self.reach)
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        blur.layer.contents = Self.picture
        blur.layer.contentsCenter = CGRect(x: 0.495, y: 0.495, width: 0.01, height: 0.01)
        addSubview(blur)
    }
    required init?(coder: NSCoder) { nil }

    /// Drawn once and stretched: a live shadow is worked out again for every frame the photo changes its size in.
    private static let picture: CGImage? = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { r in
            r.cgContext.setShadow(offset: CGSize(width: 0, height: 14), blur: 44, color: UIColor.black.withAlphaComponent(0.6).cgColor)
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(x: reach, y: reach, width: side - 2 * reach, height: side - 2 * reach), cornerRadius: 12).fill()
        }.cgImage
    }()
}

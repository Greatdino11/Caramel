import AVFoundation
import SwiftUI
import UIKit

/// Where photos are on screen, and what carries one from where it lives to the whole screen and back. All in the screen's coordinates.
@MainActor @Observable
final class PhotoStage {
    /// The roll's thumbnail beside the shutter.
    @ObservationIgnored var thumb = CGRect.zero
    /// Where the viewer shows photos (they're fitted inside it). Watched: the first time a photo is opened it isn't known yet, and what covers that place
    /// covered the controls as well until the photo had landed.
    var viewer = CGRect.zero
    /// The roll, while it's open.
    @ObservationIgnored weak var grid: PhotoGridView?
    /// The photos in sight on the roll, by id.
    var cells: [String: CGRect] { grid?.inSight ?? [:] }

    @ObservationIgnored private var flying: [String: Flight] = [:]

    func isFlying(_ id: String) -> Bool { flying[id] != nil }

    /// How a photo sits in the viewer.
    static func fit(_ size: CGSize, in room: CGRect) -> CGRect {
        size.width > 0 && size.height > 0 && room.width > 0 ? AVMakeRect(aspectRatio: size, insideRect: room) : room
    }

    /// Lifts a photo off whatever shows it now. It hangs there, over everything, until it's told where to go, and its place on the roll is empty. One
    /// already in the air is taken from where it is.
    func lift(_ photo: PhotoFlight) {
        guard flying[photo.id] == nil, let window = Self.window, photo.frame.width > 0 else { return }
        flying[photo.id] = Flight(photo, in: window)
        grid?.set(photo.id, away: true)
    }

    /// Sends a lifted photo somewhere, keeping its speed. `onRoll`: to its place on the roll, which may be scrolled meanwhile. It's taken down when it's
    /// there, unless it's to `stay` until `land`. Returns how long until it gets there; it settles a little longer.
    @discardableResult
    func send(_ id: String, to place: CGRect, corner: CGFloat = 0, by carry: Carry, onRoll: Bool = false, stay: Bool = false,
              landed: @escaping () -> Void = {}) -> Double {
        guard let flight = flying[id] else { landed(); return 0 }
        flight.go(to: place, corner: corner, by: carry, scroll: onRoll ? grid?.scrolled : nil) { [weak self] in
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
        grid?.set(id, away: false)
        guard softly else { flight.board.removeFromSuperview(); return }
        UIView.animate(withDuration: 0.12) { flight.board.alpha = 0 } completion: { _ in flight.board.removeFromSuperview() }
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
}

/// How a photo travels.
enum Carry {
    /// From where it lives to the whole screen; back by a button; let go of by a finger, when it drops into its place: a shade past it, and up again.
    case up, back, dropped

    /// With Reduce Motion only what a finger let go of still travels, to finish what the finger began: shorter, and straight to its place.
    @MainActor var spring: Spring {
        if Motion.isReduced { return Spring(duration: 0.32, bounce: 0) }
        return switch self {
        case .up: Spring(duration: 0.4, bounce: 0.08)
        case .back: Spring(duration: 0.4, bounce: 0.12)
        case .dropped: Spring(duration: 0.42, bounce: 0.26)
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

    func go(to place: CGRect, corner: CGFloat, by carry: Carry, scroll: CGFloat?, landed: @escaping () -> Void) {
        var (start, speed) = now()
        start = start.offsetBy(dx: 0, dy: board.transform.ty)
        work.forEach { $0.stopAnimation(true) }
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
        move.addCompletion { end in if end == .end { landed() } }
        work = [move, size]
        work.forEach { $0.startAnimation() }
    }

    /// The roll moved under it: so does the place it's going to.
    func scrolled(to y: CGFloat) { if let scroll { board.transform.ty = scroll - y } }
}

/// The shadow of a photo that's off the page. Its `alpha` says how far.
final class PhotoShade: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.6; layer.shadowRadius = 22; layer.shadowOffset = CGSize(width: 0, height: 14)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { nil }
}

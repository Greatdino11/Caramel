import SwiftUI
import UIKit

/// The five boxes on their way from the camera to the page with your photo on every film, and back: each leaves its row, grows, and becomes its film's
/// picture. Core Animation carries them; under a finger they're simply put where they belong. All in the screen's coordinates.
@MainActor
final class FilmsBoard: UIView {
    /// Where each box is drawn in the row, with the room round it.
    var slots: [String: CGRect] = [:]
    /// Where each film's picture is on the page, from the page's corner; and where that corner is once the page is up.
    var cards: [String: CGRect] = [:]
    var corner = CGPoint.zero
    /// Each film's picture, or its box in the shade until there is one, just as the page shows it.
    var pictures: [String: UIImage] = [:]

    private var movers: [String: Mover] = [:]
    private static var faces: [String: UIImage] = [:], blanks: [String: UIImage] = [:], printed: [String: String] = [:]
    static let films = FilmStock.camera.map(\.id)
    /// They leave in pairs, the ones with the longest way first.
    static let waits = [0.06, 0.06, 0.085, 0.085, 0.11]
    /// When the last one's there, from the start; and back in the row.
    static let up = 0.48, down = 0.34
    /// How they and the page come down: with next to nothing left to go when they're taken for the real ones.
    static let home = Spring(duration: 0.30, bounce: 0.12)
    /// How large the type on the boxes is.
    var type = DynamicTypeSize.large

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }

    /// Draws what's printed on the boxes, before it's wanted.
    func prepare() {
        for film in FilmStock.camera {
            guard let slot = slots[film.id], slot.height > 0 else { continue }
            let card = cards[film.id]?.size ?? CGSize(width: 190, height: 190)
            let print = "\(type) \(slot.width) \(slot.height) \(card.width) \(card.height)"
            guard Self.printed[film.id] != print else { continue }
            Self.printed[film.id] = print
            let picture = ImageRenderer(content: FilmLabel(film: film, width: slot.width, bare: true).deckType().environment(\.dynamicTypeSize, type))
            picture.scale = 8
            Self.faces[film.id] = picture.uiImage
            let blank = ImageRenderer(content: UnprintedFilm(film: film).frame(width: card.width, height: card.height))
            blank.scale = 3
            Self.blanks[film.id] = blank.uiImage
        }
    }

    /// Whether there's anything to fly.
    var canFly: Bool { !Self.films.contains { slots[$0] == nil } && cards.count > 2 && window != nil }

    /// As it's drawn: what isn't on sits back a little.
    static func drawn(_ slot: CGRect, on: Bool) -> CGRect {
        let r = slot.insetBy(dx: 4, dy: 4)
        return on ? r : r.insetBy(dx: r.width * 0.025, dy: r.height * 0.025).offsetBy(dx: 0, dy: 1.5)
    }

    private func place(_ id: String, on: String, _ lift: Double, _ order: Int, over: CGFloat = 0) -> Pose? {
        guard let slot = slots[id].map({ Self.drawn($0, on: id == on) }) else { return nil }
        // One that has no picture in sight stays where it is, and goes out.
        guard let card = card(id) else { return Pose(rect: slot, corner: 12, picture: 0, shade: 0.24, ring: 0, seen: max(0, 1 - lift * 4)) }
        return Self.pose(from: slot, to: card, lift: lift, order: order, on: id == on, over: over)
    }

    private func card(_ id: String) -> CGRect? {
        guard let r = cards[id]?.offsetBy(dx: corner.x, dy: corner.y), r.minY < bounds.height, r.maxY > corner.y + 60 else { return nil }
        return r
    }

    struct Pose { var rect: CGRect, corner: CGFloat, picture: Double, shade: Double, ring: Double, seen = 1.0 }

    /// Where a box is while the page is `lift` of the way up. They fan out first, so that they travel in a curve, and leave one after the other.
    static func pose(from a: CGRect, to b: CGRect, lift: Double, order: Int, on: Bool, over: CGFloat = 0) -> Pose {
        let late = [0, 0, 0.05, 0.05, 0.10][min(order, 4)], q = min(1, max(0, (lift - late) / (1 - late)))
        func mix(_ x: CGFloat, _ y: CGFloat, _ t: Double) -> CGFloat { x + (y - x) * t }
        let size = CGSize(width: mix(a.width, b.width, pow(q, 1.2)), height: mix(a.height, b.height, pow(q, 1.2)))
        let middle = CGPoint(x: mix(a.midX, b.midX, 1 - pow(1 - q, 1.7)), y: mix(a.midY, b.midY, q) - over)
        return Pose(rect: CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height),
                    corner: mix(FilmLabel.corner, Radius.m, q), picture: min(1, max(0, (q - 0.35) / 0.35)), shade: on ? 0 : (1 - FilmFace.unlit) * (1 - q), ring: on ? 1 : 0)
    }

    /// Copies of the boxes, exactly where the boxes are; or, `up`, of the pictures.
    func begin(on: String, up: Bool) {
        prepare()
        for (i, id) in Self.films.enumerated() {
            let mover = movers[id] ?? { let m = Mover(); movers[id] = m; addSubview(m); return m }()
            mover.layer.zPosition = CGFloat(-i)         // the last ones pass behind the first
            mover.show(face: Self.faces[id], picture: pictures[id] ?? Self.blanks[id])
            if let p = place(id, on: on, up ? 1 : 0, i) { mover.set(p) }
        }
        isHidden = false
    }

    /// A finger has them: they stop where they are, and go to it from there.
    func catchThem() { for m in movers.values { m.stop() }; caught = CACurrentMediaTime() }
    private var caught = 0.0

    /// Under a finger. `over`: how far it's been pulled past its place.
    func follow(_ lift: Double, over: CGFloat, on: String) {
        let joins = CACurrentMediaTime() - caught < 0.15
        for (i, id) in Self.films.enumerated() { if let p = place(id, on: on, lift, i, over: over) { movers[id]?.set(p, softly: joins) } }
    }

    /// To the page, or home to the row. `thrown`: a finger let go of it: they go on from where they are, without setting off.
    func fly(up: Bool, on: String, thrown: Bool) {
        for (i, id) in Self.films.enumerated() {
            guard let mover = movers[id], let to = place(id, on: on, up ? 1 : 0, i) else { continue }
            mover.go(to, up: up, after: up && !thrown ? Self.waits[min(i, 4)] : 0, sets: up && !thrown)
        }
    }

    func end() {
        isHidden = true
        for m in movers.values { m.removeFromSuperview() }
        movers = [:]
    }
}

/// One box in the air: outside it goes sideways, inside up and in size, so that each has a spring of its own.
@MainActor
private final class Mover: UIView {
    private let body = UIView(), face = UIImageView(), shade = UIView(), picture = UIImageView(), ring = UIView()

    init() {
        super.init(frame: .zero)
        addSubview(body)
        face.contentMode = .scaleToFill             // from its own shape to the picture's: hidden by the picture before it's far
        picture.contentMode = .scaleAspectFill
        shade.backgroundColor = .black
        for v in [face, shade, picture] {
            v.clipsToBounds = true; v.layer.cornerCurve = .continuous
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.layer.minificationFilter = .trilinear
            body.addSubview(v)
        }
        ring.layer.borderWidth = 2; ring.layer.borderColor = UIColor(Theme.caramel).cgColor; ring.layer.cornerCurve = .continuous
        ring.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        body.addSubview(ring)
    }
    required init?(coder: NSCoder) { nil }

    func show(face f: UIImage?, picture p: UIImage?) { face.image = f; picture.image = p }

    private func across(_ p: FilmsBoard.Pose) { center = CGPoint(x: p.rect.midX, y: 0) }
    private func size(_ p: FilmsBoard.Pose) {
        body.bounds.size = p.rect.size
        for v in [face, shade, picture] { v.layer.cornerRadius = p.corner }
        // Round the box in the row, and a hair closer round the picture on the page.
        let out = 4 - 0.5 * p.picture
        ring.frame = body.bounds.insetBy(dx: -out, dy: -out); ring.layer.cornerRadius = p.corner + out
    }
    private func light(_ p: FilmsBoard.Pose) { picture.alpha = p.picture; shade.alpha = p.shade; ring.alpha = p.ring; alpha = p.seen }

    func set(_ p: FilmsBoard.Pose, softly: Bool = false) {
        let work = { self.across(p); self.body.center = CGPoint(x: 0, y: p.rect.midY); self.size(p); self.light(p) }
        if softly { UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: work) } else { UIView.performWithoutAnimation(work) }
    }

    /// Just where it's seen to be.
    func stop() {
        UIView.performWithoutAnimation {
            for v in [self, body, face, shade, picture, ring] {
                if let p = v.layer.presentation() {
                    v.layer.bounds = p.bounds; v.layer.position = p.position; v.layer.opacity = p.opacity; v.layer.cornerRadius = p.cornerRadius
                }
                v.layer.removeAllAnimations()
            }
        }
    }

    func go(_ p: FilmsBoard.Pose, up: Bool, after: Double, sets: Bool) {
        if sets {
            // It's cardboard: it leans into its way as it's lifted out of the row, and is level again well before it's there.
            let a = CAKeyframeAnimation(keyPath: "transform.rotation.z"), whole = after + 0.30, way = p.rect.midX - center.x
            a.values = [0, 0, 0.13 * max(-1, min(1, way / 90)), 0]; a.keyTimes = [0, NSNumber(value: after / whole), NSNumber(value: (after + 0.10) / whole), 1]
            a.timingFunctions = [.linear, .easeOut, .easeInEaseOut].map { CAMediaTimingFunction(name: $0) }
            a.duration = whole
            body.layer.add(a, forKey: "leans")
        }
        func spring(_ duration: Double, _ bounce: CGFloat, _ work: @escaping () -> Void) {
            UIView.animate(springDuration: duration, bounce: bounce, initialSpringVelocity: 0, delay: after, options: [.beginFromCurrentState], animations: work)
        }
        if up {
            spring(0.32, 0) { self.across(p) }
            spring(0.40, 0.10) { self.body.center = CGPoint(x: 0, y: p.rect.midY) }
            spring(0.40, 0) { self.size(p) }
            UIView.animate(withDuration: 0.14, delay: after + 0.09, options: [.curveEaseInOut, .beginFromCurrentState]) { self.light(p) }
        } else {
            spring(0.28, 0) { self.across(p) }
            spring(FilmsBoard.home.duration, FilmsBoard.home.bounce) { self.body.center = CGPoint(x: 0, y: p.rect.midY) }
            spring(FilmsBoard.home.duration, 0) { self.size(p) }
            UIView.animate(withDuration: 0.13, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) { self.light(p) }
        }
    }
}

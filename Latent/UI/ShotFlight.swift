import UIKit

/// The frame that was just exposed: a piece of film with nothing to be seen on it yet. It leaves the gate as the shutter closes and drops into the roll,
/// beside the shutter button. Core Animation carries it, so it's smooth however busy the camera is just then, and touches go through it.
@MainActor
enum ShotFlight {
    /// It leaves from under the shutter's curtain, while that's all the way down.
    nonisolated static let leaves = 0.055
    /// From the gate into the roll.
    nonisolated static let lasts = 0.40

    /// `closing`: the shutter's curtain comes down first. It's drawn here too, so that nothing the camera is busy with can leave it down.
    static func fly(from gate: CGRect, to slot: CGRect, corner: CGFloat, in window: UIWindow, closing: Bool) {
        let wait = closing ? leaves : 0
        let board = UIView(frame: window.bounds)
        board.isUserInteractionEnabled = false
        board.accessibilityElementsHidden = true
        let card = CALayer(), begins = CACurrentMediaTime() + wait
        card.contentsGravity = .resizeAspectFill
        card.masksToBounds = true
        card.cornerCurve = .continuous
        card.contents = film
        card.frame = slot; card.cornerRadius = corner
        card.opacity = 0
        if closing {
            let window = CALayer(), curtain = CALayer()
            window.frame = gate; window.masksToBounds = true
            curtain.frame = window.bounds; curtain.backgroundColor = UIColor.black.cgColor; curtain.opacity = 0
            let falls = CABasicAnimation(keyPath: "transform.translation.y")
            falls.fromValue = -gate.height; falls.toValue = 0; falls.duration = 0.042
            let down = CABasicAnimation(keyPath: "opacity")
            down.fromValue = 1; down.toValue = 1; down.duration = leaves + 0.012
            curtain.add(falls, forKey: "falls"); curtain.add(down, forKey: "down")
            window.addSublayer(curtain); board.layer.addSublayer(window)
        }
        board.layer.addSublayer(card)
        window.addSubview(board)

        func add(_ key: String, _ values: [Any], at times: [Double], by curves: [(Float, Float, Float, Float)], for lasts: Double = lasts, after more: Double = 0) {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = values; a.keyTimes = times.map { NSNumber(value: $0) }
            a.timingFunctions = curves.map { CAMediaTimingFunction(controlPoints: $0.0, $0.1, $0.2, $0.3) }
            a.beginTime = begins + more; a.duration = lasts
            a.fillMode = .both; a.isRemovedOnCompletion = false
            card.add(a, forKey: key + "\(more)")
        }
        // Small at once, so that the picture is back; then it falls, faster and faster.
        let small = CGSize(width: slot.width * 1.5, height: slot.width * 1.5 * min(1.5, gate.height / max(1, gate.width)))
        let falling = CGSize(width: slot.width * 1.08, height: slot.height * 1.32)      // drawn out by its speed; the roll gives as it catches it
        add("bounds.size", [gate.size, small, falling, slot.size], at: [0, 0.55, 0.88, 1], by: [(0.2, 0.75, 0.35, 1), (0.4, 0, 0.8, 0.8), (0, 0, 1, 1)])
        add("cornerRadius", [2, corner * 0.8, corner], at: [0, 0.55, 1], by: [(0.2, 0.75, 0.35, 1), (0, 0, 1, 1)])
        let way = CGMutablePath()
        way.move(to: CGPoint(x: gate.midX, y: gate.midY))
        way.addQuadCurve(to: CGPoint(x: slot.midX, y: slot.midY), control: CGPoint(x: slot.midX + (gate.midX - slot.midX) * 0.25, y: gate.midY - gate.height * 0.05))
        let fall = CAKeyframeAnimation(keyPath: "position")
        fall.path = way
        fall.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.85, 0.75)
        fall.beginTime = begins; fall.duration = lasts; fall.fillMode = .both; fall.isRemovedOnCompletion = false
        card.add(fall, forKey: "fall")
        add("transform.rotation.z", [0, -0.16, 0], at: [0, 0.6, 1], by: [(0.3, 0, 0.6, 1), (0.4, 0, 0.6, 1)])
        // Dark as the closed shutter when it leaves, and film by the time it's small.
        add("contents", [dark, film], at: [0, 1], by: [(0, 0, 0.6, 1)], for: lasts * 0.5)
        // There from the moment it leaves; gone when the roll shows that something is developing.
        add("opacity", [0, 1, 1, 0], at: [0, 0.04, 0.80, 1], by: [(0, 0, 1, 1), (0, 0, 1, 1), (0.3, 0, 0.6, 1)], for: lasts * 1.3, after: -lasts * 1.3 * 0.04)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + lasts * 1.35) { board.removeFromSuperview() }
    }

    // MARK: what it looks like

    private static let film = picture(dark: false), dark = picture(dark: true)

    /// Film that hasn't been developed: brown, a little light on it, and holes down both sides. Dark: the same piece with no light on it.
    private static func picture(dark: Bool) -> CGImage {
        let size = CGSize(width: 240, height: 360), format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            let c = r.cgContext
            if dark { c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(origin: .zero, size: size)); return }
            let shades = [UIColor(red: 0.74, green: 0.42, blue: 0.17, alpha: 1), UIColor(red: 0.45, green: 0.21, blue: 0.08, alpha: 1), UIColor(red: 0.27, green: 0.11, blue: 0.045, alpha: 1)]
            let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: shades.map(\.cgColor) as CFArray, locations: [0, 0.45, 1])!
            c.drawLinearGradient(light, start: .zero, end: CGPoint(x: size.width * 0.5, y: size.height), options: [.drawsAfterEndLocation])
            // The picture's own part, a shade deeper than the edges the film is held by.
            c.setFillColor(UIColor(red: 0.16, green: 0.06, blue: 0.025, alpha: 0.42).cgColor)
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 42, y: -10, width: size.width - 84, height: size.height + 20), cornerRadius: 6).cgPath); c.fillPath()
            c.setBlendMode(.clear)
            for side in [13.0, size.width - 31] {
                for y in stride(from: 10.0, to: size.height, by: 36) { c.addPath(UIBezierPath(roundedRect: CGRect(x: side, y: y, width: 18, height: 21), cornerRadius: 5).cgPath) }
            }
            c.fillPath()
        }.cgImage!
    }
}

import UIKit
import UIKit.UIGestureRecognizerSubclass

/// What the camera feels and sounds like. Each moment has one feel, and each feel means one thing: `Feel` has what they're made of.
@MainActor
enum Feedback {
    /// One click of a dial: a third of a stop, a whole one, or its resting place.
    enum Click { case third, whole, rest }
    static var hapticsOn: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    static var advanceSoundOn: Bool { UserDefaults.standard.bool(forKey: "advanceSound") }

    private static var gate = ClickGate()
    /// Light is falling on the sensor until about then: nothing shakes the phone that a finger didn't ask for.
    private static var openUntil = 0.0
    /// The photo is being taken from the watch: the phone stands somewhere by itself, where a knock is only a shake.
    private static var handsOffUntil = 0.0
    private static var started = false

    /// Once, at launch: from here on, everything is awake by the time a finger that has landed needs it.
    static func start() {
        CameraSound.configureSession()                      // never interrupt music or podcasts
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { wake() } }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Haptics.shared.sleep(); CameraSound.shared.sleep()
        }
        center.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { (note.object as? UIWindow).map(watch) }
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(watch)
        wake()
    }

    static func handsOff() { handsOffUntil = CACurrentMediaTime() + 30 }

    /// A finger is on the phone.
    fileprivate static func touched() { handsOffUntil = 0; wake() }

    static func wake() {
        if hapticsOn { Haptics.shared.wake() }
        if advanceSoundOn { CameraSound.shared.wake() }
    }

    private static func watch(_ window: UIWindow) {
        guard window.windowLevel == .normal, window.gestureRecognizers?.contains(where: { $0 is FingerLanding }) != true else { return }
        window.addGestureRecognizer(FingerLanding())
    }

    // MARK: the camera

    /// A crisp release, and the mechanism settling. `slow`: the exposure is long enough for a shake to show, so there's only the release, which is over before
    /// the light comes in; `shutterClosed` is the other half.
    static func shutter(slow: Bool = false) {
        openUntil = slow ? CACurrentMediaTime() + 60 : 0
        Haptics.shared.stop(.advance); Haptics.shared.stop(.caught); Haptics.shared.stop(.developing)
        feel(slow ? .open : .shutter)
    }

    /// The end of a slow exposure. Nothing, if it wasn't one.
    static func shutterClosed() {
        guard isOpen else { return }
        openUntil = 0
        feel(.closed)
    }

    private static var isOpen: Bool { CACurrentMediaTime() < openUntil }

    /// Film wound on: the lever, the ratchet, the stop.
    static func advance() {
        guard !isOpen else { return }
        guard advanceSoundOn else { feel(.advance); return }
        let felt = canBeFelt
        CameraSound.shared.play(.advance) { heard in if felt { Haptics.shared.play(.advance, at: heard) } }
    }

    // MARK: controls

    static func selection() { tick(.selection) }

    static func click(_ kind: Click) {
        switch kind {
        case .third: tick(.third)
        case .whole: tick(.whole)
        case .rest: tick(.rest)
        }
    }

    /// The end of a dial's or a slider's travel.
    static func stop() { feel(.stop); hear(.stop) }

    /// The camera can't do that now.
    static func refused() { feel(.refused) }

    /// Something picked up (a photo pulled away, a long press taking hold), and put down.
    static func lift() { feel(.lift) }
    static func land() { feel(.land) }
    /// Felt when it gets there, `seconds` from now.
    static func land(in seconds: Double) { if canBeFelt { Haptics.shared.play(.land, at: CACurrentMediaTime() + seconds) } }

    /// The exposed frame has dropped into the roll. Not while light may still be falling on the next one.
    static func caught(in seconds: Double) { if canBeFelt, !isOpen { Haptics.shared.play(.caught, at: CACurrentMediaTime() + seconds) } }

    /// The phone is level. Never while light may still be falling: nothing the hand did asked for it.
    static func level() { if !isOpen { feel(.level) } }

    static func success() { feel(.success) }

    // MARK: a print coming up

    /// A slow swell, for as long as `Motion.develop`; then `developed`, whether it came up by itself or was skipped.
    static func developing() { if !isOpen { feel(.developing) } }
    static func developed() { Haptics.shared.stop(.developing); feel(.developed) }
    /// Put away before it was up: the swell just ends.
    static func cancelDeveloping() { Haptics.shared.stop(.developing) }

    // MARK: -

    private static func tick(_ kind: Feel) {
        guard let kind = gate.pass(kind, at: CACurrentMediaTime()) else { return }
        feel(kind); hear(kind)
    }

    private static var canBeFelt: Bool { hapticsOn && CACurrentMediaTime() > handsOffUntil }
    private static func feel(_ feel: Feel) { if canBeFelt { Haptics.shared.play(feel) } }
    private static func hear(_ feel: Feel) { if advanceSoundOn { CameraSound.shared.play(feel) } }
}

/// Notices every finger that lands on a window, and takes no part in what it does there.
private final class FingerLanding: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
        Feedback.touched()
    }
}

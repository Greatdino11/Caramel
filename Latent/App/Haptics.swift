import CoreHaptics
import UIKit

/// Plays the feels on the Taptic Engine. All of it happens on a queue of its own, so nothing here can hold up a photo or a frame. The engine is woken by a
/// finger landing, before it's needed, and left to sleep when nothing has happened for a while.
final class Haptics: @unchecked Sendable {
    static let shared = Haptics()

    private let queue = DispatchQueue(label: "latent.haptics", qos: .userInteractive)
    private let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private enum State { case asleep, waking, awake }

    // Only touched on `queue`.
    private var engine: CHHapticEngine?
    private var state = State.asleep
    private var players: [Feel: CHHapticPatternPlayer] = [:]
    private var used = 0.0
    private var watching = false

    /// How long it stays awake with nothing to do.
    private static let patience = 30.0
    /// An answer to a finger later than this would seem to belong to something else.
    private static let late = 0.05

    func wake() {
        guard supported else { return }
        queue.async { self.wakeNow() }
    }

    func sleep() {
        queue.async {
            guard self.state != .asleep else { return }
            self.engine?.stop()
            self.state = .asleep
        }
    }

    /// `moment`: when (as in `CACurrentMediaTime`), to land together with a sound. Nil: now.
    func play(_ feel: Feel, at moment: Double? = nil) {
        let asked = CACurrentMediaTime()
        queue.async { [self] in
            guard feel.canWait || CACurrentMediaTime() - asked < Self.late else { return }
            wakeNow()
            guard state == .awake, let engine, let player = player(for: feel) else { plain(feel); return }
            do {
                try player.start(atTime: moment.map { engine.currentTime + max(0, $0 - CACurrentMediaTime()) } ?? CHHapticTimeImmediate)
            } catch {
                state = .asleep; players = [:]              // it went away without saying so: woken again next time
                plain(feel)
            }
        }
    }

    func stop(_ feel: Feel) {
        queue.async { try? self.players[feel]?.stop(atTime: CHHapticTimeImmediate) }
    }

    // MARK: on the queue

    private func wakeNow() {
        used = CACurrentMediaTime()
        guard supported, state == .asleep else { return }
        if engine == nil { engine = make() }
        guard let engine else { return }
        state = .waking
        engine.start { [weak self] error in
            self?.queue.async { self?.state = error == nil ? .awake : .asleep }
        }
        sleepWhenIdle()
    }

    private func make() -> CHHapticEngine? {
        guard let e = try? CHHapticEngine() else { return nil }
        e.playsHapticsOnly = true                           // no part in the phone's audio: it can't disturb music, and starts sooner
        // Stopped from outside: a call, the app leaving the screen. The next finger wakes it.
        e.stoppedHandler = { [weak self] _ in self?.queue.async { self?.state = .asleep; self?.players = [:] } }
        // It crashed and came back: everything made with it is gone.
        e.resetHandler = { [weak self] in
            self?.queue.async { self?.state = .asleep; self?.players = [:]; self?.wakeNow() }
        }
        return e
    }

    private func sleepWhenIdle() {
        guard !watching else { return }
        watching = true
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self else { return }
            self.watching = false
            guard self.state != .asleep else { return }
            if CACurrentMediaTime() - self.used < Self.patience { self.sleepWhenIdle() } else { self.sleep() }
        }
    }

    private func player(for feel: Feel) -> CHHapticPatternPlayer? {
        if let p = players[feel] { return p }
        guard let pattern = try? feel.pattern(), let p = try? engine?.makePlayer(with: pattern) else { return nil }
        players[feel] = p
        return p
    }

    /// Without the engine (still waking up, or an iPhone that has none): the nearest thing iOS has ready.
    private func plain(_ feel: Feel) {
        guard feel != .developing else { return }
        DispatchQueue.main.async {
            switch feel {
            case .shutter, .open: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            case .third, .thirdFast, .selection: UISelectionFeedbackGenerator().selectionChanged()
            case .whole: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.8)
            case .rest: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .lift: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
            case .level: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.4)
            case .caught: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.4)
            case .land, .closed: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
            case .stop, .developed: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.9)
            case .refused: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .advance:
                let tick = UIImpactFeedbackGenerator(style: .light)
                for knock in feel.knocks {
                    DispatchQueue.main.asyncAfter(deadline: .now() + knock.at) { tick.impactOccurred(intensity: CGFloat(knock.strength)) }
                }
            case .developing: break
            }
        }
    }
}

extension Feel {
    func pattern() throws -> CHHapticPattern {
        let events = knocks.map { k in
            CHHapticEvent(eventType: k.lasts > 0 ? .hapticContinuous : .hapticTransient,
                          parameters: [.init(parameterID: .hapticIntensity, value: k.strength), .init(parameterID: .hapticSharpness, value: k.sharp)],
                          relativeTime: k.at, duration: k.lasts)
        }
        let curve = swell.map { CHHapticParameterCurve.ControlPoint(relativeTime: $0.at, value: $0.strength) }
        return try CHHapticPattern(events: events, parameterCurves: curve.isEmpty ? [] : [
            CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: curve, relativeTime: 0),
        ])
    }
}

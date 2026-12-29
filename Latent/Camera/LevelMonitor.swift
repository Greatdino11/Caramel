import CoreMotion
import Foundation

/// Reports how far the phone is tilted from the nearest level orientation, in degrees, and where light from above falls on what's drawn as solid.
@Observable
final class LevelMonitor {
    private(set) var tilt: Double = 0
    /// How far the phone leans to the right and back from how a camera is held, -1…1 each; 0 upright. Slow, and in steps, so that a steady hand redraws nothing.
    private(set) var lean = CGPoint.zero
    @ObservationIgnored private var smooth = CGPoint.zero
    @ObservationIgnored private var steps = 0
    @ObservationIgnored private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let g = m?.gravity else { return }
            let angle = atan2(g.x, -g.y)
            let quarter = Double.pi / 2
            let t = angle - (angle / quarter).rounded() * quarter
            guard let self else { return }
            tilt = t * 180 / .pi
            leans(x: g.x, z: g.z)
        }
    }

    func leans(x: Double, z: Double) {
        let to = CGPoint(x: max(-1, min(1, x * 1.6)), y: max(-1, min(1, z * 1.6)))
        smooth = CGPoint(x: smooth.x + (to.x - smooth.x) * 0.18, y: smooth.y + (to.y - smooth.y) * 0.18)
        // The light needn't keep up with the hand: half as often is enough, and nothing at all with Reduce Motion.
        steps += 1
        if steps % 2 == 0, !Motion.isReduced, abs(smooth.x - lean.x) > 0.03 || abs(smooth.y - lean.y) > 0.03 { lean = smooth }
    }
    #if DEBUG
    func pose(_ x: Double, _ y: Double) { lean = CGPoint(x: x, y: y) }
    #endif

    func stop() { motion.stopDeviceMotionUpdates() }
}

import AVFoundation

/// A camera whose exposure can be shifted: an `AVCaptureDevice`, or a stand-in in the tests.
protocol ExposureShifting: AnyObject {
    var minExposureTargetBias: Float { get }
    var maxExposureTargetBias: Float { get }
    /// `ev` is within the camera's range.
    func shiftExposure(_ ev: Float)
}

extension AVCaptureDevice: ExposureShifting {
    func shiftExposure(_ ev: Float) {
        guard (try? lockForConfiguration()) != nil else { return }
        setExposureTargetBias(ev)
        unlockForConfiguration()
    }
}

/// Keeps the exposure dial's value on whichever camera is in use. Each camera holds its own exposure shift and knows
/// nothing of the dial: set only when the dial moved, +1 was lost on flipping to the other camera, and flipping back
/// could bring an old +1 back while the dial said 0. Used on the camera queue only.
final class ExposureKeeper {
    /// What the dial says.
    var ev: Float = 0 { didSet { apply() } }
    /// The camera in use.
    weak var camera: ExposureShifting? { didSet { apply() } }

    /// Again, after a change that may have reset the camera (a new format, or back from a manual shutter).
    func apply() {
        guard let camera, ev.isFinite else { return }
        camera.shiftExposure(ev.clamped(camera.minExposureTargetBias, camera.maxExposureTargetBias))
    }
}

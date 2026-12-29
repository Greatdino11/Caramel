import AVFoundation
import SwiftUI

/// Plain live viewfinder. Deliberately shows the scene ungraded: the look is only revealed after capture.
/// Converts viewfinder points to the camera's device coordinates (for markers dragged in SwiftUI).
final class PreviewPoints {
    fileprivate weak var view: PreviewView?
    /// Where the live picture's corner is in the viewfinder: it may reach past its edges.
    fileprivate var corner = CGPoint.zero
    func devicePoint(for p: CGPoint) -> CGPoint? {
        view?.previewLayer.captureDevicePointConverted(fromLayerPoint: CGPoint(x: p.x - corner.x, y: p.y - corner.y))
    }
}

struct CameraPreview: UIViewRepresentable {
    /// Nil on the simulator: only the touches, over a picture drawn by someone else.
    let session: AVCaptureSession?
    var points: PreviewPoints? = nil
    var corner = CGPoint.zero
    /// A finger is down here; nil when it's gone, or turns out to be doing something else.
    var onTouch: (_ layerPoint: CGPoint?) -> Void = { _ in }
    var onTap: (_ layerPoint: CGPoint, _ devicePoint: CGPoint) -> Void
    var onDoubleTap: () -> Void = {}
    var onLongPress: (_ layerPoint: CGPoint, _ devicePoint: CGPoint) -> Void = { _, _ in }
    /// Two fingers tapped at once (their midpoint): split focus and exposure.
    var onTwoFingerTap: (_ layerPoint: CGPoint) -> Void = { _ in }
    var onPinch: (_ state: UIGestureRecognizer.State, _ scale: CGFloat) -> Void = { _, _ in }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        if session == nil { v.backgroundColor = .clear }
        updateUIView(v, context: context)
        return v
    }

    func updateUIView(_ v: PreviewView, context: Context) {
        v.onTouch = onTouch; v.onTap = onTap; v.onDoubleTap = onDoubleTap; v.onLongPress = onLongPress; v.onTwoFingerTap = onTwoFingerTap
        v.onPinch = onPinch
        points?.view = v; points?.corner = corner
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTouch: ((CGPoint?) -> Void)?
    var onTap: ((CGPoint, CGPoint) -> Void)?
    var onDoubleTap: (() -> Void)?
    var onLongPress: ((CGPoint, CGPoint) -> Void)?
    var onTwoFingerTap: ((CGPoint) -> Void)?
    var onPinch: ((UIGestureRecognizer.State, CGFloat) -> Void)?
    private var began = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        // The video layer draws past its bounds; keep it inside the viewfinder so the aspect mask covers it.
        clipsToBounds = true
        isMultipleTouchEnabled = true
        // A tap doesn't wait to see whether a second one follows: it focuses at once, and a second one turns the camera round.
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let two = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped(_:)))
        two.numberOfTouchesRequired = 2
        addGestureRecognizer(double)
        addGestureRecognizer(single)
        addGestureRecognizer(two)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.5
        addGestureRecognizer(hold)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard event?.allTouches?.count == 1, let touch = touches.first else { onTouch?(nil); return }
        began = touch.location(in: self)
        onTouch?(began)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        if let p = touches.first?.location(in: self), hypot(p.x - began.x, p.y - began.y) > 12 { onTouch?(nil) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesEnded(touches, with: event); onTouch?(nil) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesCancelled(touches, with: event); onTouch?(nil) }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) { onPinch?(g.state, g.scale) }

    @objc private func doubleTapped() { onDoubleTap?() }
    @objc private func twoFingerTapped(_ g: UITapGestureRecognizer) { onTwoFingerTap?(g.location(in: self)) }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let p = g.location(in: self)
        onLongPress?(p, previewLayer.captureDevicePointConverted(fromLayerPoint: p))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let c = previewLayer.connection, c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(p, previewLayer.captureDevicePointConverted(fromLayerPoint: p))
    }
}

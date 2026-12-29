import SwiftUI

/// What the parts of the camera screen tell each other: a word under the top bar, and turning the camera round.
@MainActor @Observable
final class Finder {
    /// What a control is now ("Timer 3 s"). It goes by itself.
    private(set) var word: String?
    /// Counts the times something couldn't be done: the word shakes.
    private(set) var refusals = 0
    /// Half a turn for each switch between the back and front cameras.
    private(set) var turn = 0.0
    /// The other camera is still starting: nothing to see yet.
    private(set) var turning = false
    /// Only the page of films is over it: the last picture stays, and it's there at once when the page goes.
    @ObservationIgnored var comparing = false
    @ObservationIgnored private var clearing: Task<Void, Never>?

    func say(_ text: String, for seconds: Double = 1.4) {
        withAnimation(word == nil ? Motion.quiet : nil) { word = text }
        clearing?.cancel()
        clearing = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { word = nil }
        }
    }

    /// Something longer is being said in the same place.
    func hush() {
        clearing?.cancel()
        withAnimation(Motion.fade) { word = nil }
    }

    func refuse(_ why: String) {
        Feedback.refused()
        say(why, for: 2.2)
        AccessibilityNotification.Announcement(why).post()
        withAnimation(.linear(duration: 0.3)) { refusals += 1 }
    }

    /// The picture turns over at once; the other side is dark until its camera has a picture.
    func flip(_ camera: CameraController) {
        guard !turning, camera.hasFrontCamera else { return }
        turning = true
        Feedback.selection()
        if !Motion.isReduced { withAnimation(.timingCurve(0.45, 0, 0.12, 1, duration: 0.44)) { turn += 180 } }
        Task {
            async let half: ()? = try? Task.sleep(for: .milliseconds(170))      // edge on by then
            await camera.flip()
            _ = await half
            turning = false
        }
    }
}

/// Turns its content over like a card. Past the edge it's the other side that shows, the right way round.
struct Turned: ViewModifier, Animatable {
    var degrees: Double
    var animatableData: Double { get { degrees } set { degrees = newValue } }
    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(degrees - 180 * (degrees / 180).rounded()), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

/// Pinching steps from lens to lens, and doesn't dither between two of them.
enum LensPinch {
    /// The lens a pinch has reached. `zooms` go up; the pinch began on `start` and is on `now`.
    static func step(_ zooms: [CGFloat], from start: Int, now: Int, scale: CGFloat) -> Int {
        guard zooms.indices.contains(start), zooms.indices.contains(now), scale > 0 else { return now }
        let wanted = log(zooms[start] * scale)
        let nearest = zooms.indices.min { abs(log(zooms[$0]) - wanted) < abs(log(zooms[$1]) - wanted) } ?? now
        guard nearest != now else { return now }
        let gap = abs(log(zooms[nearest]) - log(zooms[now]))
        return abs(log(zooms[now]) - wanted) > gap * 0.56 ? nearest : now       // a little past half-way
    }

    /// Pinched clearly past the widest or the longest lens.
    static func isPastEnd(_ zooms: [CGFloat], from start: Int, scale: CGFloat) -> Bool {
        guard zooms.indices.contains(start), let first = zooms.first, let last = zooms.last else { return false }
        let wanted = zooms[start] * scale
        return wanted < first / 1.3 || wanted > last * 1.3
    }
}

/// Whether the horizon is level: it says so once, and small movements around level don't say it again.
struct LevelLatch {
    private(set) var isLevel: Bool?
    /// True when it has just become level. The first reading only tells where things stand.
    mutating func update(_ tilt: Double) -> Bool {
        let was = isLevel
        let now = abs(tilt) < (was == true ? 1.8 : 0.8)
        isLevel = now
        return was == false && now
    }
}

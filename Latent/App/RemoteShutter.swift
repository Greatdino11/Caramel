import Observation
import UIKit
import WatchConnectivity

/// The Apple Watch remote: fires the shutter when the watch asks, and keeps the watch's view of the camera (ready or not, the film, the count, the newest photo)
/// up to date. The camera only runs with Latent open on the phone, so a press at any other time is answered with what to do about it.
@MainActor
final class RemoteShutter: NSObject, WCSessionDelegate {
    static let shared = RemoteShutter()
    private weak var model: AppModel?
    private var sending: Task<Void, Never>?
    /// The newest photo as the watch gets it, kept until there's a newer one.
    private var photo: (item: RollItem, jpeg: Data)?
    /// So that the watch hears of a photo when it's taken, and of each second before it.
    private var told = (shots: 0, countdown: 0)

    func start(_ model: AppModel) {
        let first = self.model == nil
        self.model = model
        told.shots = model.shutterTick
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        if first { follow() }
        publish()
    }

    /// Notices by itself when something the watch shows changes.
    private func follow() {
        guard let model else { return }
        withObservationTracking {
            _ = (model.camera.isReady, model.isActive, model.viewfinderCovered, model.shutterTick, model.countdown)
        } onChange: {
            Task { @MainActor in
                self.tellMoment()
                self.publish()
                self.follow()
            }
        }
    }

    /// What can't wait: the seconds of the self-timer, and the photo being taken. Whoever is in the picture has only the watch to go by.
    private func tellMoment() {
        guard let model else { return }
        let now = (shots: model.shutterTick, countdown: model.countdown ?? 0)
        if now.countdown != told.countdown { tell(["countdown": now.countdown]) }
        if now.shots > told.shots {
            Task {
                try? await Task.sleep(for: .seconds(0.1))
                while model.exposing != nil { try? await Task.sleep(for: .seconds(0.1)) }          // hold still until it's over
                tell(["taken": true])
            }
        }
        told = now
    }

    private func tell(_ message: [String: Any]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(message, replyHandler: nil)
    }

    /// Sends the current state; called when the roll or camera changes.
    func publish() {
        guard let model else { return }
        let film = model.prefs.film.displayName
        WidgetPublisher.shared.load(film: film)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        sending?.cancel()
        sending = Task {
            let newest = model.roll.items.first
            if let newest, photo?.item != newest {
                photo = await Task.detached(priority: .utility) { Self.small(newest) }.value.map { (newest, $0) }
            }
            guard !Task.isCancelled else { return }
            var context: [String: Any] = ["ready": trouble == nil, "frames": model.roll.items.count, "stock": film]
            if let trouble { context["why"] = trouble }
            if let photo, photo.item == newest {
                context["photo"] = photo.jpeg
                context["photoID"] = "\(photo.item.base) \(photo.item.stamp)"
                context["photoFilm"] = photo.item.stock?.displayName ?? ""
            }
            try? WCSession.default.updateApplicationContext(context)
        }
    }

    /// The photo at the size of the largest watch. What's sent in one go can't be over 64 KB.
    nonisolated private static func small(_ item: RollItem) -> Data? {
        for (side, quality) in [(480, 0.7), (480, 0.5), (360, 0.5), (240, 0.5)] as [(Int, CGFloat)] {
            if let jpeg = RollStore.downsample(item.url, maxPixel: side)?.jpegData(compressionQuality: quality), jpeg.count < 48_000 { return jpeg }
        }
        return nil
    }

    /// Why no photo can be taken now, and what to do about it. Nil: it can.
    private var trouble: String? {
        guard let model, model.isActive, UIApplication.shared.applicationState == .active else { return "Open Caramel on your iPhone" }
        if model.viewfinderCovered { return "Go back to the viewfinder on your iPhone" }
        return model.camera.isReady ? nil : "The camera isn't ready yet"
    }

    private func shoot(timer: Int) -> [String: Any] {
        guard let model else { return ["ok": false, "reason": "Open Caramel on your iPhone"] }
        if model.countdown != nil { model.capture(); return ["ok": true] }                        // pressed again: call it off
        if let trouble { return ["ok": false, "reason": trouble] }
        if model.exposing != nil { return ["ok": false, "reason": "Still exposing"] }
        Feedback.handsOff()
        let before = model.shutterTick
        model.capture(timer: timer)
        return timer > 0 || model.shutterTick != before ? ["ok": true] : ["ok": false, "reason": "Still developing. One moment."]
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let timer = message["timer"] as? Int ?? 0, cancel = message["action"] as? String == "cancel"
        Task { @MainActor in
            // A second too late to call it off: that mustn't take another one.
            if cancel, self.model?.countdown == nil { replyHandler(["ok": true]); return }
            replyHandler(self.shoot(timer: timer))
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.publish() }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in self.publish() } }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

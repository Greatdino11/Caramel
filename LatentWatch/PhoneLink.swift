import SwiftUI
import WatchConnectivity
import WatchKit

/// Talks to Latent on the iPhone: fires the shutter, and hears what the camera is doing.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    var camera = CameraState()

    @ObservationIgnored private var reachable = false
    /// What the phone last said is in the way of a photo.
    @ObservationIgnored private var why: String?
    @ObservationIgnored private var tapped = Date.distantPast

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The finger is on the button.
    func touch() {
        tapped = .now
        WKInterfaceDevice.current().play(.click)
    }

    func press(timer: Int) {
        if Date.now.timeIntervalSince(tapped) > 1 { WKInterfaceDevice.current().play(.click) }          // a double tap of the fingers touches nothing
        guard WCSession.default.isReachable else { refuse(nil); return }
        let cancel = camera.countdown > 0
        camera.waiting = true
        WCSession.default.sendMessage(["action": cancel ? "cancel" : "shoot", "timer": timer], replyHandler: { reply in
            Task { @MainActor in
                self.camera.waiting = false
                if reply["ok"] as? Bool != true { self.refuse(reply["reason"] as? String) }
            }
        }, errorHandler: { _ in
            Task { @MainActor in self.camera.waiting = false; self.refuse(nil) }
        })
    }

    private func refuse(_ reason: String?) {
        WKInterfaceDevice.current().play(.failure)
        camera.refused += 1
        guard let reason else { settle(); return }
        camera.trouble = .phone(reason)
        // It may be over in a moment: back to what the phone said last.
        Task { @MainActor in try? await Task.sleep(for: .seconds(4)); self.settle() }
    }

    private func settle() { camera.trouble = !reachable ? .away : why.map { .phone($0) } }

    private func hear(_ news: [String: Any]) {
        let photo = (news["photo"] as? Data).flatMap(UIImage.init(data:))
        Task { @MainActor in
            if let n = news["frames"] as? Int { self.camera.count = n }
            if let film = news["stock"] as? String { self.camera.film = film }
            if let ready = news["ready"] as? Bool { self.why = ready ? nil : news["why"] as? String ?? "Open Caramel on your iPhone"; self.settle() }
            if let photo, let id = news["photoID"] as? String, id != self.camera.photo?.id {
                self.camera.photo = .init(id: id, image: Image(uiImage: photo), film: news["photoFilm"] as? String ?? "")
            } else if self.camera.count == 0 {
                self.camera.photo = nil
            }
            if let left = news["countdown"] as? Int {
                if left > 0, left <= 3 { WKInterfaceDevice.current().play(.start) }
                self.camera.countdown = left
            }
            if news["taken"] != nil {
                self.camera.countdown = 0
                self.camera.taken += 1
                WKInterfaceDevice.current().play(.success)
            }
        }
    }

    private func look(_ session: WCSession) {
        let now = session.isReachable
        Task { @MainActor in
            self.reachable = now
            if !now { self.camera.countdown = 0; self.camera.waiting = false }
            self.settle()
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        hear(session.receivedApplicationContext)
        look(session)
    }
    func sessionReachabilityDidChange(_ session: WCSession) { look(session) }
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { hear(context) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { hear(message) }
}

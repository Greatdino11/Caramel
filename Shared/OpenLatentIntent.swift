import AppIntents

extension Notification.Name {
    /// The camera was asked for from outside the app: whatever covers the viewfinder goes away.
    static let openCamera = Notification.Name("dev.latentcam.openCamera")
}

/// Opens Latent straight to the viewfinder. Shared by the app and the Control Center / Lock Screen control.
struct OpenLatentIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Caramel"
    static let description = IntentDescription("Opens the Caramel film camera.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .openCamera, object: nil)        // runs in the app, which may have been left on the roll
        return .result()
    }
}

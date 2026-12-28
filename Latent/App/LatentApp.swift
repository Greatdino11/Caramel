import SwiftUI

@main
struct LatentApp: App {
    @State private var model = AppModel()

    init() { UISwitch.appearance().thumbTintColor = UIColor(Theme.cream) }        // every switch in the app has a cream knob

    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.caramel)
        }
    }
}

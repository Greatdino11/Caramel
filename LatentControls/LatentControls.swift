import AppIntents
import SwiftUI
import WidgetKit

@main
struct LatentControlsBundle: WidgetBundle {
    var body: some Widget {
        OpenLatentControl()
        PhotoWidget()
        LoadedWidget()
    }
}

/// A Control Center / Lock Screen / Action button control that opens Latent.
struct OpenLatentControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.latentcam.open") {
            ControlWidgetButton(action: OpenLatentIntent()) {
                Label("Caramel", image: "caramel.candy")
            }
        }
        .displayName("Caramel Camera")
        .description("Open Caramel to take a photo.")
    }
}

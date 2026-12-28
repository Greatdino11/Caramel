import SwiftUI

@main
struct LatentWatchApp: App {
    @State private var link = PhoneLink()

    var body: some Scene {
        WindowGroup { RemoteView(link: link) }
    }
}

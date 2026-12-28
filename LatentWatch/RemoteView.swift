import SwiftUI

/// What the watch knows of the camera.
struct CameraState {
    enum Trouble: Equatable { case away, phone(String) }
    struct Photo {
        let id: String, image: Image, film: String
    }

    var film = ""
    var count = 0
    var photo: Photo?
    /// Why a press wouldn't take a photo. Until the phone has been heard, it's away.
    var trouble: Trouble? = .away
    /// Seconds left on the self-timer.
    var countdown = 0
    /// Pressed, and not answered yet.
    var waiting = false
    /// Go up with every photo taken, and with every press that couldn't be answered.
    var taken = 0, refused = 0
}

/// The remote: the shutter, and a turn of the crown away the last photo.
struct RemoteView: View {
    let link: PhoneLink
    @State private var page = 0
    @State private var timer = 0

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ShutterPage(camera: link.camera, timer: $timer, touch: link.touch, press: { link.press(timer: timer) },
                            showPhoto: { withAnimation { page = 1 } })
                    .containerBackground(Ink.shell, for: .tabView)
                    .tag(0)
                if let photo = link.camera.photo { PhotoPage(photo: photo).containerBackground(Ink.surround.gradient, for: .tabView).tag(1) }
            }
            .tabViewStyle(.verticalPage)
            .navigationTitle { Text(verbatim: String(format: "№%03d", link.camera.count)).foregroundStyle(Ink.label) }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

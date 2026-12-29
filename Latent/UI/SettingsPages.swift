import SwiftUI

// The switches, each on the page of what it's about.

/// How the camera looks and takes photos.
struct CameraSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        List {
            Section { ViewfinderPanel() }.onPanel()
            Section {
                photoSize
                if model.camera.canLockLens {
                    Toggle(isOn: Binding(get: { !prefs.lockLens }, set: { prefs.lockLens = !$0; model.camera.setLensLock(!$0) })) {
                        SettingRow(symbol: "camera.macro", name: "Automatic macro", note: "Changes to the wide lens up close")
                    }
                }
                Toggle(isOn: $prefs.saveLocation.animation(Motion.quiet)) { SettingRow(symbol: "location", name: "Tag location", note: "Where each photo was taken") }
                    .onChange(of: prefs.saveLocation) { model.updateSensors() }
                if prefs.saveLocation, model.location.denied { TurnedOff(text: "Location is off for Caramel in iOS Settings.") }
            }.onPanel()
            Section {
                Toggle(isOn: $prefs.bigReveal) { SettingRow(symbol: "sparkles.rectangle.stack", name: "Full-screen reveal", note: "Every photo, before the next one") }
                // Switched on, each shows what it does.
                Toggle(isOn: $prefs.haptics) { SettingRow(symbol: "hand.tap", name: "Haptics") }
                    .onChange(of: prefs.haptics) { _, on in if on { Feedback.advance() } }
                Toggle(isOn: $prefs.advanceSound) { SettingRow(symbol: "speaker.wave.2", name: "Camera sounds", note: "Film winding on, and the dials") }
                    .onChange(of: prefs.advanceSound) { _, on in if on { Feedback.advance() } }
                // Only for who has the choice to make.
                if Motion.isReducedByPhone {
                    Toggle(isOn: $prefs.fullMotion) { SettingRow(symbol: "circle.dotted.and.circle", name: "Full animations", note: "Your iPhone has Reduce Motion on, so Caramel stays calm. Turn this on to see everything move.") }
                }
            }.onPanel()
        }
        .settingsList()
        .settingsPage("Camera")
    }

    private var photoSize: some View {
        let raw = LookSettings(model).raw
        return VStack(alignment: .leading, spacing: Space.xs) {
            SettingRow(symbol: "camera.aperture", name: "Photo size", note: Self.sizeNote(raw)).animation(Motion.fade, value: raw)
            LookChoice(title: "", options: [(.normal, "12MP"), (.full, "48MP"), (.zero, "Zero")], chosen: raw) { LookSettings.use($0, model) }
                .accessibilityLabel("Photo size")
        }
    }

    static func sizeNote(_ raw: LookSettings.RAW) -> String {
        switch raw {
        case .normal: "Best for nearly everything"
        case .full: "1× only. About 75 MB each, and slower to develop"
        case .zero: "Straight off the sensor: softer, with its own grain. 2× can't, so it takes a normal photo"
        }
    }
}

/// What goes to the Photos app.
struct PhotosSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        List {
            Section {
                Toggle(isOn: $prefs.saveToPhotos.animation(Motion.quiet)) {
                    SettingRow(symbol: "photo.on.rectangle", name: "Save to Photos",
                               note: prefs.saveToPhotos ? "Each photo once, kept up to date" : "New photos stay on Caramel's roll only")
                }
                Toggle(isOn: $prefs.saveOriginal.animation(Motion.quiet)) {
                    SettingRow(symbol: "square.stack", name: "Keep the original underneath",
                               note: prefs.saveOriginal ? "Photos will show it in HDR, and some apps take it instead of your print" : "The RAW too, about 25 MB a photo")
                }
                .disabled(!prefs.saveToPhotos)
                // Counts down while hundreds are being updated.
                if model.behindInPhotos > 0, !model.photosIsOff {
                    SettingRow(symbol: "arrow.triangle.2.circlepath", name: "Still to update in Photos", value: "\(model.behindInPhotos)").accessibilityElement(children: .combine)
                }
            }.onPanel()
            Section { NavigationLink { PhotosHelpView() } label: { SettingRow(symbol: "questionmark.circle", name: "What happens in Photos") } }.onPanel()
        }
        .settingsList()
        .settingsPage("Photos")
    }
}

/// iOS says no to something that's switched on here.
struct TurnedOff: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(text).font(Theme.note).foregroundStyle(Theme.soft)
            SmallButton("Open iOS Settings", action: Self.openIOSSettings)
        }
        .padding(.vertical, Space.xs)
    }

    static func openIOSSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

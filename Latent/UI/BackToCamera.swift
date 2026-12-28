import SwiftUI

/// The way back to the camera, where the shutter will be: the shutter's own cream ring, with a small camera in it where the caramel would be. Solid even
/// where photos pass under it: caramel can't be read on glass over a light one.
struct BackToCameraFace: View {
    var done = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            Circle().fill(Theme.panel)
            Image(systemName: done ? "checkmark" : "camera.fill").font(.system(size: 22, weight: done ? .bold : .regular)).foregroundStyle(Theme.caramel)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 80, height: 80)
        .overlay { Circle().strokeBorder(contrast == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.paper), lineWidth: 4) }
        .contentShape(Circle())
    }
}

#Preview { BackToCameraFace().padding(60).background(Theme.body) }

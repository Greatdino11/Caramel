#if DEBUG
import SwiftUI

/// For looking at `.develop` one still at a time: "-open reveal -tray 1" (photos down, moments across), "-tray 1 -photo 3 -progress 0.3" (one, large).
struct DevelopTray: View {
    static var isAsked: Bool { UserDefaults.standard.object(forKey: "tray") != nil }
    @Environment(AppModel.self) private var model
    @State private var pictures: [UIImage] = []
    private let moments = [0, 0.1, 0.25, 0.4, 0.5, 0.65, 0.75, 0.9, 1]

    var body: some View {
        let d = UserDefaults.standard
        ZStack {
            Color.black.ignoresSafeArea()
            if let one = d.string(forKey: "progress").flatMap(Double.init), let picture = pictures.first {
                Image(uiImage: picture).resizable().scaledToFit().develop(one)
            } else {
                VStack(spacing: 6) {
                    ForEach(moments, id: \.self) { p in
                        HStack(spacing: 6) {
                            ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                                Color.clear.overlay { Image(uiImage: picture).resizable().scaledToFill().develop(p) }.clipped()
                            }
                            Image(uiImage: pictures.first ?? UIImage()).resizable().scaledToFill().develop(p)
                                .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(.vertical, 50)
            }
        }
        .task {
            let from = d.integer(forKey: "photo")
            var found: [UIImage] = []
            for item in model.roll.items.dropFirst(from).prefix(4) {
                if let picture = await model.roll.thumbnail(for: item, maxPixel: 2000) { found.append(picture) }
            }
            pictures = found
        }
    }
}
#endif

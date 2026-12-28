#if DEBUG
import SwiftUI

/// The widgets as they'd be on the Home and Lock Screen, made from the real feed (-open widgets). Not how iOS tints them.
struct WidgetGallery: View {
    let feed: [WidgetFeed.Entry], loaded: WidgetFeed.Loaded

    @MainActor static func show() async {
        try? await Task.sleep(for: .seconds(4))                 // the feed is written a moment after launch
        let feed = WidgetFeed.read()
        let host = UIHostingController(rootView: WidgetGallery(feed: feed, loaded: WidgetFeed.readLoaded() ?? .init(film: "No feed")))
        host.modalPresentationStyle = .fullScreen
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController?.present(host, animated: false)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 14) { photo(0, 170, 170); photo(1, 170, 170) }
                photo(2, 364, 170)
                photo(3, 364, 382)
                HStack(spacing: 24) {
                    CounterDial(count: loaded.count).frame(width: 76, height: 76)
                    FilmPiece(film: loaded.film, count: loaded.count).frame(width: 172, height: 76)
                }
                .foregroundStyle(.white)
                HStack(spacing: 14) { box(170, 170) { EmptyFace() }; photo(4, 170, 170) }
                HStack(spacing: 14) {
                    // As iOS tints it: only what's see-through and what isn't.
                    Color.white.mask { EmptyFace().environment(\.widgetRenderingMode, .accented) }.frame(width: 170, height: 170).background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 25))
                    VStack(spacing: 14) {
                        Image("caramel.candy").font(.system(size: 34))
                        Label("Honey 200 · 24", image: "caramel.candy").font(.subheadline.weight(.semibold))
                        HStack { ForEach([13.0, 17, 24], id: \.self) { Image("caramel.candy").font(.system(size: $0)) } }
                    }
                    .foregroundStyle(.white).frame(width: 170, height: 170)
                }
                photo(5, 364, 170)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .background(LinearGradient(colors: [Color(red: 0.36, green: 0.44, blue: 0.52), Color(red: 0.16, green: 0.18, blue: 0.24)], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private func photo(_ i: Int, _ w: CGFloat, _ h: CGFloat) -> some View {
        if feed.indices.contains(i) {
            box(w, h) {
                PhotoFace(image: WidgetFeed.picture(feed[i], filling: CGSize(width: w, height: h)), film: feed[i].stock, taken: w > 200 ? feed[i].date : nil)
            }
        }
    }

    private func box(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: w, height: h).background(WidgetInk.shell).clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
    }
}
#endif

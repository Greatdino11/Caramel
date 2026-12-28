import SwiftUI

// MARK: - The film that's on

/// The film that's on, in words, right under the viewfinder. Tap, or swipe up on it or the films, to see your photo on each of them.
struct LoadedFilm: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void

    var body: some View {
        let film = model.prefs.film
        Button(action: open) {
            HStack(spacing: Space.m) {
                ZStack(alignment: .leading) {
                    Text(film.displayName).font(Theme.heading).foregroundStyle(Theme.label).lineLimit(1).minimumScaleFactor(0.8)
                        .id(film.id)
                        .transition(Motion.isReduced ? .opacity : .asymmetric(insertion: .offset(y: 12).combined(with: .opacity),
                                                                              removal: .offset(y: -12).combined(with: .opacity)))
                }
                .animation(Motion.snap, value: film.id)
                Spacer(minLength: 0)
                HStack(spacing: Space.xs) {
                    Text("Compare").font(Theme.small)
                    Image(systemName: "chevron.up").font(Theme.small)
                }
                .foregroundStyle(Theme.soft).fixedSize()
            }
            .fingertip()
        }
        .buttonStyle(.press(0.98))
        .padding(.vertical, -6)             // a fingertip high, but no taller on the body than its words
        .deckType()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Film: \(film.displayName). \(film.blurb)")
        .accessibilityHint("Shows your photo on every film")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    }
}

// MARK: - The strip

/// The films as a row of boxes, the one that's on lifted out. They all fit side by side, unless the type is large.
struct StockStrip: View {
    @Environment(AppModel.self) private var model

    @State private var width = 0.0
    @ScaledMetric(relativeTo: .caption2) private var type = 1.0
    @Namespace private var boxes

    /// A box's share of the row.
    static func box(in width: CGFloat, type: CGFloat) -> CGFloat {
        let k = max(1, min(type, 1.25)), share = (width - edge * 2) / CGFloat(FilmStock.camera.count)
        return share >= 70 * k ? min(98 * k, share.rounded(.down)) : 98 * k          // if they can't all fit, each may as well be easy to read
    }
    private static let edge = 8.0

    var body: some View {
        let on = model.prefs.film.id, box = Self.box(in: width, type: type)
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(FilmStock.camera) { film in
                        Button { select(film) } label: { FilmLabel(film: film, on: film.id == on, width: box) }
                            .filmPlace(film.id, in: boxes)
                            .id(film.id)
                    }
                }
                .buttonStyle(.press)
                .frame(minWidth: max(0, width - Self.edge * 2))
            }
            .contentMargins(.horizontal, Self.edge, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { proxy.scrollTo(on, anchor: .center); FilmPlaces.strip = boxes }
            .onChange(of: on) { _, id in withAnimation(Motion.move) { proxy.scrollTo(id, anchor: .center) } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .deckType()
    }

    private func select(_ film: FilmStock) {
        guard film != model.prefs.film else { return }
        Feedback.selection()
        model.prefs.selectedStockID = film.id
    }
}

/// Where a film's box is in the strip, so that the page with all films closes into the one that was chosen.
@MainActor enum FilmPlaces { static var strip: Namespace.ID? }

extension View {
    @ViewBuilder fileprivate func filmPlace(_ id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: space) } else { self }
    }
}

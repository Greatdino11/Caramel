import SwiftUI

// MARK: - Compare

/// Over the films: tap, or swipe up on it or on them, to see your photo on each. Which film is on, its box says.
struct CompareFilms: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void

    var body: some View {
        let film = model.prefs.film
        Button(action: open) {
            HStack(spacing: Space.xs) {
                Text("Compare films")
                Image(systemName: "chevron.up")
            }
            .font(Theme.button).foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.7)
            .fingertip()
        }
        .buttonStyle(.press)
        .padding(.vertical, -6)             // a fingertip high, but no taller on the body than its words
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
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
    /// Being swiped up: that isn't choosing one.
    var quiet = false
    /// Where the boxes leave for the page of films, and come back to.
    var films: FilmsLift?

    @State private var width = 0.0
    @State private var picks = 0
    /// How often each came home as the one that's on.
    @State private var landed: [String: Int] = [:]
    @ScaledMetric(relativeTo: .caption2) private var type = 1.0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// A box's share of the row.
    static func box(in width: CGFloat, type: CGFloat) -> CGFloat {
        let k = max(1, min(type, 1.25)), share = (width - edge * 2) / CGFloat(FilmStock.camera.count)
        return share >= 70 * k ? min(98 * k, share.rounded(.down)) : 98 * k          // if they can't all fit, each may as well be easy to read
    }
    private static let edge = 12.0             // a box that isn't on starts where the thumbnail does

    var body: some View {
        let on = model.prefs.film.id, box = Self.box(in: width, type: type)
        let row = HStack(spacing: 0) {
            ForEach(Array(FilmStock.camera.enumerated()), id: \.element.id) { i, film in
                Button { select(film) } label: { FilmLabel(film: film, on: film.id == on, width: box, still: quiet) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [films] in if films?.isOut != true { films?.board.slots[film.id] = $0 } }
                    .modifier(Rocking(times: landed[film.id] ?? 0, up: 0))
                    .opacity(films?.flying == true ? 0 : 1)
                    .modifier(Knocked(times: picks, place: i - (FilmStock.camera.firstIndex { $0.id == on } ?? i)))
                    .modifier(Dealt(order: i))
                    .id(film.id)
            }
        }
        .buttonStyle(.press(.box))
        ScrollViewReader { proxy in
            Group {
                // What scrolls waits a moment to see whether a touch is a scroll. When they all fit there's nothing to scroll: they answer at once.
                if box * CGFloat(FilmStock.camera.count) <= width { row.frame(maxWidth: .infinity) } else {
                    ScrollView(.horizontal, showsIndicators: false) { row }
                        .contentMargins(.horizontal, Self.edge, for: .scrollContent)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .scrollClipDisabled()                 // one that hops isn't cut off
                        .onAppear { proxy.scrollTo(on, anchor: .center) }
                }
            }
            .onChange(of: on) { _, id in
                withAnimation(Motion.glide) { proxy.scrollTo(id, anchor: .center) }
                if !quiet { picks += 1; Feedback.caught(in: Rocking.lands) }
            }
        }
        .onChange(of: typeSize, initial: true) { films?.board.type = typeSize }
        .onChange(of: films?.homes) { landed[on, default: 0] += 1 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .deckType()
    }

    private func select(_ film: FilmStock) {
        guard !quiet, film != model.prefs.film else { return }
        Feedback.selection()
        model.prefs.selectedStockID = film.id
    }
}

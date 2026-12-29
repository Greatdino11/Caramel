import SwiftUI

/// The films, by name, under a photo that's being looked at. A tap shows the photo on that film at once; what it's left on is kept.
struct PhotoFilms: View {
    /// The camera's films, after any other the photo has been on.
    let films: [FilmStock]
    let on: String
    /// Photos are going by: it changes with them, without a movement of its own.
    var passing = false
    let use: (String) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var line = 20.0
    /// Where each name is, along the row.
    @State private var places: [String: CGFloat] = [:]
    private static let row = "names of films"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(films) { film in name(film).id(film.id) }
                }
                .background(alignment: .bottomLeading) {
                    // A drop of caramel under the one that's on. It runs to the next.
                    if let x = places[on] {
                        Syrup(left: x - 7, right: x + 7, fill: Theme.caramel, still: passing).frame(height: 2.5).padding(.bottom, (Space.target - line) / 2 - 6)
                    }
                }
                .coordinateSpace(.named(Self.row))
                .padding(.trailing, Space.s)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { proxy.scrollTo(on) }
            .onChange(of: on) { if passing { proxy.scrollTo(on) } else { withAnimation(Motion.glide) { proxy.scrollTo(on) } } }
        }
        // More than there's room for runs out softly.
        .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Space.m) } }
        .frame(height: Space.target)
        .padding(.vertical, (line - Space.target) / 2)          // a fingertip high, but it takes no more room than its words
        .padding(.leading, -Space.s)
    }

    private func name(_ film: FilmStock) -> some View {
        let chosen = film.id == on
        return Button { use(film.id) } label: {
            Text(film.name).font(Theme.heading).lineLimit(1).fixedSize()
                .foregroundStyle(chosen ? Theme.caramel : Theme.soft)
                .padding(.horizontal, Space.s)
                .fingertip()
        }
        .buttonStyle(.press)
        .animation(passing ? nil : Motion.fade, value: chosen)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.row)).midX } action: { places[film.id] = $0 }
        .accessibilityLabel("Film: \(film.displayName)")
        .accessibilityHint(chosen ? "" : "Shows this photo on it")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

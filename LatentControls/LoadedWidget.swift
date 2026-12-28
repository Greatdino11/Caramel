import SwiftUI
import WidgetKit

/// On the Lock Screen: the film that's in the camera and how many photos are on the roll. A tap opens the camera.
struct LoadedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetFeed.loadedKind, provider: LoadedProvider()) { entry in
            LoadedView(loaded: entry.loaded)
        }
        .configurationDisplayName("Film Counter")
        .description("The film in the camera and the photos on your roll. Tap to take one.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LoadedEntry: TimelineEntry {
    let date: Date
    let loaded: WidgetFeed.Loaded
}

struct LoadedProvider: TimelineProvider {
    private var now: LoadedEntry { LoadedEntry(date: .now, loaded: WidgetFeed.readLoaded() ?? .init(film: "Caramel")) }

    func placeholder(in context: Context) -> LoadedEntry { LoadedEntry(date: .now, loaded: .init(film: "Gold 200", count: 24)) }
    func getSnapshot(in context: Context, completion: @escaping (LoadedEntry) -> Void) { completion(context.isPreview ? placeholder(in: context) : now) }
    // The app says when something changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<LoadedEntry>) -> Void) { completion(Timeline(entries: [now], policy: .never)) }
}

private struct LoadedView: View {
    let loaded: WidgetFeed.Loaded
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: CounterDial(count: loaded.count)
            case .accessoryRectangular: FilmPiece(film: loaded.film, count: loaded.count)
            default: Label("\(loaded.film) · \(String(loaded.count))", image: "caramel.candy")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(loaded.film) in the camera, \(loaded.count) photo\(loaded.count == 1 ? "" : "s") on the roll. Opens the camera.")
        .containerBackground(.clear, for: .widget)
        .widgetURL(WidgetLink.camera.url)
    }
}

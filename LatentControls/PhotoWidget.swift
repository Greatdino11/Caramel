import AppIntents
import SwiftUI
import WidgetKit

/// What the photo widget shows.
enum PhotoChoice: String, AppEnum {
    case shuffle, latest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Photo"
    static let caseDisplayRepresentations: [PhotoChoice: DisplayRepresentation] = [
        .shuffle: "A different photo every few hours",
        .latest: "Your latest photo",
    ]
}

struct PhotoWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Caramel Photo"
    static let description = IntentDescription("A photo from your Caramel roll.")

    @Parameter(title: "Show", default: .shuffle)
    var choice: PhotoChoice
}

struct PhotoEntry: TimelineEntry {
    let date: Date
    var image: CGImage?
    var film = ""
    var taken: Date?
    var base: String?
    var isPlaceholder = false
}

struct PhotoProvider: AppIntentTimelineProvider {
    /// How long each shuffled photo stays up.
    private static let interval: TimeInterval = 2 * 3600

    func placeholder(in context: Context) -> PhotoEntry { PhotoEntry(date: .now, isPlaceholder: true) }

    func snapshot(for configuration: PhotoWidgetIntent, in context: Context) async -> PhotoEntry {
        let feed = WidgetFeed.read()
        guard let pick = configuration.choice == .latest ? feed.first : preferred(feed, for: context.family).randomElement()
        else { return PhotoEntry(date: .now) }
        return entry(pick, at: .now, context: context)
    }

    func timeline(for configuration: PhotoWidgetIntent, in context: Context) async -> Timeline<PhotoEntry> {
        let feed = WidgetFeed.read()
        guard !feed.isEmpty else { return Timeline(entries: [PhotoEntry(date: .now)], policy: .never) }
        if configuration.choice == .latest {
            // The app reloads the widget whenever the roll changes.
            return Timeline(entries: [latest(in: context)], policy: .never)
        }
        // A handful of different photos, a couple of hours apart, then shuffle again.
        let picks = Array(preferred(feed, for: context.family).shuffled().prefix(6))
        let entries = picks.enumerated().map { i, pick in
            entry(pick, at: Date.now.addingTimeInterval(Double(i) * Self.interval), context: context)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    func latest(in context: Context) -> PhotoEntry {
        WidgetFeed.read().first.map { entry($0, at: .now, context: context) } ?? PhotoEntry(date: .now)
    }

    /// The wide widget looks best with landscape photos, if there are enough of them.
    private func preferred(_ feed: [WidgetFeed.Entry], for family: WidgetFamily) -> [WidgetFeed.Entry] {
        guard family == .systemMedium else { return feed }
        let wide = feed.filter(\.landscape)
        return wide.count >= 3 ? wide : feed
    }

    private func entry(_ pick: WidgetFeed.Entry, at date: Date, context: Context) -> PhotoEntry {
        PhotoEntry(date: date, image: WidgetFeed.picture(pick, filling: context.displaySize), film: pick.stock, taken: pick.date, base: pick.base)
    }
}

struct PhotoWidgetView: View {
    let entry: PhotoEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var hasBody

    var body: some View {
        Group {
            if let image = entry.image {
                // In the widget itself and not its background, which is taken away on a tinted Home Screen and in StandBy.
                PhotoFace(image: image, film: entry.film, taken: family == .systemSmall ? nil : entry.taken)
                    .clipShape(RoundedRectangle(cornerRadius: hasBody ? 0 : 18, style: .continuous))
            } else if entry.isPlaceholder {
                Color.clear
            } else {
                EmptyFace()
            }
        }
        .containerBackground(WidgetInk.shell, for: .widget)
        .widgetURL((entry.base.map(WidgetLink.photo) ?? .camera).url)
    }
}

struct PhotoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetFeed.kind, intent: PhotoWidgetIntent.self, provider: PhotoProvider()) { entry in
            PhotoWidgetView(entry: entry)
        }
        .configurationDisplayName("Caramel Photo")
        .description("A photo from your roll: a different one every few hours, or your latest.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

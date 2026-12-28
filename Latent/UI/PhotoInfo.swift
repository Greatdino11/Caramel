import ImageIO
import SwiftUI

/// How a photo was taken, as its print remembers it.
struct PhotoFacts: Equatable {
    var shutter, aperture, iso, lens, camera: String?
    var size: String?

    init(_ p: [String: Any], bytes: Int? = nil) {
        let exif = p[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        func number(_ key: CFString, _ from: [String: Any]) -> Double? { (from[key as String] as? NSNumber)?.doubleValue }
        shutter = number(kCGImagePropertyExifExposureTime, exif).flatMap(Self.shutter)
        aperture = number(kCGImagePropertyExifFNumber, exif).map { "f/\($0.formatted(.number.precision(.fractionLength(0...2))))" }
        iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first.map { "\($0.intValue)" }
        lens = (number(kCGImagePropertyExifFocalLenIn35mmFilm, exif) ?? 0) > 0 ? number(kCGImagePropertyExifFocalLenIn35mmFilm, exif).map { "\(Int($0)) mm" } : nil
        camera = tiff[kCGImagePropertyTIFFModel as String] as? String
        if let w = number(kCGImagePropertyPixelWidth, p), let h = number(kCGImagePropertyPixelHeight, p) {
            let mega = (w * h / 1_000_000).formatted(.number.precision(.fractionLength(0...1)))
            size = "\(Int(w)) × \(Int(h)), \(mega) MP" + (bytes.map { ", " + Int64($0).formatted(.byteCount(style: .file)) } ?? "")
        }
    }

    static func read(_ url: URL) -> PhotoFacts {
        PhotoFacts(JPEGEncoder.metadata(of: url), bytes: (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize)
    }

    /// "1/125", or seconds from about a third up.
    static func shutter(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        return seconds < 0.3 ? "1/\(Int((1 / seconds).rounded()))" : "\(seconds.formatted(.number.precision(.fractionLength(0...1)))) s"
    }
}

/// A sheet of part of the screen is the system's own glass where the iPhone has it, with corners to fit the phone's.
/// One that fills the screen, with large text, would turn a cold grey: that one keeps the camera's own.
private struct SheetGlass: ViewModifier {
    let partial: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26, *), partial { content } else { content.presentationBackground(Theme.body).presentationCornerRadius(Radius.sheet) }
    }
}

/// What's behind a photo: the film, the camera's settings, how it was developed.
struct PhotoInfo: View {
    @Environment(AppModel.self) private var model
    let item: RollItem
    /// What explains, on glass: lighter than `Theme.soft`, which is meant for the camera's dark body.
    private static let quiet = Theme.label.opacity(0.8)
    @State private var facts: PhotoFacts?
    @State private var tall: CGFloat = 340

    var body: some View {
        let film = model.stock(for: item), recipe = model.roll.recipe(for: item)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(film?.displayName ?? "Deleted film").font(Theme.title).foregroundStyle(Theme.label)
                        .accessibilityAddTraits(.isHeader)
                    if let blurb = film?.blurb, !blurb.isEmpty { Text(blurb).font(Theme.text).foregroundStyle(Self.quiet) }
                }
                if let facts { plate(facts) }
                VStack(alignment: .leading, spacing: Space.m) {
                    row("Taken", item.date.formatted(date: .complete, time: .shortened))
                    if let size = facts?.size { row("Size", size) }
                    row("Print", Self.print(recipe))
                    if let camera = facts?.camera { row("Camera", camera) }
                }
                if item.hasNegative {
                    ShareLink(items: [item.negativeURL, item.recipeURL]) {
                        Label("Share the negative", systemImage: "film.stack").font(Theme.button).foregroundStyle(Theme.label).fingertip()
                    }
                }
            }
            .padding(.horizontal, Space.xl).padding(.top, Space.xxl).padding(.bottom, Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .task(id: item) {
            let url = item.url
            facts = await Task.detached(priority: .userInitiated) { PhotoFacts.read(url) }.value
        }
        .presentationDetents([.height(tall)])
        .presentationDragIndicator(.visible)
        .modifier(SheetGlass(partial: tall < 520))
        .preferredColorScheme(.dark)
    }

    /// The camera's settings side by side, two by two, or one under the other, as the text size allows.
    @ViewBuilder private func plate(_ f: PhotoFacts) -> some View {
        let all: [(String, String, String)] = [("Shutter", f.shutter, "Shutter speed"), ("Aperture", f.aperture, "Aperture"), ("ISO", f.iso, "ISO"), ("Lens", f.lens, "Lens")]
            .compactMap { name, value, spoken in value.map { (name, $0, spoken) } }
        if !all.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(all.enumerated()), id: \.offset) { i, one in
                        if i > 0 { Rectangle().fill(Theme.line).frame(width: 1, height: 30) }
                        dial(one).frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, Space.l).padding(.horizontal, Space.xs)
                Grid(alignment: .leading, horizontalSpacing: Space.xl, verticalSpacing: Space.l) {
                    ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { i in
                        GridRow { dial(all[i], .leading); if i + 1 < all.count { dial(all[i + 1], .leading) } }
                    }
                }
                .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: Space.l) { ForEach(all, id: \.0) { dial($0, .leading) } }
                    .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        }
    }

    private func dial(_ one: (String, String, String), _ side: HorizontalAlignment = .center) -> some View {
        VStack(alignment: side, spacing: Space.xs) {
            Text(one.1).font(Theme.heading).foregroundStyle(Theme.label)
            Text(one.0).font(Theme.small).foregroundStyle(Theme.soft)
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, Space.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(one.2), \(one.1)")
    }

    private func row(_ name: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text(name).font(Theme.small).foregroundStyle(Self.quiet).frame(width: 66, alignment: .leading)
                Text(value).font(Theme.text).foregroundStyle(Theme.label).frame(minWidth: 200, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(name).font(Theme.small).foregroundStyle(Self.quiet)
                Text(value).font(Theme.text).foregroundStyle(Theme.label)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// How it was developed, in words: only what was changed from plain.
    static func print(_ r: DevelopOptions) -> String {
        var said: [String] = []
        let push = r.pushPull ?? 0
        if abs(push) > 0.04 { said.append("\(push > 0 ? "brighter +" : "darker −")\(abs(push).formatted(.number.precision(.fractionLength(0...1))))") }
        said.append("strength \(Int(((r.strength ?? 1) * 100).rounded()))%")
        if let e = r.expired, e > 0.01 { said.append("expired \(Int((e * 100).rounded()))%") }
        if let s = r.scanner { said.append("\(s.label) scan") }
        if let l = r.portraitLens { said.append("\(l.rawValue) blur") }
        if (r.lightLeak ?? 0) > 0 { said.append("light leak") }
        if r.dust == true { said.append("dust") }
        if r.frame != .none { said.append(r.frame == .film ? "35mm border" : "\(r.frame.rawValue) border") }
        let line = said.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}

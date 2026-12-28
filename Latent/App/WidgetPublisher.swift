import ImageIO
import UniformTypeIdentifiers
import Vision
import WidgetKit

/// Keeps the widgets' feed in step with the roll and the camera: writes small copies of the newest prints into the App Group, drops ones no longer needed,
/// and asks the widgets to refresh.
@MainActor
final class WidgetPublisher {
    static let shared = WidgetPublisher()
    private var pending: Task<Void, Never>?
    private var sources: [Source]?
    private var loaded = WidgetFeed.Loaded()

    private struct Source: Sendable { let url: URL; let base: String; let stock: String; let date: Date }

    func publish(_ items: [RollItem]) {
        sources = items.prefix(WidgetFeed.limit).map {
            Source(url: $0.url, base: $0.base, stock: $0.stock?.displayName ?? "", date: $0.date)
        }
        loaded.count = items.count
        publishSoon()
    }

    /// The film in the camera, by name.
    func load(film: String) {
        guard film != loaded.film else { return }
        loaded.film = film
        publishSoon()
    }

    /// Debounced, so a burst of shots or an import publishes once.
    private func publishSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let sources else { return }
            let loaded = loaded
            let changed = await Task.detached(priority: .utility) { (photos: Self.write(sources), loaded: Self.write(loaded)) }.value
            if changed.photos { WidgetCenter.shared.reloadTimelines(ofKind: WidgetFeed.kind) }
            if changed.loaded { WidgetCenter.shared.reloadTimelines(ofKind: WidgetFeed.loadedKind) }
        }
    }

    // Both return whether anything changed.

    nonisolated private static func write(_ loaded: WidgetFeed.Loaded) -> Bool {
        guard loaded != WidgetFeed.readLoaded(), let url = WidgetFeed.loadedURL, let data = try? JSONEncoder().encode(loaded) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    nonisolated private static func write(_ sources: [Source]) -> Bool {
        guard let folder = WidgetFeed.folder else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let previous = Dictionary(WidgetFeed.read().map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        var entries: [WidgetFeed.Entry] = []
        for s in sources {
            // Name by the print's modification time so a re-developed photo gets a fresh copy.
            let modified = (try? s.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? s.date
            let file = "\(s.base)-\(Int64(modified.timeIntervalSince1970)).jpg"
            let dest = folder.appendingPathComponent(file)
            var landscape = true
            var focus = previous[file]?.focus
            if fm.fileExists(atPath: dest.path) {
                landscape = previous[file]?.landscape ?? Self.isLandscape(dest)
                if focus == nil { focus = whereTheEyeGoes(.init(url: dest)) }
            } else {
                guard let src = CGImageSourceCreateWithURL(s.url as CFURL, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: WidgetFeed.pixelSize,
                      ] as CFDictionary),
                      let out = CGImageDestinationCreateWithURL(dest as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
                else { continue }
                CGImageDestinationAddImage(out, thumb, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                guard CGImageDestinationFinalize(out) else { continue }
                landscape = thumb.width >= thumb.height
                focus = whereTheEyeGoes(.init(cgImage: thumb))
            }
            entries.append(.init(file: file, stock: s.stock, date: s.date, landscape: landscape, base: s.base, focus: focus))
        }
        // Remove copies that fell off the end or were replaced.
        let keep = Set(entries.map(\.file) + ["index.json", "loaded.json"])
        for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) {
            try? fm.removeItem(at: folder.appendingPathComponent(f))
        }
        guard entries != WidgetFeed.read(), let url = WidgetFeed.indexURL,
              let data = try? JSONEncoder().encode(entries) else { return false }
        try? data.write(to: url, options: .atomic)
        return true
    }

    /// The faces if there are any, else whatever stands out: a widget has another shape than the photo, and this is what its crop goes round.
    nonisolated private static func whereTheEyeGoes(_ handler: VNImageRequestHandler) -> CGPoint {
        let faces = VNDetectFaceRectanglesRequest(), standout = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces])
        var found = (faces.results ?? []).map(\.boundingBox)
        if found.isEmpty {
            try? handler.perform([standout])
            found = standout.results?.first?.salientObjects?.map(\.boundingBox) ?? []
        }
        guard let first = found.first else { return CGPoint(x: 0.5, y: 0.45) }
        let all = found.dropFirst().reduce(first) { $0.union($1) }
        return CGPoint(x: all.midX, y: 1 - all.midY)                       // Vision counts from the bottom
    }

    nonisolated private static func isLandscape(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return true }
        return w >= h
    }
}

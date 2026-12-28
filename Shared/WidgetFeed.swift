import CoreGraphics
import Foundation
import ImageIO

/// The widgets' view of the roll: small copies of recent prints, an index, and what's in the camera. Kept by the app in the shared App Group container and
/// read by the widget extension.
enum WidgetFeed {
    static let group = "group.dev.latentcam.app11da0f"
    static let kind = "dev.latentcam.photo"
    static let loadedKind = "dev.latentcam.loaded"
    /// How many recent photos the widget can choose from.
    static let limit = 60
    /// Long edge of the stored copies; plenty for the large widget at 3×.
    static let pixelSize: CGFloat = 1000

    struct Entry: Codable, Hashable {
        let file: String
        let stock: String
        let date: Date
        let landscape: Bool
        /// The photo on the roll. (Missing in an index from an older version.)
        var base: String?
        /// Where the eye goes in it, from the top left (0…1): what a crop keeps.
        var focus: CGPoint?
    }

    /// The film in the camera, and how many photos are on the roll.
    struct Loaded: Codable, Equatable {
        var film = ""
        var count = 0
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Widget", isDirectory: true)
    }

    static var indexURL: URL? { folder?.appendingPathComponent("index.json") }
    static var loadedURL: URL? { folder?.appendingPathComponent("loaded.json") }

    /// Newest first.
    static func read() -> [Entry] {
        guard let url = indexURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    static func readLoaded() -> Loaded? {
        guard let url = loadedURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Loaded.self, from: data)
    }

    /// A photo cut to the widget's shape round what matters in it, and no bigger than it needs, to stay inside the extension's memory.
    static func picture(_ entry: Entry, filling shape: CGSize) -> CGImage? {
        guard let url = folder?.appendingPathComponent(entry.file),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let whole = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixelSize,
              ] as CFDictionary) else { return nil }
        let part = crop(CGSize(width: whole.width, height: whole.height), to: shape, focus: entry.focus ?? CGPoint(x: 0.5, y: 0.45)).integral
        guard part.width > 0, let cut = whole.cropping(to: part) else { return whole }
        let scale = min(1, shape.width * 2.5 / part.width)
        let w = Int(part.width * scale), h = Int(part.height * scale)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: whole.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return cut }
        c.interpolationQuality = .high
        c.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? cut
    }

    /// The largest part of a picture of `size` with the shape of `shape`, round `focus` and never past an edge.
    static func crop(_ size: CGSize, to shape: CGSize, focus: CGPoint) -> CGRect {
        guard size.width > 0, size.height > 0, shape.width > 0, shape.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / shape.width, size.height / shape.height)
        let w = shape.width * scale, h = shape.height * scale
        return CGRect(x: min(max(focus.x * size.width - w / 2, 0), size.width - w),
                      y: min(max(focus.y * size.height - h / 2, 0), size.height - h), width: w, height: h)
    }
}

/// Where a tap on a widget goes.
enum WidgetLink: Equatable {
    case camera, photo(String)

    init?(_ url: URL) {
        guard url.scheme == "latent" else { return nil }
        switch url.host() {
        case "camera": self = .camera
        case "photo" where url.pathComponents.count == 2: self = .photo(url.pathComponents[1])
        default: return nil
        }
    }

    var url: URL? {
        var c = URLComponents()
        c.scheme = "latent"
        switch self {
        case .camera: c.host = "camera"
        case .photo(let base): c.host = "photo"; c.path = "/" + base
        }
        return c.url
    }
}

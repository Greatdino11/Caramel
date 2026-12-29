import CoreLocation
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import UIKit

/// One frame on the roll. Files in Documents/Roll, sharing the base name (capture time in ms):
///   <base>_<stockID>.jpg   the developed print
///   <base>.neg.heic        the negative (neutral scene, 10-bit) for re-developing
///   <base>.recipe.json     DevelopOptions used for the print
///   <base>.first.print     the first print, once the frame has been changed (a JPEG; not named so, as it isn't the print)
///   <base>.first.json      that print's stock and settings
struct RollItem: Identifiable, Hashable {
    let base: String
    let stockID: String
    let date: Date
    let folder: URL
    /// When the current print was made; changes on every re-develop so views and caches refresh.
    var stamp: TimeInterval = 0

    var id: String { base }
    var url: URL { folder.appendingPathComponent("\(base)_\(stockID).jpg") }
    var negativeURL: URL { folder.appendingPathComponent("\(base).neg.heic") }
    var recipeURL: URL { folder.appendingPathComponent("\(base).recipe.json") }
    var photosURL: URL { folder.appendingPathComponent("\(base).photos") }
    /// Present while the Photos copy is behind the roll's print (an edit not yet sent to Photos).
    var photosStaleURL: URL { folder.appendingPathComponent("\(base).photos-stale") }
    var depthURL: URL { folder.appendingPathComponent("\(base).depth.png") }
    var firstPrintURL: URL { folder.appendingPathComponent("\(base).first.print") }
    var firstInfoURL: URL { folder.appendingPathComponent("\(base).first.json") }
    var hasDepth: Bool { FileManager.default.fileExists(atPath: depthURL.path) }
    var stock: FilmStock? { FilmStock.with(id: stockID) }
    var hasNegative: Bool { FileManager.default.fileExists(atPath: negativeURL.path) }
}

@Observable
final class RollStore {
    private(set) var items: [RollItem] = []
    @ObservationIgnored private let folder: URL
    @ObservationIgnored let pictures = PrintPictures()

    init(folder custom: URL? = nil) {
        folder = custom ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Roll", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        items = files.compactMap(parse).sorted { $0.date > $1.date }
    }

    func item(id: String) -> RollItem? { items.first { $0.id == id } }

    /// Where the roll's files live (for export / import).
    var folderURL: URL { folder }

    /// A name for a new frame taken at `date`: never one that's on the roll, in the trash or in `taken`.
    func newBase(for date: Date, taken: Set<String> = []) -> String {
        var ms = Int64(date.timeIntervalSince1970 * 1000)
        while taken.contains(String(ms)) || items.contains(where: { $0.base == String(ms) }) || isTrashed(String(ms)) { ms += 1 }
        return String(ms)
    }

    /// Adds a developed frame. `filedAt` sets its place on the roll (defaults to the capture time); `base` is the name
    /// a shot was kept under while it waited (see `ShotStore`).
    @discardableResult
    func add(_ result: DevelopResult, stock: FilmStock, filedAt: Date? = nil, base kept: String? = nil) throws -> RollItem {
        let base = kept ?? newBase(for: filedAt ?? result.options.date)
        let when = Date(timeIntervalSince1970: (Double(base) ?? 0) / 1000)
        let item = RollItem(base: base, stockID: stock.id, date: when, folder: folder)
        do {
            // The print goes last: a frame counts as on the roll once it has one, so by then the rest is there.
            try JSONEncoder().encode(result.options).write(to: item.recipeURL, options: .atomic)
            if let depth = result.depth { try depth.write(to: item.depthURL, options: .atomic) }
            try result.negative.write(to: item.negativeURL, options: .atomic)
            try result.jpeg.write(to: item.url, options: .atomic)
        } catch {
            // No room: don't leave half a frame.
            for url in [item.url, item.negativeURL, item.depthURL, item.recipeURL] { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        // Newest first. A shot finished late goes where it was taken.
        items.insert(item, at: items.firstIndex { $0.date <= when } ?? items.endIndex)
        return item
    }

    enum Failure: LocalizedError {
        case gone, unreadableRecipe, noOriginal
        var errorDescription: String? {
            switch self {
            case .gone: "That frame is no longer on the roll."
            case .unreadableRecipe: "This frame's settings couldn't be read, so it wasn't changed."
            case .noOriginal: "This frame's original print isn't here any more."
            }
        }
    }

    /// The recipe for re-developing: throws rather than handing back defaults when the file exists but can't be
    /// read, so a re-develop can never overwrite a frame's real settings with blank ones.
    func readRecipe(for item: RollItem) throws -> DevelopOptions {
        guard let data = try? Data(contentsOf: item.recipeURL) else { return DevelopOptions(date: item.date) }   // very old frames
        do { return try DevelopOptions.tolerant(from: data, defaults: DevelopOptions(date: item.date)) } catch { throw Failure.unreadableRecipe }
    }

    /// The recipe for display (defaults if it can't be read).
    func recipe(for item: RollItem) -> DevelopOptions {
        guard let data = try? Data(contentsOf: item.recipeURL),
              let r = try? DevelopOptions.tolerant(from: data, defaults: DevelopOptions(date: item.date)) else {
            return DevelopOptions(date: item.date)
        }
        return r
    }

    /// Swaps in a re-developed print on a new stock. The first time a frame changes, its original print is kept.
    @discardableResult
    func replace(_ item: RollItem, stock: FilmStock, jpeg: Data, options: DevelopOptions) throws -> RollItem {
        // Deleted while developing: don't write it back.
        guard items.contains(where: { $0.id == item.id }) else { throw Failure.gone }
        let updated = RollItem(base: item.base, stockID: stock.id, date: item.date, folder: folder,
                               stamp: Date().timeIntervalSince1970)
        if !sameData(item.url, jpeg) { try keepOriginal(item) }
        try jpeg.write(to: updated.url, options: .atomic)
        try JSONEncoder().encode(options).write(to: updated.recipeURL, options: .atomic)
        settle(item, into: updated)
        return updated
    }

    /// After a new print is written: drops the one before.
    private func settle(_ item: RollItem, into updated: RollItem) {
        // Exactly one print per frame: remove any other "<base>_<stock>.jpg" (an older stock's print).
        // Compared by name: on a device the listed URLs and `updated.url` can spell the same file differently
        // (/private/var vs /var), and comparing whole URLs deleted the print just written.
        for f in files(of: item.base, in: folder) where f.pathExtension == "jpg" && f.lastPathComponent != updated.url.lastPathComponent {
            try? FileManager.default.removeItem(at: f)
        }
        purgeThumbs(item)
        purgeThumbs(updated)
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = updated }
    }

    // MARK: going back

    /// A print the frame had, with its stock and settings. The file is temporary: it's good until the app closes.
    struct Version {
        fileprivate let stockID: String
        fileprivate let print: URL
        fileprivate let recipe: Data?
        /// The frame hadn't been changed yet.
        fileprivate let isOriginal: Bool
        /// Tells one step from another.
        var name: String { print.lastPathComponent }
    }

    private struct First: Codable { let stock: String; let recipe: Data? }

    /// The frame has been changed, and its original print is still here.
    func hasOriginal(_ item: RollItem) -> Bool { FileManager.default.fileExists(atPath: item.firstPrintURL.path) }

    /// The original print's stock and settings.
    func original(of item: RollItem) -> (stockID: String, recipe: DevelopOptions)? {
        guard hasOriginal(item), let first = readFirst(item) else { return nil }
        let blank = DevelopOptions(date: item.date)
        return (first.stock, first.recipe.flatMap { try? DevelopOptions.tolerant(from: $0, defaults: blank) } ?? blank)
    }

    private func readFirst(_ item: RollItem) -> First? {
        (try? Data(contentsOf: item.firstInfoURL)).flatMap { try? JSONDecoder().decode(First.self, from: $0) }
    }

    /// The print itself is kept, not only its settings: the stocks change from one version of the app to the next, so
    /// developing it again wouldn't always give the same picture.
    private func keepOriginal(_ item: RollItem) throws {
        guard !hasOriginal(item), FileManager.default.fileExists(atPath: item.url.path) else { return }
        let first = First(stock: item.stockID, recipe: try? Data(contentsOf: item.recipeURL))
        try JSONEncoder().encode(first).write(to: item.firstInfoURL, options: .atomic)
        try copy(item.url, over: item.firstPrintURL)            // last: the original counts as kept once it's there
    }

    private func dropOriginal(_ item: RollItem) {
        for url in [item.firstPrintURL, item.firstInfoURL] { try? FileManager.default.removeItem(at: url) }
    }

    /// The frame as it is now, to come back to.
    func version(of item: RollItem) throws -> Version {
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("Latent undo \(UUID().uuidString)")
        try FileManager.default.copyItem(at: item.url, to: kept)
        return Version(stockID: item.stockID, print: kept, recipe: try? Data(contentsOf: item.recipeURL), isOriginal: !hasOriginal(item))
    }

    func forget(_ version: Version) { try? FileManager.default.removeItem(at: version.print) }
    func holds(_ version: Version, _ jpeg: Data) -> Bool { sameData(version.print, jpeg) }

    /// Puts back a print the frame had.
    @discardableResult
    func goBack(_ item: RollItem, to version: Version) throws -> RollItem {
        guard items.contains(where: { $0.id == item.id }) else { throw Failure.gone }
        if !version.isOriginal { try keepOriginal(item) }
        let updated = try putBack(version.print, stockID: version.stockID, recipe: version.recipe, on: item)
        if version.isOriginal { dropOriginal(updated) }
        return updated
    }

    /// Puts the original print back. The frame counts as unchanged again.
    @discardableResult
    func goBackToOriginal(_ item: RollItem) throws -> RollItem {
        guard items.contains(where: { $0.id == item.id }) else { throw Failure.gone }
        guard hasOriginal(item), let first = readFirst(item) else { throw Failure.noOriginal }
        let updated = try putBack(item.firstPrintURL, stockID: first.stock, recipe: first.recipe, on: item)
        dropOriginal(updated)
        return updated
    }

    private func putBack(_ print: URL, stockID: String, recipe: Data?, on item: RollItem) throws -> RollItem {
        let updated = RollItem(base: item.base, stockID: stockID, date: item.date, folder: folder,
                               stamp: Date().timeIntervalSince1970)
        try copy(print, over: updated.url)
        if let recipe { try recipe.write(to: updated.recipeURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: updated.recipeURL) }
        settle(item, into: updated)
        return updated
    }

    /// Copies a file into place in one step, over whatever is there. On the phone's disk the copy itself takes no room.
    private func copy(_ file: URL, over place: URL) throws {
        let next = FileManager.default.temporaryDirectory.appendingPathComponent("Latent undo \(UUID().uuidString)")
        try FileManager.default.copyItem(at: file, to: next)
        guard rename(next.path, place.path) == 0 else {
            try? FileManager.default.removeItem(at: next)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func sameData(_ url: URL, _ data: Data) -> Bool { (try? Data(contentsOf: url, options: .mappedIfSafe)) == data }

    /// Lets go of the original prints of changed frames. The frames stay as they are.
    func discardOriginals() {
        for item in items where hasOriginal(item) { dropOriginal(item) }
        items = items
    }

    /// Frames that have a negative but lost their print (left that way by an old bug): base names and dates.
    func printlessNegatives() -> [(base: String, date: Date)] {
        let names = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).map(\.lastPathComponent)
        let printed = Set(names.filter { $0.hasSuffix(".jpg") }.compactMap { $0.split(separator: "_").first.map(String.init) })
        return names.filter { $0.hasSuffix(".neg.heic") }
            .map { String($0.dropLast(".neg.heic".count)) }
            .filter { !printed.contains($0) }
            .compactMap { base in Double(base).map { (base, Date(timeIntervalSince1970: $0 / 1000)) } }
    }

    /// Puts a re-made print back for a frame that lost it, and brings the frame back onto the roll.
    @discardableResult
    func restorePrint(base: String, date: Date, stock: FilmStock, jpeg: Data, options: DevelopOptions) throws -> RollItem {
        let item = RollItem(base: base, stockID: stock.id, date: date, folder: folder, stamp: Date().timeIntervalSince1970)
        try jpeg.write(to: item.url, options: .atomic)
        try JSONEncoder().encode(options).write(to: item.recipeURL, options: .atomic)
        reload()
        return item
    }

    /// The Photos asset this frame was saved as, if any.
    func photosID(for item: RollItem) -> String? {
        (try? String(contentsOf: item.photosURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// When a frame's print was last written; re-developing changes it.
    func printMade(_ item: RollItem) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: item.url.path))?[.modificationDate] as? Date
    }

    /// Marks a frame's Photos copy as behind (kept on disk, so it survives the app closing).
    func markPhotosStale(_ item: RollItem) { try? Data().write(to: item.photosStaleURL) }
    func clearPhotosStale(_ item: RollItem) { try? FileManager.default.removeItem(at: item.photosStaleURL) }
    /// Frames whose Photos copy needs updating.
    func photosStaleItems() -> [RollItem] {
        items.filter { FileManager.default.fileExists(atPath: $0.photosStaleURL.path) }
    }

    func setPhotosID(_ id: String?, for item: RollItem) {
        if let id { try? id.write(to: item.photosURL, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: item.photosURL) }
    }

    // MARK: trash

    /// Every deleted frame waits here, with its negative, until the user puts it back or clears it: nothing on the
    /// roll is ever erased directly, and nothing here is erased by itself.
    @ObservationIgnored private lazy var trashFolder: URL = {
        let url = folder.deletingLastPathComponent().appendingPathComponent("RollTrash", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Beside each trashed frame: when it was deleted and, on a second line, `latentOnly` if its photo wasn't.
    private func marker(_ base: String) -> URL { trashFolder.appendingPathComponent("\(base).trashed") }
    private static let latentOnly = "latent-only"

    private func readMarker(_ base: String) -> (when: Date?, latentOnly: Bool) {
        let lines = ((try? String(contentsOf: marker(base), encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).map(String.init)
        return (lines.first.flatMap { ISO8601DateFormatter().date(from: $0) }, lines.dropFirst().first == Self.latentOnly)
    }

    private func files(of base: String, in dir: URL) -> [URL] { filesByFrame(in: dir)[base] ?? [] }

    /// Each frame's files in a folder, by base name, with the print last: a frame counts as there once it has one.
    private func filesByFrame(in dir: URL) -> [String: [URL]] {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return Dictionary(grouping: all) { String($0.lastPathComponent.prefix { $0 != "_" && $0 != "." }) }
            .mapValues { $0.filter { $0.pathExtension != "jpg" } + $0.filter { $0.pathExtension == "jpg" } }
    }

    /// Moves frames (print, negative, recipe, depth, Photos link) into the trash, and returns their names there.
    /// `photoToo`: their photos were deleted as well, so a frame comes back by itself if its photo is recovered.
    @discardableResult
    func trash(_ gone: [RollItem], photoToo: Bool) -> [String] {
        let fm = FileManager.default
        let onRoll = filesByFrame(in: folder)
        var inTrash = Set(filesByFrame(in: trashFolder).keys)
        let bases = Set(gone.map(\.base)), leaving = items.filter { bases.contains($0.base) }
        var names: [String] = []
        for item in leaving {
            var name = item.base            // an earlier frame of the same moment may be in there: keep both
            while inTrash.contains(name) { name = Self.next(name) }
            inTrash.insert(name)
            let note = ISO8601DateFormatter().string(from: Date()) + (photoToo ? "" : "\n" + Self.latentOnly)
            try? note.write(to: marker(name), atomically: true, encoding: .utf8)
            for f in onRoll[item.base] ?? [] {
                try? fm.moveItem(at: f, to: trashFolder.appendingPathComponent(name + f.lastPathComponent.dropFirst(item.base.count)))
            }
            purgeThumbs(item)
            names.append(name)
        }
        items.removeAll { bases.contains($0.base) }
        return names
    }

    private static func next(_ base: String) -> String { Int64(base).map { String($0 + 1) } ?? base + "1" }

    /// Trashed frames whose photo was deleted too, and the Photos asset each was linked to.
    func trashedPhotoLinks() -> [(base: String, photosID: String)] {
        ((try? FileManager.default.contentsOfDirectory(at: trashFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "photos" }
            .compactMap { url in
                let base = url.deletingPathExtension().lastPathComponent
                guard let id = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                      !id.isEmpty, !readMarker(base).latentOnly else { return nil }
                return (base, id)
            }
    }

    /// The photo of a frame that was deleted while Photos was still taking it in.
    func setPhotosID(_ id: String, forTrashed base: String) {
        guard isTrashed(base) else { return }
        try? id.write(to: trashFolder.appendingPathComponent("\(base).photos"), atomically: true, encoding: .utf8)
    }

    private func isTrashed(_ base: String) -> Bool { FileManager.default.fileExists(atPath: marker(base).path) }

    /// Puts trashed frames back on the roll.
    func restore(_ bases: [String]) {
        let fm = FileManager.default
        let inTrash = filesByFrame(in: trashFolder)
        var onRoll = Set(items.map(\.base))
        for base in bases {
            guard let files = inTrash[base] else { continue }
            var name = base                 // the same moment may be on the roll again (imported twice): keep both
            while onRoll.contains(name) { name = Self.next(name) }
            onRoll.insert(name)
            do {
                for f in files where f.pathExtension != "trashed" {
                    let place = folder.appendingPathComponent(name + f.lastPathComponent.dropFirst(base.count))
                    try? fm.removeItem(at: place)       // only a leftover: there's no print by this name
                    try fm.moveItem(at: f, to: place)
                }
                try? fm.removeItem(at: marker(base))
            } catch { continue }            // what's left stays in the trash, to try again
        }
        reload()
    }

    /// Frames in the trash and when each was deleted, last deleted first.
    func trashedFrames() -> [(item: RollItem, removed: Date?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: trashFolder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { parse($0, in: trashFolder) }
            .map { ($0, readMarker($0.base).when) }
            .sorted { ($0.1 ?? .distantPast, $0.0.date) > ($1.1 ?? .distantPast, $1.0.date) }
    }

    /// The same off the main thread.
    func trashed() async -> [(item: RollItem, removed: Date?)] {
        _ = trashFolder                 // made here, so that two threads can't both make it
        return await Task.detached(priority: .userInitiated) { self.trashedFrames() }.value
    }

    /// Erases trashed frames for good: the only place that happens, and only ever on the user's request.
    func erase(_ bases: [String]) {
        let inTrash = filesByFrame(in: trashFolder)
        for f in bases.flatMap({ inTrash[$0] ?? [] }) { try? FileManager.default.removeItem(at: f) }
    }

    // MARK: storage

    struct Usage: Equatable {
        var prints: Int64 = 0; var negatives: Int64 = 0; var negativeCount = 0; var deleted: Int64 = 0; var deletedCount = 0; var originals: Int64 = 0; var originalCount = 0
        /// The negatives that `discardNegatives(olderThan: 30)` would delete.
        var oldNegatives: Int64 = 0; var oldNegativeCount = 0
        /// Recipes, depth maps and notes.
        var rest: Int64 = 0
        var total: Int64 { prints + rest + negatives + originals + deleted }
    }

    func usage() -> Usage { Self.usage(roll: folder, trash: trashFolder) }

    /// The same off the main thread: a long roll is thousands of files.
    func measured() async -> Usage {
        let roll = folder, trash = trashFolder
        return await Task.detached(priority: .userInitiated) { Self.usage(roll: roll, trash: trash) }.value
    }

    private static func usage(roll: URL, trash: URL) -> Usage {
        var u = Usage()
        let files = (try? FileManager.default.contentsOfDirectory(at: roll, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let old = Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970 * 1000
        for f in files {
            let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), name = f.lastPathComponent
            if name.hasSuffix(".neg.heic") {
                u.negatives += size; u.negativeCount += 1
                if let taken = Double(name.dropLast(".neg.heic".count)), taken < old { u.oldNegatives += size; u.oldNegativeCount += 1 }
            }
            else if f.pathExtension == "jpg" { u.prints += size }
            else if name.hasSuffix(".first.print") { u.originals += size; u.originalCount += 1 }
            else { u.rest += size }
        }
        for f in (try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
            u.deleted += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if f.pathExtension == "jpg" { u.deletedCount += 1 }
        }
        return u
    }

    /// Deletes negatives (frames stay, but can no longer be re-developed). `olderThan` limits it to older frames.
    func discardNegatives(olderThan days: Int? = nil) {
        let cutoff = days.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        for item in items where cutoff == nil || item.date < cutoff! {
            try? FileManager.default.removeItem(at: item.negativeURL)
        }
        items = items   // refresh hasNegative in views
    }

    /// The picture if it's at hand, at once.
    func picture(at item: RollItem, _ maxPixel: Int) -> UIImage? { pictures.now(item, maxPixel) }
    func thumbnail(for item: RollItem, maxPixel: Int = 400) async -> UIImage? { await pictures.picture(item, maxPixel) }

    private func purgeThumbs(_ item: RollItem) { pictures.forget(item) }

    static func downsample(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func parse(_ url: URL) -> RollItem? { parse(url, in: folder) }

    private func parse(_ url: URL, in dir: URL) -> RollItem? {
        guard url.pathExtension == "jpg" else { return nil }
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, let ms = Double(parts[0]) else { return nil }
        return RollItem(base: String(parts[0]), stockID: String(parts[1]), date: Date(timeIntervalSince1970: ms / 1000), folder: dir)
    }
}

/// Saving to Photos. Each roll frame maps to one Photos asset, which is edited in place when re-developed.
/// When the original (RAW/HEIC) is kept, it is the asset's base image and the print is a Photos edit on top,
/// so Photos ▸ Edit ▸ Revert brings the original back.
enum PhotoLibrary {
    static let formatID = "dev.latentcam.develop"

    enum Failure: LocalizedError {
        case denied, missing
        var errorDescription: String? {
            switch self {
            case .denied: "Allow Caramel to access Photos in Settings to save there."
            case .missing: "The photo is no longer in your library."
            }
        }
    }

    static func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw Failure.denied }
    }

    /// Deletes these assets from the library (they go to Photos' Recently Deleted, after iOS asks the user).
    /// Returns the ones that were found; throws if the user says no.
    @discardableResult
    static func delete(ids: [String]) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let fetch = PHFetchOptions(); fetch.includeHiddenAssets = true
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: fetch)
        guard assets.count > 0 else { return [] }
        var found = Set<String>()
        assets.enumerateObjects { asset, _, _ in found.insert(asset.localIdentifier) }
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets) }
        return found
    }

    /// A new photo's local identifier. `finished`: false if the original is in the library but the print isn't on top
    /// of it yet (that's an edit, which can be made again).
    struct Added { let id: String; var finished = true }

    /// Adds a new asset. `expect` hears its local identifier just before it's made.
    @discardableResult
    static func create(print: Data, original: Data?, recipe: Data, location: CLLocation?, date: Date,
                       expect: @escaping (String) -> Void = { _ in }) async throws -> Added {
        try await authorize()
        var placeholder: String?
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: original ?? print, options: nil)
            req.creationDate = date
            req.location = location
            placeholder = req.placeholderForCreatedAsset?.localIdentifier
            if let placeholder { expect(placeholder) }
        }
        guard let id = placeholder else { throw Failure.missing }
        guard original != nil else { return Added(id: id) }
        do { try await applyEdit(id: id, print: print, recipe: recipe) } catch { return Added(id: id, finished: false) }
        return Added(id: id)
    }

    /// Replaces the asset's current look with a new print (keeps the original underneath).
    static func applyEdit(id: String, print: Data, recipe: Data) async throws {
        try await authorize()
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw Failure.missing }
        let input: PHContentEditingInput = try await withCheckedThrowingContinuation { cont in
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = true
            options.canHandleAdjustmentData = { $0.formatIdentifier == formatID }
            asset.requestContentEditingInput(with: options) { input, info in
                if let input { cont.resume(returning: input) }
                else { cont.resume(throwing: (info[PHContentEditingInputErrorKey] as? Error) ?? Failure.missing) }
            }
        }
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PHAdjustmentData(formatIdentifier: formatID, formatVersion: "1", data: recipe)
        try print.write(to: output.renderedContentURL, options: .atomic)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).contentEditingOutput = output
        }
    }

    /// `print` is a file, not its contents: a few hundred prints don't fit in memory.
    struct Edit { let assetID: String; let print: URL; let recipe: Data }

    /// Applies several prints to their Photos assets in one library change (one write, one iCloud sync) instead of
    /// one per frame. Each takes memory until the change is made, so callers pass a few at a time. One asset failing to
    /// prepare (say, an iCloud download) doesn't sink the rest: it's simply not in `done`, so the caller tries it again
    /// later. `missing`: assets no longer in the library.
    static func applyEdits(_ edits: [Edit]) async throws -> (done: [String], missing: [String]) {
        guard !edits.isEmpty else { return ([], []) }
        try await authorize()
        // With access to selected photos only, one that isn't found may still be there.
        let seesAll = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        var missing: [String] = []
        var prepared: [(PHAsset, PHContentEditingOutput, String)] = []
        let fetch = PHFetchOptions(); fetch.includeHiddenAssets = true
        for e in edits {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [e.assetID], options: fetch).firstObject else {
                if seesAll { missing.append(e.assetID) }
                continue
            }
            let input: PHContentEditingInput? = try? await withCheckedThrowingContinuation { cont in
                let options = PHContentEditingInputRequestOptions()
                options.isNetworkAccessAllowed = true
                options.canHandleAdjustmentData = { $0.formatIdentifier == formatID }
                asset.requestContentEditingInput(with: options) { input, info in
                    if let input { cont.resume(returning: input) }
                    else { cont.resume(throwing: (info[PHContentEditingInputErrorKey] as? Error) ?? Failure.missing) }
                }
            }
            guard let input else { continue }
            let output = PHContentEditingOutput(contentEditingInput: input)
            output.adjustmentData = PHAdjustmentData(formatIdentifier: formatID, formatVersion: "1", data: e.recipe)
            let place = output.renderedContentURL
            try? FileManager.default.removeItem(at: place)
            guard (try? FileManager.default.copyItem(at: e.print, to: place)) != nil else { continue }
            prepared.append((asset, output, e.assetID))
        }
        guard !prepared.isEmpty else { return ([], missing) }
        try await PHPhotoLibrary.shared().performChanges {
            for (asset, output, _) in prepared { PHAssetChangeRequest(for: asset).contentEditingOutput = output }
        }
        return (prepared.map(\.2), missing)
    }

    /// The original underneath a photo Latent saved with "Keep the original underneath": the RAW or HEIC that was
    /// developed, not the print shown on top. nil for any other photo (including Latent prints saved on their own,
    /// whose negative isn't in the library).
    static func latentOriginal(id: String) async -> (data: Data, isRAW: Bool, type: String)? {
        let fetch = PHFetchOptions(); fetch.includeHiddenAssets = true
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: fetch).firstObject else { return nil }
        // Is the current look Latent's own edit?
        let ours: Bool = await withCheckedContinuation { cont in
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = true
            options.canHandleAdjustmentData = { $0.formatIdentifier == formatID }
            asset.requestContentEditingInput(with: options) { input, _ in
                cont.resume(returning: input?.adjustmentData?.formatIdentifier == formatID)
            }
        }
        guard ours else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        let raw = resources.first { $0.type == .alternatePhoto && (UTType($0.uniformTypeIdentifier)?.conforms(to: .rawImage) ?? false) }
        guard let original = raw ?? resources.first(where: { $0.type == .photo }) else { return nil }
        let options = PHAssetResourceRequestOptions(); options.isNetworkAccessAllowed = true
        var data = Data()
        let ok: Bool = await withCheckedContinuation { cont in
            PHAssetResourceManager.default().requestData(for: original, options: options) { data.append($0) } completionHandler: {
                cont.resume(returning: $0 == nil)
            }
        }
        guard ok, !data.isEmpty else { return nil }
        let type = original.uniformTypeIdentifier
        return (data, UTType(type)?.conforms(to: .rawImage) ?? false, type)
    }

    /// What iCloud Photos calls these photos, for the ones it knows: the same on every device with that library.
    static func cloudNames(_ ids: [String]) async -> [String: String] {
        guard !ids.isEmpty, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: ids).compactMapValues { try? $0.get().stringValue }
        }.value
    }

    /// Looks for photos by identifier (the same iPhone, or one set up from its backup), then by iCloud name (another
    /// iPhone). Never by date: that could match someone's own photo, and Latent edits the photos it's linked to.
    static func find(_ refs: [String: PhotoRef]) async -> [String: String]? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        return await Task.detached(priority: .userInitiated) {
            func here(_ ids: [String]) -> Set<String> {
                let fetch = PHFetchOptions(); fetch.includeHiddenAssets = true
                var found = Set<String>()
                PHAsset.fetchAssets(withLocalIdentifiers: ids, options: fetch).enumerateObjects { a, _, _ in found.insert(a.localIdentifier) }
                return found
            }
            let same = here(refs.values.map(\.id))
            var found = refs.filter { same.contains($0.value.id) }.mapValues(\.id)
            let names = refs.filter { found[$0.key] == nil }.compactMapValues { $0.cloud.map(PHCloudIdentifier.init(stringValue:)) }
            guard !names.isEmpty else { return found }
            let mapped = PHPhotoLibrary.shared().localIdentifierMappings(for: Array(Set(names.values)))
            for (base, name) in names { if case .success(let id)? = mapped[name] { found[base] = id } }
            return found
        }.value
    }

    static func exists(_ id: String) -> Bool {
        let fetch = PHFetchOptions(); fetch.includeHiddenAssets = true
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: fetch).firstObject != nil
    }
}

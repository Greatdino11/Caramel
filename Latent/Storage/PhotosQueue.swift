import CoreLocation
import Foundation
import Photos

/// Frames on the roll that still have to reach the Photos library, kept on disk. A frame is noted here before it's
/// handed to Photos and let go once the two are linked, so a save that fails (access is off, the phone is full, the
/// app was closed) is made later instead of forgotten.
///
/// Files in Documents/ForPhotos, sharing the frame's base name:
///   <base>.print      the copy made for Photos, when it isn't simply the print on the roll
///   <base>.original   the camera's file, when it's to be kept underneath the print
///   <base>.json       the rest (`Entry`), written last: the frame is owed once it exists
///   <base>.asset      the photo that was about to be made, so one that did get made isn't made twice
actor PhotosQueue {
    struct Entry: Codable {
        let base: String
        /// When the picture was taken.
        let date: Date
        /// When the roll's print was made. If it has been re-developed since, `<base>.print` is out of date.
        let printMade: Date?
        private let place: Data?

        init(base: String, date: Date, printMade: Date?, location: CLLocation?) {
            self.base = base
            self.date = date
            self.printMade = printMade
            place = location.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        }

        var location: CLLocation? { place.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CLLocation.self, from: $0) } }
    }

    private let folder: URL

    init(folder: URL) { self.folder = folder }

    private nonisolated func url(_ base: String, _ ext: String) -> URL { folder.appendingPathComponent("\(base).\(ext)") }

    /// Notes a frame as owed to Photos. Short of room for the copies, it's noted without them (the roll's print is
    /// used instead). Throws if it couldn't even be noted.
    func add(_ entry: Entry, print: Data?, original: Data?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = try JSONEncoder().encode(entry)
        do {
            try print?.write(to: url(entry.base, "print"), options: .atomic)
            try original?.write(to: url(entry.base, "original"), options: .atomic)
            try note.write(to: url(entry.base, "json"), options: .atomic)
        } catch {
            remove(entry.base)
            try note.write(to: url(entry.base, "json"), options: .atomic)
        }
    }

    /// Every frame owed, oldest first. Clears away the remains of one the app was closed in the middle of noting.
    func waiting() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for base in Set(files.map { $0.deletingPathExtension().lastPathComponent }) where !has(base) { remove(base) }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) } }
            .sorted { $0.base < $1.base }
    }

    func has(_ base: String) -> Bool { FileManager.default.fileExists(atPath: url(base, "json").path) }
    func print(_ base: String) -> Data? { try? Data(contentsOf: url(base, "print")) }
    func original(_ base: String) -> Data? { try? Data(contentsOf: url(base, "original")) }

    /// Photos has the frame, or it isn't wanted there any more. The note goes first: without it the rest is cleared.
    func remove(_ base: String) {
        for ext in ["json", "print", "original", "asset"] { try? FileManager.default.removeItem(at: url(base, ext)) }
    }

    /// Called from inside the library change, just before Photos makes the photo.
    nonisolated func expect(_ asset: String, for base: String) {
        try? asset.write(to: url(base, "asset"), atomically: true, encoding: .utf8)
    }
    func expected(_ base: String) -> String? { try? String(contentsOf: url(base, "asset"), encoding: .utf8) }

    /// Room the waiting copies take up.
    func size() -> Int64 {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0) }
    }
}

/// What keeping frames in step needs from the photo library. Tests put their own in its place.
struct PhotosDoor {
    /// The user (or a restriction) has said no. Not having been asked yet isn't a refusal.
    var isRefused: () -> Bool
    var authorize: () async throws -> Void
    /// Adds a photo. `expect` hears its identifier just before it's made.
    var add: (_ print: Data, _ original: Data?, _ recipe: Data, _ location: CLLocation?, _ date: Date,
              _ expect: @escaping (String) -> Void) async throws -> PhotoLibrary.Added
    var exists: (String) -> Bool
    /// Puts new prints on photos already there.
    var update: ([PhotoLibrary.Edit]) async throws -> (done: [String], missing: [String])
    /// Deletes photos, after iOS asks the user. Returns the ones it found.
    var delete: ([String]) async throws -> Set<String>
    /// What iCloud Photos calls these photos, for the ones it knows.
    var cloudNames: ([String]) async -> [String: String]
    /// Looks for photos an imported roll was linked to. Returns the identifiers of the ones that are here, by base name;
    /// nil if Latent can't see the whole library, so can't tell.
    var find: ([String: PhotoRef]) async -> [String: String]?
    /// iOS hasn't asked about Photos yet.
    var isUndecided: () -> Bool = { false }

    static let library = PhotosDoor(
        isRefused: {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            return status == .denied || status == .restricted
        },
        authorize: PhotoLibrary.authorize,
        add: { try await PhotoLibrary.create(print: $0, original: $1, recipe: $2, location: $3, date: $4, expect: $5) },
        exists: PhotoLibrary.exists,
        update: PhotoLibrary.applyEdits,
        delete: PhotoLibrary.delete,
        cloudNames: PhotoLibrary.cloudNames,
        find: PhotoLibrary.find,
        isUndecided: { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined })
}

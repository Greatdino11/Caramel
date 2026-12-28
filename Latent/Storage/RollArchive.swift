import Foundation

/// A whole roll in one file, for backing it up or moving it to a reinstalled copy of the app (e.g. via SideStore).
/// Format: "LATROLL1", then for each file: name length (UInt32), UTF-8 name, data length (UInt64), bytes.
/// Written and read one file at a time, so big rolls never sit in memory at once.
enum RollArchive {
    static let fileExtension = "latentroll"
    private static let magic = Data("LATROLL1".utf8)

    enum Failure: LocalizedError, Equatable {
        case notAnArchive, truncated
        case noRoom(needs: Int64, free: Int64)
        var errorDescription: String? {
            switch self {
            case .notAnArchive: return "That file isn't a Caramel roll."
            case .truncated: return "The roll file is incomplete."
            case .noRoom(let needs, let free):
                let b = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                return "This needs \(b(needs)) free, and there's \(b(max(0, free))). Make room for \(b(needs - max(0, free))) more and try again."
            }
        }
    }

    /// Carries the user's own stocks, so frames shot on them can still be re-developed after an import.
    static let stocksEntry = "latent-stocks.json"
    /// What else belongs to the roll. Older versions of the app ignore it.
    private static let aboutEntry = "latent-roll.json"
    /// Comes last: a file that has `aboutEntry` but not this was cut short.
    private static let endEntry = "latent-end"
    private static let ownEntries: Set<String> = [stocksEntry, aboutEntry, endEntry]

    /// New fields must be optional, or older files won't read.
    struct About: Codable, Equatable {
        /// Each frame's photo in Photos, by base name.
        var photos: [String: PhotoRef] = [:]
        /// Names given to days on the roll.
        var dayNames: [String: String] = [:]
    }

    /// Left free on top of what a file takes, so the phone isn't filled to the last byte.
    static let spareRoom: Int64 = 300_000_000

    /// Room on this iPhone, counting what iOS would clear for something the user asked for.
    static func freeRoom() -> Int64 {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    // MARK: out

    /// Writes every roll file (prints, negatives, recipes, depth) plus `stocks` and `about` to a new archive and returns
    /// its URL. `progress` hears bytes done and in all. Stops when its task is cancelled. If it doesn't finish, for any
    /// reason, nothing is left behind.
    static func export(from folder: URL, stocks: Data? = nil, about: About = About(), free: Int64 = freeRoom(),
                       progress: (Int64, Int64) -> Void = { _, _ in }) throws -> URL {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .filter { !$0.hasDirectoryPath && $0.pathExtension != "photos" && $0.pathExtension != "photos-stale"
                      && !ownEntries.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let total = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard free >= total + spareRoom else { throw Failure.noRoom(needs: total + spareRoom, free: free) }

        let stamp = DateFormatter(); stamp.dateFormat = "yyyy-MM-dd"
        let out = fm.temporaryDirectory.appendingPathComponent("Caramel Roll \(stamp.string(from: Date())).\(fileExtension)")
        try? fm.removeItem(at: out)
        fm.createFile(atPath: out.path, contents: nil)
        do {
            let handle = try FileHandle(forWritingTo: out)
            defer { try? handle.close() }
            func put(_ name: String, _ data: Data) throws {
                let name = Data(name.utf8)
                var head = withUnsafeBytes(of: UInt32(name.count).littleEndian) { Data($0) } + name
                head += withUnsafeBytes(of: UInt64(data.count).littleEndian) { Data($0) }
                try handle.write(contentsOf: head)
                try handle.write(contentsOf: data)
            }
            try handle.write(contentsOf: magic)
            if let stocks { try put(stocksEntry, stocks) }
            try put(aboutEntry, JSONEncoder().encode(about))
            var done: Int64 = 0
            var gone: [String] = []
            progress(0, total)
            for file in files {
                try Task.checkCancellation()
                try autoreleasepool {
                    do {
                        let data = try Data(contentsOf: file, options: .mappedIfSafe)
                        try put(file.lastPathComponent, data)
                        done += Int64(data.count)
                    } catch where !fm.fileExists(atPath: file.path) {
                        // Re-developed onto another stock (or deleted) meanwhile.
                        if file.pathExtension == "jpg" { gone.append(base(of: file.lastPathComponent)) }
                    }
                }
                progress(min(done, total), total)
            }
            if !gone.isEmpty {
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                where file.pathExtension == "jpg" && gone.contains(base(of: file.lastPathComponent)) {
                    try put(file.lastPathComponent, Data(contentsOf: file))
                }
            }
            try put(endEntry, Data())
            try handle.synchronize()
        } catch {
            try? fm.removeItem(at: out)
            throw error
        }
        return out
    }

    private static func base(of name: String) -> String { String(name.prefix { $0 != "_" && $0 != "." }) }

    // MARK: in

    struct Imported {
        /// Files and whole frames added to the roll.
        var added = 0, frames = 0
        var stocks: Data?
        var about: About?
        /// Why it stopped early, if it did. What was added stays.
        var problem: Error?
    }

    private struct Entry { let name: String; let at: UInt64; let size: Int }

    /// What's in an archive, without reading the files themselves. `whole`: false if it's cut short.
    private static func contents(_ handle: FileHandle, size total: UInt64) throws -> (entries: [Entry], whole: Bool) {
        guard try handle.read(upToCount: magic.count) == magic else { throw Failure.notAnArchive }
        var entries: [Entry] = []
        while let lenData = try handle.read(upToCount: 4), !lenData.isEmpty {
            guard lenData.count == 4 else { return (entries, false) }
            let nameLen = Int(lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
            guard nameLen > 0, nameLen < 1024, let nameData = try handle.read(upToCount: nameLen), nameData.count == nameLen,
                  let name = String(data: nameData, encoding: .utf8),
                  let sizeData = try handle.read(upToCount: 8), sizeData.count == 8 else { return (entries, false) }
            let size = sizeData.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian
            let at = try handle.offset()
            // No single roll file is 4 GB: a corrupt length.
            guard size < 4 << 30, at + size <= total else { return (entries, false) }
            entries.append(Entry(name: name, at: at, size: Int(size)))
            try handle.seek(toOffset: at + size)
        }
        let names = Set(entries.map(\.name))
        return (entries, !names.contains(aboutEntry) || names.contains(endEntry))
    }

    /// Puts an archive's frames into the roll folder. What's on the roll already is kept as it is. Throws if the file
    /// isn't an archive or there's no room, before adding anything; a file that's cut short gives what it has.
    static func importArchive(_ url: URL, into folder: URL, free: Int64 = freeRoom(),
                              progress: (Int64, Int64) -> Void = { _, _ in }) throws -> Imported {
        let fm = FileManager.default
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        let (entries, whole) = try contents(handle, size: size)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        func read(_ e: Entry) throws -> Data {
            guard e.size > 0 else { return Data() }
            try handle.seek(toOffset: e.at)
            guard let data = try handle.read(upToCount: e.size), data.count == e.size else { throw Failure.truncated }
            return data
        }
        var result = Imported()
        if let e = entries.last(where: { $0.name == stocksEntry }) { result.stocks = try read(e) }
        if let e = entries.last(where: { $0.name == aboutEntry }) { result.about = try? JSONDecoder().decode(About.self, from: read(e)) }

        let here = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
        let printed = Set(here.filter { $0.hasSuffix(".jpg") }.map(base))
        let wanted = entries.filter { e in
            // Plain file names only: never let an archive write outside the roll folder.
            let safe = (e.name as NSString).lastPathComponent, kind = (safe as NSString).pathExtension
            guard !safe.isEmpty, safe == e.name, !safe.hasPrefix("."), !ownEntries.contains(safe) else { return false }
            // Links older archives had: they'd only confuse the sync. Newer ones carry them in `about`.
            guard kind != "photos", kind != "photos-stale", !here.contains(safe) else { return false }
            // Re-developed since the archive was made: a frame has one print, and the roll's is the newer. Its original
            // print goes with it.
            return !((kind == "jpg" || safe.contains(".first.")) && printed.contains(base(of: safe)))
        }
        let total = wanted.reduce(Int64(0)) { $0 + Int64($1.size) }
        guard wanted.isEmpty || free >= total + spareRoom else { throw Failure.noRoom(needs: total + spareRoom, free: free) }

        var done: Int64 = 0
        progress(0, total)
        do {
            for e in wanted {
                try Task.checkCancellation()
                try autoreleasepool { try read(e).write(to: folder.appendingPathComponent(e.name), options: .atomic) }
                result.added += 1
                if e.name.hasSuffix(".jpg") { result.frames += 1 }
                done += Int64(e.size)
                progress(done, total)
            }
            if !whole { result.problem = Failure.truncated }
        } catch { result.problem = error }
        return result
    }
}

/// Where a frame's photo is in Photos.
struct PhotoRef: Codable, Equatable {
    /// Its identifier on the iPhone it was saved from. It's random, so if it's found, it's the same photo.
    var id: String
    /// Its name in iCloud Photos, which holds on every device with that library.
    var cloud: String?
    /// The roll's print was newer than the one in Photos.
    var behind = false
}

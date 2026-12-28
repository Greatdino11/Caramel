import XCTest
@testable import Latent

/// A packed roll holds everything or says it doesn't, and frames brought back find the photos they had in Photos.
@MainActor
final class BackupTests: XCTestCase {
    /// Stands in for the photo library: identifiers, and the iCloud name of each.
    private final class Library {
        var photos: [String: String] = [:]
        var seesAll = true
        var added = 0
        var updated: [String] = []
        /// Happens while Photos is looking.
        var whileLooking: (() -> Void)?
        var door: PhotosDoor {
            PhotosDoor(isRefused: { false }, authorize: {},
                       add: { _, _, _, _, _, _ in self.added += 1; return .init(id: "NEW-\(self.added)") },
                       exists: { self.photos[$0] != nil },
                       update: { edits in self.updated += edits.map(\.assetID); return (edits.map(\.assetID), []) },
                       delete: { _ in [] },
                       cloudNames: { ids in self.photos.filter { ids.contains($0.key) } },
                       find: { refs in
                           guard self.seesAll else { return nil }
                           self.whileLooking?()
                           return refs.compactMapValues { ref in
                               self.photos[ref.id] != nil ? ref.id : self.photos.first { $0.value == ref.cloud }?.key
                           }
                       })
        }
    }

    private var dir: URL!
    private var phone: Library!
    private var savedNames: [String: String] = [:]
    private let a = "1800000000100", b = "1800000000200", c = "1800000000300"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        phone = Library()
        savedNames = Preferences().dayNames
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        Preferences().dayNames = savedNames
    }

    private func openApp(_ name: String, _ library: Library) -> AppModel {
        AppModel(roll: RollStore(folder: dir.appendingPathComponent("\(name)/Roll")), photos: library.door)
    }

    @discardableResult
    private func add(_ app: AppModel, _ base: String, size: Int = 50_000, photo: String? = nil) throws -> RollItem {
        let when = Date(timeIntervalSince1970: Double(base)! / 1000)
        let result = DevelopResult(jpeg: Data(repeating: 1, count: size), negative: Data(repeating: 2, count: size), options: DevelopOptions(date: when), depth: nil)
        let item = try app.roll.add(result, stock: .coast, base: base)
        if let photo { app.roll.setPhotosID(photo, for: item) }
        return item
    }

    private func pack(_ app: AppModel, to name: String = "file.latentroll") async throws -> URL {
        app.backup.pack()
        await app.backup.work?.value
        guard case .ready(let url) = app.backup.stage else { XCTFail(app.backup.message ?? "not packed"); throw CancellationError() }
        let kept = dir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: url, to: kept)
        app.backup.saved()
        return kept
    }

    private func bringIn(_ url: URL, _ app: AppModel) async -> String {
        app.backup.bringIn(url)
        await app.backup.work?.value
        XCTAssertEqual(app.backup.stage, .idle)
        return app.backup.message ?? ""
    }

    private func files(_ app: AppModel) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: app.roll.folderURL.path)) ?? []).sorted() }
    private func link(_ app: AppModel, _ base: String) -> String? { app.roll.item(id: base).flatMap { app.roll.photosID(for: $0) } }
    private func packedFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasSuffix(RollArchive.fileExtension) }
    }

    // MARK: links to Photos

    func testReinstalledAppFindsItsPhotos() async throws {
        phone.photos = ["A": "cloud-a", "B": "cloud-b"]
        let old = openApp("old", phone)
        try add(old, a, photo: "A")
        old.roll.markPhotosStale(try add(old, b, photo: "B"))
        try add(old, c)
        let file = try await pack(old)

        let new = openApp("new", phone)
        let text = await bringIn(file, new)
        XCTAssertEqual(text, "Added 3 photos. Linked to their copies in Photos.")
        XCTAssertEqual([link(new, a), link(new, b), link(new, c)], ["A", "B", nil])
        XCTAssertEqual(new.roll.photosStaleItems().map(\.base), [b], "the one Photos had an older print of")
        XCTAssertEqual(phone.added, 0)
        XCTAssertNil(ImportedPhotos.load(from: dir.appendingPathComponent("new")))
        let again = await bringIn(file, new)
        XCTAssertEqual(again, "Nothing new to add.")
    }

    /// On another iPhone identifiers differ, but iCloud's names don't. A photo that isn't there is never guessed at.
    func testAnotherPhoneMatchesByICloudName() async throws {
        phone.photos = ["A": "cloud-a", "B": "cloud-b"]
        let old = openApp("old", phone)
        try add(old, a, photo: "A"); try add(old, b, photo: "B")
        let file = try await pack(old)
        let other = Library(); other.photos = ["Z": "cloud-a", "Y": "someone else's"]
        let new = openApp("new", other)
        let text = await bringIn(file, new)
        XCTAssertEqual(text, "Added 2 photos. Found 1 of their 2 copies in Photos.")
        XCTAssertEqual([link(new, a), link(new, b)], ["Z", nil])

        other.photos["W"] = "cloud-b"               // iCloud brings it down later
        let later = await new.findImportedPhotos()
        XCTAssertEqual(later, 1)
        XCTAssertEqual(link(new, b), "W")
    }

    func testWaitsForAccessToPhotos() async throws {
        phone.photos = ["A": "cloud-a"]
        let old = openApp("old", phone)
        try add(old, a, photo: "A")
        let file = try await pack(old)
        phone.seesAll = false
        var new = openApp("new", phone)
        let text = await bringIn(file, new)
        XCTAssertTrue(text.contains("Allow Caramel full access"), text)
        XCTAssertNil(link(new, a))

        phone.seesAll = true
        new = openApp("new", phone)                 // closed and opened again
        await new.findImportedPhotos()
        XCTAssertEqual(link(new, a), "A")
    }

    func testTwoFramesNeverShareAPhoto() async throws {
        phone.photos = ["A": "cloud-a"]
        let old = openApp("old", phone)
        try add(old, a, photo: "A")
        let file = try await pack(old)
        let new = openApp("new", phone)
        try add(new, b, photo: "A")
        _ = await bringIn(file, new)
        XCTAssertNil(link(new, a))
        XCTAssertEqual(link(new, b), "A")
    }

    /// An import that finishes while an earlier search is still running keeps its links.
    func testImportDuringASearchKeepsItsLinks() async throws {
        phone.photos = ["B": "cloud-b"]
        let app = openApp("new", phone), documents = dir.appendingPathComponent("new")
        try add(app, a); try add(app, b)
        ImportedPhotos(refs: [a: PhotoRef(id: "gone")]).save(to: documents)
        phone.whileLooking = {
            var all = ImportedPhotos.load(from: documents)!
            all.refs[self.b] = PhotoRef(id: "B")
            all.save(to: documents)
        }
        await app.findImportedPhotos()
        XCTAssertEqual(ImportedPhotos.load(from: documents)?.refs.keys.sorted(), [a, b])
        phone.whileLooking = nil
        await app.findImportedPhotos()
        XCTAssertEqual(link(app, b), "B")
    }

    func testStopsLookingAfterAMonth() async throws {
        let app = openApp("new", phone)
        try add(app, a)
        let documents = dir.appendingPathComponent("new")
        var waiting = ImportedPhotos(refs: [a: PhotoRef(id: "gone")])
        waiting.save(to: documents)
        await app.findImportedPhotos()
        XCTAssertNotNil(ImportedPhotos.load(from: documents))
        waiting.since = Date(timeIntervalSinceNow: -31 * 86_400)
        waiting.save(to: documents)
        await app.findImportedPhotos()
        XCTAssertNil(ImportedPhotos.load(from: documents))
    }

    // MARK: what's in the file

    func testDayNamesComeAlongWithoutReplacingMine() async throws {
        let old = openApp("old", phone)
        try add(old, a)
        old.prefs.dayNames = ["2027-01-15": "Park", "2027-01-16": "Lake"]
        let file = try await pack(old)
        let new = openApp("new", phone)
        new.prefs.dayNames = ["2027-01-15": "Mine"]
        _ = await bringIn(file, new)
        XCTAssertEqual(new.prefs.dayNames, ["2027-01-15": "Mine", "2027-01-16": "Lake"])
    }

    /// A frame re-developed since the file was made keeps its newer print and doesn't appear twice.
    func testNewerPrintIsKept() async throws {
        let old = openApp("old", phone)
        let item = try add(old, a)
        let file = try await pack(old)
        let print = old.roll.folderURL.appendingPathComponent("\(a)_\(FilmStock.honey.id).jpg")
        try FileManager.default.removeItem(at: item.url)
        try Data([9]).write(to: print)
        old.roll.reload()
        let text = await bringIn(file, old)
        XCTAssertEqual(text, "Nothing new to add.")
        XCTAssertEqual(old.roll.items.count, 1)
        XCTAssertEqual(try Data(contentsOf: print), Data([9]))
    }

    /// Re-developing onto another stock renames the print; one renamed while the roll is packed is still in the file.
    func testPrintRenamedWhilePacking() throws {
        let app = openApp("old", phone)
        for x in [a, b, c] { try add(app, x) }
        let item = try XCTUnwrap(app.roll.item(id: c)), name = "\(c)_\(FilmStock.honey.id).jpg"
        var moved = false
        let url = try RollArchive.export(from: app.roll.folderURL) { done, _ in
            guard done > 0, !moved else { return }
            moved = true
            try? FileManager.default.moveItem(at: item.url, to: app.roll.folderURL.appendingPathComponent(name))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(moved)
        let place = dir.appendingPathComponent("in")
        let new = try RollArchive.importArchive(url, into: place)
        XCTAssertNil(new.problem)
        XCTAssertEqual(new.frames, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: place.appendingPathComponent(name).path))
    }

    /// Cut anywhere, the file gives the whole frames it has and says the rest is missing. No half files.
    func testCutShortFileSaysSo() async throws {
        let old = openApp("old", phone)
        for x in [a, b, c] { try add(old, x) }
        let file = try await pack(old), all = try Data(contentsOf: file)
        for (i, length) in [all.count - 1, all.count - 14, all.count - 22 /* right before the end marker */, all.count - 20_000, all.count / 2, all.count / 3, 300].enumerated() {
            let cut = dir.appendingPathComponent("cut\(i)")
            try all.prefix(length).write(to: cut)
            let place = dir.appendingPathComponent("in\(i)")
            let new = try RollArchive.importArchive(cut, into: place)
            XCTAssertEqual(new.problem as? RollArchive.Failure, .truncated, "cut at \(length)")
            for f in try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil) {
                XCTAssertEqual(try Data(contentsOf: f), try Data(contentsOf: old.roll.folderURL.appendingPathComponent(f.lastPathComponent)))
            }
        }
        let text = await bringIn(dir.appendingPathComponent("cut4"), openApp("new", phone))
        XCTAssertTrue(text.hasSuffix("The file is cut short, so the rest is missing."), text)
    }

    // MARK: room and stopping

    func testNoRoomSaysHowMuchAndLeavesNothing() async throws {
        let app = openApp("old", phone)
        try add(app, a)
        let file = try await pack(app), before = packedFiles()
        app.backup.free = { 1_000 }
        app.backup.pack()
        await app.backup.work?.value
        XCTAssertEqual(app.backup.stage, .idle)
        XCTAssertTrue(app.backup.message?.contains("Make room for") ?? false, app.backup.message ?? "nil")
        XCTAssertEqual(packedFiles(), before)

        let new = openApp("new", phone)
        new.backup.free = { 1_000 }
        let text = await bringIn(file, new)
        XCTAssertTrue(text.contains("Make room for"), text)
        XCTAssertEqual(files(new), [])
    }

    func testStoppingLeavesNoHalfFiles() async throws {
        let app = openApp("old", phone)
        for i in 0..<60 { try add(app, String(1_800_000_000_000 + i), size: 400_000) }
        let file = try await pack(app), before = packedFiles()
        app.backup.pack()
        XCTAssertTrue(app.backup.isBusy)
        app.backup.cancel()
        await app.backup.work?.value
        XCTAssertEqual(app.backup.stage, .idle)
        XCTAssertNil(app.backup.message)
        XCTAssertEqual(packedFiles(), before)

        // An import stopped partway keeps what it has, and doing it again brings the rest.
        let place = dir.appendingPathComponent("new/Roll")
        let job = Task.detached { () throws -> RollArchive.Imported in
            try RollArchive.importArchive(file, into: place) { done, all in if done > all / 3 { withUnsafeCurrentTask { $0?.cancel() } } }
        }
        let part = try await job.value
        XCTAssertTrue(part.problem is CancellationError)
        XCTAssertGreaterThan(part.added, 0)
        XCTAssertLessThan(part.frames, 60)
        let new = openApp("new", phone)
        _ = await bringIn(file, new)
        XCTAssertEqual(files(new), files(app))
        XCTAssertEqual(new.roll.items.count, 60)
    }

    func testProgressReachesTheEnd() throws {
        let app = openApp("old", phone)
        for x in [a, b, c] { try add(app, x) }
        var heard: [Int64] = [], total: Int64 = 0
        let url = try RollArchive.export(from: app.roll.folderURL) { heard.append($0); total = $1 }
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(heard, heard.sorted())
        XCTAssertEqual(heard.first, 0)
        XCTAssertEqual(heard.last, total)
        XCTAssertGreaterThan(total, 300_000)
    }

    // MARK: expiry

    func testReadsExpiryFromAProfile() throws {
        let when = Date(timeIntervalSince1970: 1_798_869_470)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Name": "x", "CreationDate": Date(), "ExpirationDate": when], format: .xml, options: 0)
        let signed = Data([0x30, 0x82, 0x00, 0xff]) + plist + Data([0x00, 0xde, 0xad]) + Data("<?xml".utf8)
        XCTAssertEqual(AppExpiry.date(in: signed), when)
        XCTAssertNil(AppExpiry.date(in: Data([1, 2, 3])))
        XCTAssertNil(AppExpiry.date(in: Data("</plist><?xml".utf8)))
    }

    func testWarnsInTheLastTwoDaysOnceADay() {
        let now = Date(), day = 86_400.0
        XCTAssertFalse(AppExpiry.shouldTell(nil, told: nil))
        XCTAssertFalse(AppExpiry.shouldTell(now + 3 * day, told: nil, now: now))
        XCTAssertTrue(AppExpiry.shouldTell(now + 1.9 * day, told: nil, now: now))
        XCTAssertFalse(AppExpiry.shouldTell(now + 1.9 * day, told: now - 3600, now: now))
        XCTAssertTrue(AppExpiry.shouldTell(now + 0.9 * day, told: now - day, now: now))
    }

    func testReminderComesInWakingHours() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2027, month: 1, day: d, hour: h, minute: m))! }
        XCTAssertEqual(AppExpiry.reminderDate(for: at(10, 23, 57), now: at(4, 12), calendar: cal), at(9, 20))
        XCTAssertEqual(AppExpiry.reminderDate(for: at(10, 14, 30), now: at(4, 12), calendar: cal), at(9, 14, 30))
        XCTAssertEqual(AppExpiry.reminderDate(for: at(10, 3), now: at(4, 12), calendar: cal), at(8, 20))
        XCTAssertNil(AppExpiry.reminderDate(for: at(10, 14), now: at(9, 15), calendar: cal))
    }
}

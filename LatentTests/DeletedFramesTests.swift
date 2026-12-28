import XCTest
@testable import Latent

/// Deleting a frame never erases it: it can be put back until the user clears it.
@MainActor
final class DeletedFramesTests: XCTestCase {
    private var dir: URL!
    private var inPhotos: Set<String> = []
    private var saysNo = false
    private let base = "1800000000100"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        inPhotos = []; saysNo = false
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp() -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() },
                              exists: { self.inPhotos.contains($0) }, update: { _ in ([], []) },
                              delete: { ids in
                                  if self.saysNo { throw CancellationError() }
                                  let found = self.inPhotos.intersection(ids)
                                  self.inPhotos.subtract(found)
                                  return found
                              }, cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: door)
    }

    @discardableResult
    private func add(_ app: AppModel, _ base: String, print: UInt8 = 1, photo: String? = nil) throws -> RollItem {
        let when = Date(timeIntervalSince1970: Double(base)! / 1000)
        let result = DevelopResult(jpeg: Data([print]), negative: Data([print, 2]), options: DevelopOptions(date: when), depth: Data([3]))
        let item = try app.roll.add(result, stock: .coast, base: base)
        if let photo { app.roll.setPhotosID(photo, for: item) }
        return item
    }

    /// Every file in a folder and what's in it, leaving out the notes about when things were deleted.
    private func contents(_ folder: String) -> [String: Data] {
        let url = dir.appendingPathComponent(folder)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { !$0.hasSuffix(".trashed") }
        return Dictionary(uniqueKeysWithValues: names.map { ($0, (try? Data(contentsOf: url.appendingPathComponent($0))) ?? Data()) })
    }

    func testEverythingComesBack() throws {
        var app = openApp()
        let item = try add(app, base, photo: "A")
        app.roll.markPhotosStale(item)
        try add(app, "1800000000200", print: 7)
        let before = contents("Roll")
        XCTAssertEqual(before.count, 10)

        app.delete([item])
        XCTAssertEqual(app.roll.items.map(\.base), ["1800000000200"])
        XCTAssertEqual(contents("Roll").count, 4, "the other frame is untouched")
        XCTAssertEqual(contents("RollTrash").count, 6, "print, negative, depth, recipe, link and mark")

        app = openApp()                     // still there after the app is closed
        let waiting = app.roll.trashedFrames()
        XCTAssertEqual(waiting.map(\.item.base), [base])
        XCTAssertEqual(try XCTUnwrap(waiting[0].removed).timeIntervalSinceNow, 0, accuracy: 5)
        XCTAssertEqual(app.roll.usage().deletedCount, 1)
        app.restore([base])
        XCTAssertEqual(app.roll.items.map(\.base), ["1800000000200", base])
        XCTAssertEqual(contents("Roll"), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("RollTrash").path), [])
    }

    /// A frame deleted only from Latent stays deleted, though its photo is still in Photos. One whose photo went too
    /// comes back if the photo does.
    func testOnlyFramesDeletedWithTheirPhotoFollowIt() async throws {
        let app = openApp()
        inPhotos = ["A", "B"]
        let a = try add(app, base, photo: "A"), b = try add(app, "1800000000200", photo: "B")
        let missing = try add(app, "1800000000300", photo: "GONE"), unsaved = try add(app, "1800000000400")
        app.delete([a])
        XCTAssertTrue(app.roll.trashedPhotoLinks().isEmpty)
        let done = await app.deleteEverywhere([b, missing, unsaved])
        XCTAssertTrue(done)
        XCTAssertEqual(inPhotos, ["A"])
        XCTAssertEqual(app.roll.trashedPhotoLinks().map(\.photosID), ["B"], "Photos never said the missing one was deleted")
        XCTAssertEqual(app.roll.trashedFrames().count, 4)
        XCTAssertEqual(app.justDeleted?.bases.count, 3); XCTAssertEqual(app.justDeleted?.photosToo, 1)
        app.restore([base])
        XCTAssertEqual(app.roll.items.first.flatMap { app.roll.photosID(for: $0) }, "A", "still linked to its photo")
    }

    /// Frames trashed by the version before this one say only when: they follow their photo, as they did.
    func testOlderTrashStillFollowsItsPhoto() throws {
        let app = openApp()
        app.roll.trash([try add(app, base, photo: "A")], photoToo: true)
        try ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_796_000_000))
            .write(to: dir.appendingPathComponent("RollTrash/\(base).trashed"), atomically: true, encoding: .utf8)
        XCTAssertEqual(app.roll.trashedPhotoLinks().map(\.base), [base])
        XCTAssertEqual(app.roll.trashedFrames().first?.removed, Date(timeIntervalSince1970: 1_796_000_000))
    }

    func testSayingNoToPhotosDeletesNothing() async throws {
        let app = openApp()
        inPhotos = ["A"]; saysNo = true
        let item = try add(app, base, photo: "A"), before = contents("Roll")
        let done = await app.deleteEverywhere([item])
        XCTAssertFalse(done)
        XCTAssertEqual(contents("Roll"), before); XCTAssertEqual(app.roll.items.count, 1)
        XCTAssertTrue(app.roll.trashedFrames().isEmpty); XCTAssertNil(app.justDeleted)
    }

    func testUndo() async throws {
        let app = openApp()
        inPhotos = ["A"]
        let items = [try add(app, base), try add(app, "1800000000200"), try add(app, "1800000000300", photo: "A")]
        let before = contents("Roll")
        app.delete([items[0]])
        app.delete([items[1]])
        app.undoDelete()
        XCTAssertEqual(app.roll.items.map(\.base), ["1800000000300", "1800000000200"], "only the last delete")
        XCTAssertNil(app.justDeleted)
        app.undoDelete()
        XCTAssertEqual(app.roll.items.count, 2)
        app.restore([base])
        let done = await app.deleteEverywhere(items)
        XCTAssertTrue(done)
        app.undoDelete()
        XCTAssertEqual(contents("Roll"), before)
        XCTAssertEqual(app.notice, "Back on the roll. In Photos, it's in Recently Deleted.")
    }

    /// The same photo imported again after a delete, or a roll file brought in: neither frame replaces the other.
    func testTwoFramesOfTheSameMoment() throws {
        let app = openApp()
        app.delete([try add(app, base, print: 1)])
        XCTAssertNotEqual(app.roll.newBase(for: Date(timeIntervalSince1970: Double(base)! / 1000)), base)
        let second = try add(app, base, print: 9)       // as an imported roll file does it
        app.restore([base])
        XCTAssertEqual(app.roll.items.count, 2)
        XCTAssertEqual(contents("Roll").count, 8)
        XCTAssertEqual(try Data(contentsOf: second.url), Data([9]))
        XCTAssertEqual(try Data(contentsOf: second.negativeURL), Data([9, 2]))

        app.delete([second])
        app.delete([try add(app, base, print: 5)])
        XCTAssertEqual(app.roll.trashedFrames().count, 2)
        XCTAssertEqual(Set(contents("RollTrash").filter { $0.key.hasSuffix(".jpg") }.values), [Data([9]), Data([5])])
    }

    func testClearingErasesOnlyThatFrame() throws {
        let app = openApp()
        app.delete([try add(app, base), try add(app, "1800000000200")])
        let kept = try add(app, "1800000000300"), before = contents("Roll")
        app.roll.erase([base])
        XCTAssertEqual(app.roll.trashedFrames().map(\.item.base), ["1800000000200"])
        XCTAssertEqual(contents("RollTrash").count, 4)
        XCTAssertEqual(contents("Roll"), before); XCTAssertEqual(app.roll.items, [kept])
    }

    /// Hundreds at once: no freeze.
    func testDeletingAndRestoringHundredsIsQuick() throws {
        let app = openApp()
        for i in 0..<700 { try add(app, String(1_800_000_000_000 + i * 1000)) }
        let start = Date()
        app.delete(app.roll.items)
        let deleted = Date()
        XCTAssertTrue(app.roll.items.isEmpty)
        app.restore(try XCTUnwrap(app.justDeleted).bases)
        XCTAssertEqual(app.roll.items.count, 700)
        print("700 frames: deleted in \(deleted.timeIntervalSince(start)) s, back in \(Date().timeIntervalSince(deleted)) s")
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}

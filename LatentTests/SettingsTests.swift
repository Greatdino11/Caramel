import XCTest
@testable import Latent

/// What Settings says and measures, and putting deleted photos back.
@MainActor
final class SettingsTests: XCTestCase {
    private var dir: URL!
    private let base = "1800000000100"

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp() -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() }, exists: { _ in true },
                              update: { _ in ([], []) }, delete: { Set($0) }, cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: door)
    }

    @discardableResult
    private func add(_ app: AppModel, _ base: String, print: Int = 10, negative: Int = 20, photo: String? = nil) throws -> RollItem {
        let when = Date(timeIntervalSince1970: Double(base)! / 1000)
        let item = try app.roll.add(DevelopResult(jpeg: Data(count: print), negative: Data(count: negative), options: DevelopOptions(date: when)), stock: .coast, base: base)
        if let photo { app.roll.setPhotosID(photo, for: item) }
        return item
    }

    // MARK: what needs the user

    func testNothingToSayWhenAllIsWell() {
        XCTAssertEqual(Attention.needed(.init()), [])
        XCTAssertEqual(Attention.needed(.init(behind: 40)), [], "Photos is being brought up to date by itself")
        XCTAssertEqual(Attention.needed(.init(expiry: Date() + 3 * 86_400)), [])
        XCTAssertEqual(Attention.needed(.init(photosOff: true, savesToPhotos: false)), [], "it isn't wanted there")
    }

    func testSaysWhatNeedsTheUser() {
        func kinds(_ s: Attention.State) -> [Attention.Kind] { Attention.needed(s).map(\.kind) }
        XCTAssertEqual(kinds(.init(photosOff: true)), [.photosOff])
        XCTAssertEqual(kinds(.init(photosOff: true, savesToPhotos: false, owed: 2)), [.photosOff], "saving was turned off after they were taken")
        XCTAssertEqual(kinds(.init(owed: 1, undeveloped: 2, expiry: Date() + 86_400)), [.owed, .undeveloped, .expiring])
        XCTAssertEqual(kinds(.init(photosOff: true, owed: 1)), [.photosOff], "one card, not two, about the same photos")
        XCTAssertTrue(Attention.needed(.init(photosOff: true, owed: 3))[0].text.hasPrefix("3 photos are waiting"))
        XCTAssertEqual(Attention.needed(.init(owed: 1)).first?.title, "1 photo not in Photos yet")
        XCTAssertFalse(Attention.needed(.init(owed: 1, owedBytes: 400)).first?.text.contains("take") ?? true)
        XCTAssertTrue(Attention.needed(.init(owed: 1, owedBytes: 40_000_000)).first?.text.contains("40 MB") ?? false)
    }

    // MARK: room

    /// What "Frees …" promises is what clearing old negatives does.
    func testMeasuresWhatClearingFrees() async throws {
        let app = openApp(), now = Date().timeIntervalSince1970
        let old = String(Int64((now - 31 * 86_400) * 1000)), new = String(Int64((now - 29 * 86_400) * 1000))
        try add(app, old, negative: 700); try add(app, new, negative: 50)
        app.delete([try add(app, base, print: 3, negative: 4)])
        let before = await app.roll.measured()
        XCTAssertEqual(before, app.roll.usage())
        XCTAssertEqual([before.oldNegatives, before.negatives, before.prints], [700, 750, 20])
        XCTAssertEqual([before.oldNegativeCount, before.negativeCount, before.deletedCount], [1, 2, 1])
        XCTAssertEqual(before.total, before.prints + before.negatives + before.rest + before.deleted)
        app.roll.discardNegatives(olderThan: 30)
        let after = await app.roll.measured()
        XCTAssertEqual(before.total - after.total, 700)
        XCTAssertEqual(after.oldNegativeCount, 0)
    }

    func testTheStripFillsItsRoomAndShowsTheSmallest() {
        let w = StorageStrip.widths([1_000_000, 1, 0, 3_000_000], in: 306, gap: 2)
        XCTAssertEqual(w.reduce(0, +), 300, accuracy: 0.001)
        XCTAssertEqual(w[1], 5); XCTAssertEqual(w[2], 0)
        XCTAssertEqual(w[3] / w[0], 3, accuracy: 0.001)
        XCTAssertEqual(StorageStrip.widths([0, 0], in: 300, gap: 2), [0, 0])
    }

    func testLastBackup() {
        XCTAssertEqual(LastBackup.text(0), "Not backed up yet")
        XCTAssertEqual(LastBackup.text(Date().timeIntervalSince1970), "Backed up just now")
        XCTAssertNotEqual(LastBackup.text(Date().timeIntervalSince1970 - 3 * 86_400), "Backed up just now")
    }

    // MARK: deleted photos

    func testUndoingAPutBackLeavesThemAsTheyWere() async throws {
        let app = openApp()
        let both = try add(app, base, photo: "A"), latentOnly = try add(app, "1800000000200", photo: "B"), kept = try add(app, "1800000000300")
        _ = await app.deleteEverywhere([both])
        app.delete([latentOnly])
        let links = app.roll.trashedPhotoLinks().map(\.photosID)
        XCTAssertEqual(links, ["A"])

        let back = app.putBack([base, "1800000000200"])
        XCTAssertEqual(back.names, [base, "1800000000200"])
        XCTAssertEqual(back.goneFromPhotos, [base], "only this one's photo has to be recovered in Photos")
        XCTAssertEqual(app.roll.items.count, 3)
        app.undo(back)
        XCTAssertEqual(app.roll.items, [kept])
        XCTAssertEqual(Set(app.roll.trashedFrames().map(\.item.base)), [base, "1800000000200"])
        XCTAssertEqual(app.roll.trashedPhotoLinks().map(\.photosID), links, "the other still doesn't come back by itself")
    }

    func testDeletedPhotosByDay() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 1)))
        func frame(_ hoursAgo: Double?) -> DeletedDay.Frame { (RollItem(base: "\(hoursAgo ?? 0)", stockID: "coast", date: now, folder: dir), hoursAgo.map { now - $0 * 3600 }) }
        let days = DeletedDay.group([frame(0.5), frame(2), frame(24), frame(26), frame(nil), frame(nil)], now: now, calendar: cal)
        XCTAssertEqual(days.map(\.frames.count), [1, 2, 1, 2])
        XCTAssertEqual(days.first?.title, "Today"); XCTAssertEqual(days[1].title, "Yesterday"); XCTAssertEqual(days.last?.title, "Earlier")
    }
}

import XCTest
@testable import Latent

/// Trying films on a photo that's being looked at: what it's left on is kept, and a film it had before gives the very same print back.
@MainActor
final class PhotoFilmsTests: XCTestCase {
    private var dir: URL!
    private var sent: [String] = []
    private let a = "1800000000100"

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); sent = [] }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp() -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() }, exists: { _ in true },
                              update: { edits in
                                  self.sent += edits.map { $0.print.deletingPathExtension().lastPathComponent.components(separatedBy: "_").last! }
                                  return (edits.map(\.assetID), [])
                              }, delete: { _ in [] }, cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: door)
    }
    private func shoot(_ app: AppModel, strength: Double? = nil) async throws -> RollItem {
        var o = DevelopOptions(); o.grainAmount = 0; o.strength = strength; o.date = Date(timeIntervalSince1970: Double(a)! / 1000)
        let scene = SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.12, y: 0.12))
        let made = try await Darkroom.shared.develop(CapturedFrame(source: .image(scene, sceneReferred: false), metadata: [:]), stock: .honey, options: o)
        return try app.roll.add(made, stock: .honey, base: a)
    }
    /// What the photo's settings become when a film's name is tapped.
    private func tap(_ film: String, _ app: AppModel, from first: FrameEdit) throws -> FrameEdit {
        let now = app.latestEdit(for: try XCTUnwrap(app.roll.item(id: a)))
        return PhotoPager.tried(film, on: now, before: [now, first])
    }

    func testGoingBackGivesTheVerySamePrint() async throws {
        let app = openApp(), item = try await shoot(app), first = app.latestEdit(for: item), print = try Data(contentsOf: item.url)
        app.roll.setPhotosID("A", for: item)
        let went = await app.keepFilm(try tap("clear", app, from: first), on: a).value
        XCTAssertNil(went)
        let changed = try XCTUnwrap(app.roll.item(id: a))
        XCTAssertEqual(changed.stockID, "clear"); XCTAssertTrue(app.roll.hasOriginal(changed)); XCTAssertTrue(app.canUndo(a))
        XCTAssertNotEqual(try Data(contentsOf: changed.url), print)
        let back = await app.keepFilm(try tap("honey", app, from: first), on: a).value
        XCTAssertNil(back)
        let now = try XCTUnwrap(app.roll.item(id: a))
        XCTAssertEqual(now.stockID, "honey")
        XCTAssertEqual(try Data(contentsOf: now.url), print, "the print itself, not another like it")
        XCTAssertFalse(app.roll.hasOriginal(now), "it counts as unchanged again")
        for _ in 0..<300 where !app.roll.photosStaleItems().isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(sent.last, "honey", "and Photos has it too")
    }

    func testChangingYourMindWhileItDevelops() async throws {
        for wait in [false, true] {
            let app = openApp(), item = try await shoot(app), first = app.latestEdit(for: item), print = try Data(contentsOf: item.url)
            let one = app.keepFilm(try tap("clear", app, from: first), on: a)
            if wait { for _ in 0..<100_000 where app.pendingEdits[a]?.first?.started != true { await Task.yield() } }
            XCTAssertTrue(app.isDeveloping(a))
            let back = await app.keepFilm(try tap("honey", app, from: first), on: a).value
            _ = await one.value
            XCTAssertNil(back); XCTAssertFalse(app.isDeveloping(a))
            let now = try XCTUnwrap(app.roll.item(id: a))
            XCTAssertEqual(now.stockID, "honey", "started: \(wait)")
            XCTAssertEqual(try Data(contentsOf: now.url), print)
            XCTAssertFalse(app.roll.hasOriginal(now))
            try? FileManager.default.removeItem(at: dir)
        }
    }

    func testOnlyTheFilmChanges() async throws {
        let app = openApp(), item = try await shoot(app, strength: 0.6), first = app.latestEdit(for: item), print = try Data(contentsOf: item.url)
        var lighter = first; lighter.push = 1
        _ = await app.edit(a, to: lighter).task.value
        _ = await app.keepFilm(try tap("press", app, from: first), on: a).value
        var now = app.latestEdit(for: try XCTUnwrap(app.roll.item(id: a)))
        XCTAssertEqual(now.stockID, "press"); XCTAssertEqual(now.push, 1); XCTAssertEqual(now.strength, 1, "a new film is put on whole")
        _ = await app.keepFilm(try tap("honey", app, from: first), on: a).value
        let item2 = try XCTUnwrap(app.roll.item(id: a))
        now = app.latestEdit(for: item2)
        XCTAssertEqual(now.stockID, "honey"); XCTAssertEqual(now.push, 1, "the light stays as it was made"); XCTAssertEqual(now.strength, 0.6, accuracy: 0.001)
        XCTAssertNotEqual(try Data(contentsOf: item2.url), print)
        XCTAssertTrue(app.roll.hasOriginal(item2), "the first print is still there to go back to")
    }

    func testNothingHappensWithoutAReason() async throws {
        let app = openApp(), item = try await shoot(app), first = app.latestEdit(for: item)
        let same = await app.keepFilm(first, on: a).value
        XCTAssertNil(same); XCTAssertFalse(app.canUndo(a)); XCTAssertFalse(app.roll.hasOriginal(item)); XCTAssertFalse(app.isDeveloping(a))
        app.delete([item])
        var e = first; e.stockID = "clear"
        _ = await app.keepFilm(e, on: a).value
        XCTAssertNil(app.roll.item(id: a)); XCTAssertTrue(app.pendingEdits.isEmpty, "a photo that's gone isn't developed")
    }

    /// The roll offers to take back a film that was kept as its photo was closed. Once the photo is opened again, that's its own Undo's work.
    func testTheRollOffersToTakeBackAKeptFilm() async throws {
        let app = openApp(), item = try await shoot(app), first = app.latestEdit(for: item), print = try Data(contentsOf: item.url)
        app.offerUndo(a, what: "Nothing was changed")
        XCTAssertNil(app.justChanged)
        _ = await app.keepFilm(try tap("clear", app, from: first), on: a).value
        app.offerUndo(a, what: "Photo kept on Clear")
        XCTAssertEqual(app.justChanged?.what, "Photo kept on Clear")
        app.withdrawOffer("another"); XCTAssertNotNil(app.justChanged)
        await app.undoChanged()
        XCTAssertNil(app.justChanged)
        let now = try XCTUnwrap(app.roll.item(id: a))
        XCTAssertEqual(now.stockID, "honey"); XCTAssertEqual(try Data(contentsOf: now.url), print)
        _ = await app.keepFilm(try tap("press", app, from: first), on: a).value
        app.offerUndo(a, what: "Photo kept on Press"); app.withdrawOffer(a)
        XCTAssertNil(app.justChanged)
    }

    /// The camera's five are all in sight on the narrowest iPhone, beside the button for the details.
    func testTheFilmsFitUnderThePhoto() {
        let base = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let font = UIFont(descriptor: base.fontDescriptor.withDesign(.rounded)!.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]]), size: base.pointSize)
        let row = FilmStock.camera.reduce(0) { $0 + max(44, ($1.name as NSString).size(withAttributes: [.font: font]).width + 2 * Space.s) }
        XCTAssertLessThanOrEqual(row, 375 - 2 * Space.edge - 44 + Space.s - Space.m)
    }
}

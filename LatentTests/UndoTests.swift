import XCTest
@testable import Latent

/// Changing a frame can be taken back, step by step or all the way to its first print, and gives exactly the print it had.
@MainActor
final class UndoTests: XCTestCase {
    private var dir: URL!
    private let base = "1800000000100"

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp(_ name: String = "phone") -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() },
                              exists: { _ in true }, update: { _ in ([], []) }, delete: { _ in [] },
                              cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("\(name)/Roll")), photos: door)
    }

    /// A small real frame, so that it can be developed again.
    private func shoot(_ app: AppModel, _ base: String? = nil) async throws -> RollItem {
        let base = base ?? self.base
        var o = DevelopOptions(); o.aspect = .r3x2; o.grainAmount = 0; o.date = Date(timeIntervalSince1970: Double(base)! / 1000)
        let scene = SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.12, y: 0.12))
        let made = try await Darkroom.shared.develop(CapturedFrame(source: .image(scene, sceneReferred: false), metadata: [:]), stock: .honey, options: o)
        return try app.roll.add(made, stock: .honey, base: base)
    }

    /// A frame that only has to be moved about.
    private func fake(_ app: AppModel, _ base: String? = nil, stock: FilmStock = .honey) throws -> RollItem {
        let base = base ?? self.base
        let made = DevelopResult(jpeg: Data([1]), negative: Data([2]), options: DevelopOptions(date: Date(timeIntervalSince1970: Double(base)! / 1000)), depth: nil)
        return try app.roll.add(made, stock: stock, base: base)
    }

    private struct Look: Equatable { let stock: String; let print: Data; let recipe: Data? }
    private func look(_ app: AppModel, _ base: String? = nil) throws -> Look {
        let item = try XCTUnwrap(app.roll.item(id: base ?? self.base))
        return Look(stock: item.stockID, print: try Data(contentsOf: item.url), recipe: try? Data(contentsOf: item.recipeURL))
    }
    private func names(_ app: AppModel) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: app.roll.folderURL.path)) ?? []).sorted() }
    private func undoFiles() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("Latent undo") })
    }

    func testUndoStepsBackThroughTheExactPrints() async throws {
        let app = openApp()
        let item = try await shoot(app)
        app.roll.setPhotosID("A", for: item)
        let first = try look(app), files = names(app), leftovers = undoFiles()
        XCTAssertFalse(app.canUndo(base)); XCTAssertFalse(app.roll.hasOriginal(item))

        try await app.reprint(item, stock: .coast, syncPhotos: false)
        let second = try look(app)
        try await app.reprint(item, syncPhotos: false) { $0.pushPull = 1 }
        let third = try look(app)
        XCTAssertEqual(second.stock, "coast"); XCTAssertNotEqual(second.print, third.print)
        XCTAssertEqual(app.originalFilm(of: try XCTUnwrap(app.roll.item(id: base))), FilmStock.honey.displayName)

        app.roll.clearPhotosStale(item)
        try await app.undoEdit(base)
        XCTAssertEqual(try look(app), second)
        XCTAssertEqual(app.roll.photosStaleItems().map(\.id), [base], "Photos gets the print that was put back")
        XCTAssertTrue(app.canUndo(base))
        try await app.undoEdit(base)
        XCTAssertEqual(try look(app), first)
        XCTAssertFalse(app.canUndo(base))
        XCTAssertFalse(app.roll.hasOriginal(item), "back where it started: nothing more is kept")
        XCTAssertEqual(names(app).filter { !$0.hasSuffix(".photos-stale") }, files)
        XCTAssertEqual(undoFiles(), leftovers, "no copies left behind")
    }

    func testBackToOriginalAndBackAgain() async throws {
        let app = openApp()
        let item = try await shoot(app)
        let first = try look(app)
        for stock in [FilmStock.coast, .pine] { try await app.reprint(item, stock: stock, syncPhotos: false) { $0.dateStamp = true } }
        let changed = try look(app)

        try await app.backToOriginal(base)
        XCTAssertEqual(try look(app), first)
        XCTAssertFalse(app.roll.hasOriginal(item))
        try await app.undoEdit(base)
        XCTAssertEqual(try look(app), changed)
        XCTAssertTrue(app.roll.hasOriginal(item), "changed again, so the original is kept again")
        try await app.backToOriginal(base)
        XCTAssertEqual(try look(app), first)
        XCTAssertEqual(names(app).filter { $0.hasSuffix(".jpg") }.count, 1)
    }

    /// The original outlives closing the app, and deleting the frame and putting it back.
    func testOriginalStaysWithTheFrame() async throws {
        var app = openApp()
        let item = try await shoot(app)
        let first = try look(app)
        try await app.reprint(item, stock: .coast, syncPhotos: false)

        app = openApp()
        XCTAssertEqual(app.roll.items.count, 1, "the original print isn't a frame of its own")
        XCTAssertFalse(app.canUndo(base))
        app.delete([try XCTUnwrap(app.roll.item(id: base))])
        XCTAssertTrue(names(app).isEmpty)
        XCTAssertEqual(app.roll.trashedFrames().count, 1)
        app = openApp()
        app.restore([base])
        try await app.backToOriginal(base)
        XCTAssertEqual(try look(app), first)
    }

    /// Undo pressed while the change is still developing: that change is the one taken back.
    func testUndoDuringADevelopTakesItBack() async throws {
        let app = openApp()
        let item = try await shoot(app)
        let first = try look(app)
        let work = Task { try await app.reprint(item, stock: .coast, syncPhotos: false) }
        await Task.yield()
        try await app.undoEdit(base)
        _ = try await work.value
        XCTAssertEqual(try look(app), first)
        XCTAssertFalse(app.canUndo(base))
    }

    /// A develop that's dropped changes nothing, and the next change goes ahead as usual.
    func testDroppedDevelopLeavesTheFrameAlone() async throws {
        let app = openApp()
        let item = try await shoot(app)
        app.roll.setPhotosID("A", for: item)
        let first = try look(app), files = names(app)
        for wait in [0, 5] {                            // before it starts, and while it's being developed
            let work = Task { try await app.reprint(item, stock: .coast, syncPhotos: false) }
            try await Task.sleep(for: .milliseconds(wait))
            work.cancel()
            do { _ = try await work.value; XCTFail("went ahead") } catch {}
            XCTAssertEqual(try look(app), first)
            XCTAssertEqual(names(app), files)
            XCTAssertFalse(app.canUndo(base))
        }
        try await app.reprint(item, stock: .pine, syncPhotos: false)
        XCTAssertEqual(try look(app).stock, "pine")
    }

    /// Hundreds of frames re-developed from the Mac keep their originals, but no undo steps.
    func testLongRunsKeepOnlyTheOriginal() async throws {
        let app = openApp()
        let item = try await shoot(app)
        let first = try look(app)
        try await app.reprint(item, stock: .coast, syncPhotos: false, undoable: false)
        XCTAssertFalse(app.canUndo(base))
        try await app.backToOriginal(base)
        XCTAssertEqual(try look(app), first)
    }

    func testUndoForSeveralFramesAtOnce() async throws {
        let app = openApp()
        let other = "1800000000200"
        for b in [base, other] { _ = try await shoot(app, b) }
        let before = try [look(app), look(app, other)]
        func changeBoth() async throws {
            for item in app.roll.items { try await app.reprint(item, stock: .coast, syncPhotos: false) }
            app.offerUndo(AppModel.Changed(steps: [base: try XCTUnwrap(app.lastStep(base)), other: try XCTUnwrap(app.lastStep(other))], what: "Changed 2 frames"))
        }
        try await changeBoth()
        await app.undoChanged()
        XCTAssertNil(app.justChanged)
        XCTAssertEqual(try [look(app), look(app, other)], before)

        // One of them changed again before Undo is pressed: that one is left alone.
        try await changeBoth()
        try await app.reprint(try XCTUnwrap(app.roll.item(id: other)), stock: .pine, syncPhotos: false)
        await app.undoChanged()
        XCTAssertEqual(try look(app), before[0])
        XCTAssertEqual(try look(app, other).stock, "pine")
    }

    func testOldStepsAreLetGo() async throws {
        let app = openApp()
        let item = try await shoot(app)
        let first = try look(app), leftovers = undoFiles().count
        for i in 1...(AppModel.undoSteps + 2) { try await app.reprint(item, syncPhotos: false) { $0.pushPull = Double(i) / 20 } }
        XCTAssertEqual(app.edits[base]?.count, AppModel.undoSteps)
        XCTAssertEqual(undoFiles().count, leftovers + AppModel.undoSteps)
        while app.canUndo(base) { try await app.undoEdit(base) }
        XCTAssertNotEqual(try look(app), first)
        XCTAssertTrue(app.roll.hasOriginal(item), "two steps short of the original, which is still there")
        try await app.backToOriginal(base)
        XCTAssertEqual(try look(app), first)
    }

    // MARK: the files

    /// A develop that gives the same print isn't a change.
    func testSamePrintKeepsNothing() throws {
        let app = openApp()
        let item = try fake(app)
        let same = try app.roll.replace(item, stock: .honey, jpeg: Data([1]), options: DevelopOptions())
        XCTAssertFalse(app.roll.hasOriginal(same))
        let changed = try app.roll.replace(same, stock: .coast, jpeg: Data([9]), options: DevelopOptions())
        XCTAssertTrue(app.roll.hasOriginal(changed))
        _ = try app.roll.replace(changed, stock: .pine, jpeg: Data([8]), options: DevelopOptions())
        XCTAssertEqual(try Data(contentsOf: item.firstPrintURL), Data([1]), "the first print, not the one before")
    }

    /// If the step's file is gone (the system cleared it), the frame stays as it is.
    func testMissingStepChangesNothing() async throws {
        let app = openApp()
        let item = try fake(app)
        let version = try app.roll.version(of: item)
        let now = try app.roll.replace(item, stock: .coast, jpeg: Data([9]), options: DevelopOptions())
        let before = try look(app), files = names(app)
        app.roll.forget(version)
        XCTAssertThrowsError(try app.roll.goBack(now, to: version))
        XCTAssertEqual(try look(app), before); XCTAssertEqual(names(app), files)
        XCTAssertEqual(app.roll.item(id: base)?.stockID, "coast")
    }

    func testDiscardingOriginals() async throws {
        let app = openApp()
        let item = try await shoot(app)
        try await app.reprint(item, stock: .coast, syncPhotos: false)
        let now = try look(app)
        XCTAssertEqual(app.roll.usage().originalCount, 1); XCTAssertGreaterThan(app.roll.usage().originals, 1000)
        app.discardOriginals()
        XCTAssertEqual(app.roll.usage().originalCount, 0)
        XCTAssertFalse(app.canUndo(base))
        XCTAssertEqual(try look(app), now)
        do { try await app.backToOriginal(base); XCTFail("went back to nothing") } catch {}
        XCTAssertEqual(try look(app), now)
    }

    /// A backup holds the originals; one brought into a roll with its own print of the frame doesn't mix them.
    func testBackupCarriesTheOriginal() async throws {
        let app = openApp()
        let item = try fake(app)
        let first = try look(app)
        _ = try app.roll.replace(item, stock: .coast, jpeg: Data([9]), options: DevelopOptions())
        let file = try RollArchive.export(from: app.roll.folderURL)
        defer { try? FileManager.default.removeItem(at: file) }

        let new = openApp("new")
        _ = try RollArchive.importArchive(file, into: new.roll.folderURL)
        new.roll.reload()
        XCTAssertEqual(try look(new), try look(app))
        try await new.backToOriginal(base)
        XCTAssertEqual(try look(new), first)

        _ = try RollArchive.importArchive(file, into: new.roll.folderURL)
        new.roll.reload()
        XCTAssertFalse(new.roll.hasOriginal(try XCTUnwrap(new.roll.item(id: base))), "this frame hasn't been changed here")
    }
}

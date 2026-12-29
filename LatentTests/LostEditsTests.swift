import XCTest
@testable import Latent

/// A change made to a photo reaches that photo, whatever is on screen by the time it's developed.
@MainActor
final class LostEditsTests: XCTestCase {
    private var dir: URL!
    private var sent: [String: [String]] = [:]          // per Photos copy, the film of each print Photos was given
    private let a = "1800000000100", b = "1800000000200"

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); sent = [:] }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp() -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() },
                              exists: { _ in true },
                              update: { edits in
                                  for e in edits { self.sent[e.assetID, default: []].append(e.print.deletingPathExtension().lastPathComponent.components(separatedBy: "_").last!) }
                                  return (edits.map(\.assetID), [])
                              }, delete: { _ in [] }, cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: door)
    }
    private var kept: URL { dir.appendingPathComponent("Edits.json") }

    /// A small real frame, so that it can be developed again.
    private func shoot(_ app: AppModel, _ base: String) async throws -> RollItem {
        var o = DevelopOptions(); o.grainAmount = 0; o.date = Date(timeIntervalSince1970: Double(base)! / 1000)
        let scene = SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.12, y: 0.12))
        let made = try await Darkroom.shared.develop(CapturedFrame(source: .image(scene, sceneReferred: false), metadata: [:]), stock: .honey, options: o)
        return try app.roll.add(made, stock: .honey, base: base)
    }
    private func now(_ app: AppModel, _ base: String) throws -> FrameEdit {
        let item = try XCTUnwrap(app.roll.item(id: base))
        return FrameEdit(stockID: item.stockID, recipe: app.roll.recipe(for: item), blur: 0.6)
    }
    private func settle(_ app: AppModel) async {
        for _ in 0..<20 { if let change = app.pendingEdits.values.first?.last { _ = await change.task.value } }
        XCTAssertTrue(app.pendingEdits.isEmpty)
        for _ in 0..<200 where !app.roll.photosStaleItems().isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func started(_ app: AppModel) async {
        for _ in 0..<100_000 where app.pendingEdits[a]?.first?.started != true { await Task.yield() }
        XCTAssertEqual(app.pendingEdits[a]?.first?.started, true)
    }
    private func with(_ e: FrameEdit, _ change: (inout FrameEdit) -> Void) -> FrameEdit { var e = e; change(&e); return e }

    // MARK: swiping on

    func testChangesReachTheirPhotosAfterSwipingOn() async throws {
        let app = openApp(), one = try await shoot(app, a), two = try await shoot(app, b)
        app.roll.setPhotosID("A", for: one); app.roll.setPhotosID("B", for: two)
        app.frameOpen = a
        app.edit(a, to: with(app.latestEdit(for: one)) { $0.stockID = "coast" })
        XCTAssertTrue(app.isDeveloping(a)); XCTAssertFalse(app.isDeveloping(b), "only the photo it's for shows as developing")
        // Another change while that one develops, built on what the tools show …
        app.edit(a, to: with(app.latestEdit(for: one)) { $0.push = 1; $0.dust = true })
        XCTAssertEqual(app.latestEdit(for: one).stockID, "coast"); XCTAssertEqual(app.latestEdit(for: one).push, 1)
        // … then on to the next photo, before either is done, and a change there too.
        app.frameOpen = b
        app.edit(b, to: with(app.latestEdit(for: two)) { $0.stockID = "night" })
        await settle(app)
        let first = try now(app, a), second = try now(app, b)
        XCTAssertEqual(first.stockID, "coast"); XCTAssertEqual(first.push, 1); XCTAssertTrue(first.dust)
        XCTAssertEqual(second.stockID, "night"); XCTAssertEqual(second.push, 0)
        XCTAssertEqual(sent["A"], ["coast"], "left behind: Photos gets the finished print, once")
        XCTAssertNil(sent["B"], "still open: Photos waits until it's left")
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "nothing left to do")
    }

    func testOnlyTheNewestWaitingChangeIsDeveloped() async throws {
        let app = openApp(), item = try await shoot(app, a)
        let start = app.latestEdit(for: item)
        for film in ["coast", "night", "press", "mint"] {
            app.edit(a, to: with(start) { $0.stockID = film })
            await Task.yield()
        }
        XCTAssertLessThanOrEqual(app.pendingEdits[a]?.count ?? 0, 2)
        await settle(app)
        XCTAssertEqual(try now(app, a).stockID, "mint")
        XCTAssertLessThanOrEqual(app.edits[a]?.count ?? 0, 2, "the films tapped past weren't printed")
    }

    /// Back on the film it had, asked for while the first change was still developing.
    func testChangingBackWhileItDevelops() async throws {
        let app = openApp(), item = try await shoot(app, a), start = app.latestEdit(for: item)
        app.edit(a, to: with(start) { $0.stockID = "coast" })
        await started(app)
        app.edit(a, to: start)
        await settle(app)
        XCTAssertEqual(try now(app, a), with(start) { _ in })
    }

    func testAChangeFromTheGridComesAfterTheOnesInLine() async throws {
        let app = openApp(), item = try await shoot(app, a)
        app.edit(a, to: with(app.latestEdit(for: item)) { $0.stockID = "coast" })
        await started(app)
        app.edit(a, to: with(app.latestEdit(for: item)) { $0.push = 1 })
        try await app.reprint(item, stock: .noir, syncPhotos: false)          // Develop as, on the selected frames
        await settle(app)
        XCTAssertEqual(try now(app, a).stockID, "noir")
        XCTAssertEqual(try now(app, a).push, 1)
    }

    // MARK: undo

    func testUndoTakesBackWhatIsInLine() async throws {
        let app = openApp(), item = try await shoot(app, a), start = app.latestEdit(for: item)
        let coast = with(start) { $0.stockID = "coast" }, pushed = with(coast) { $0.push = 1 }
        app.edit(a, to: coast)
        await started(app)
        app.edit(a, to: pushed)
        // the waiting one: gone at once, the one developing goes on
        let first = app.takeBack(a)
        XCTAssertEqual(app.latestEdit(for: item), coast)
        _ = try await first.value
        await settle(app)
        XCTAssertEqual(try now(app, a).stockID, "coast"); XCTAssertEqual(try now(app, a).push, 0)
        // one that's developing
        app.edit(a, to: pushed)
        await started(app)
        let second = app.takeBack(a)
        XCTAssertFalse(app.isDeveloping(a))
        _ = try await second.value
        XCTAssertEqual(try now(app, a).stockID, "coast"); XCTAssertEqual(try now(app, a).push, 0)
        // one that's done
        _ = try await app.takeBack(a).value
        XCTAssertEqual(try now(app, a).stockID, "honey")
        XCTAssertFalse(app.canUndo(a))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    // MARK: the app closes

    func testAChangeTheAppWasClosedOnIsMadeNextTime() async throws {
        let app = openApp(), item = try await shoot(app, a)
        app.edit(a, to: with(app.latestEdit(for: item)) { $0.stockID = "coast" })
        app.edit(a, to: with(app.latestEdit(for: item)) { $0.push = -1 })
        let onDisk = try Data(contentsOf: kept)
        for _ in 0..<3 where app.isDeveloping(a) { _ = app.takeBack(a) }                     // this app is gone before it got to them
        for _ in 0..<50 { await Task.yield() }
        while app.canUndo(a) { try await app.undoEdit(a) }
        XCTAssertEqual(try now(app, a).stockID, "honey")
        try onDisk.write(to: kept)

        let next = openApp()
        next.resumeEdits()
        XCTAssertEqual(next.latestEdit(for: item).stockID, "coast", "the tools show it as well, even before it's developed")
        await settle(next)
        XCTAssertEqual(try now(next, a).stockID, "coast"); XCTAssertEqual(try now(next, a).push, -1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))

        // Already on the print when the app closed: not made a second time.
        try onDisk.write(to: kept)
        let third = openApp()
        third.resumeEdits()
        XCTAssertFalse(third.isDeveloping(a)); XCTAssertNil(third.notice)
    }

    /// A change that closes the app every time mustn't keep the app from opening.
    func testAChangeIsOnlyTriedOnceMore() async throws {
        let app = openApp(), item = try await shoot(app, a)
        let wanted = with(app.latestEdit(for: item)) { $0.stockID = "coast" }
        KeptEdits(url: kept).write([a: .init(edit: wanted, tries: 0), "gone": .init(edit: wanted, tries: 0)])
        let second = openApp()
        second.resumeEdits()
        XCTAssertEqual(KeptEdits(url: kept).read()[a]?.tries, 1, "noted before it starts")
        for _ in 0..<3 where second.isDeveloping(a) { _ = second.takeBack(a) }
        for _ in 0..<50 { await Task.yield() }
        while second.canUndo(a) { try await second.undoEdit(a) }
        KeptEdits(url: kept).write([a: .init(edit: wanted, tries: 1)])
        let third = openApp()
        third.resumeEdits()
        XCTAssertFalse(third.isDeveloping(a))
        XCTAssertNotNil(third.notice, "it says so")
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    // MARK: when it can't be done

    func testAFailedChangeIsMentionedUnlessThePhotoIsGone() async throws {
        let app = openApp(), one = try await shoot(app, a), two = try await shoot(app, b)
        let change = app.edit(a, to: with(app.latestEdit(for: one)) { $0.stockID = "deleted-film" })
        let made = await change.task.value
        XCTAssertFalse(made); XCTAssertNotNil(app.notice)
        XCTAssertEqual(try now(app, a).stockID, "honey", "not quietly left on the wrong film with the rest changed")
        // The one before it went through: Photos still hears of that.
        app.roll.setPhotosID("A", for: one)
        app.edit(a, to: with(app.latestEdit(for: one)) { $0.stockID = "coast" })
        await started(app)
        app.edit(a, to: with(app.latestEdit(for: one)) { $0.stockID = "deleted-film" })
        await settle(app)
        XCTAssertEqual(sent["A"], ["coast"])
        let quiet = openApp()
        let late = quiet.edit(b, to: with(quiet.latestEdit(for: two)) { $0.stockID = "coast" })
        _ = quiet.roll.trash([two], photoToo: false)
        _ = await late.task.value
        XCTAssertNil(quiet.notice)
    }

    // MARK: what a change carries

    func testAChangeCarriesEverySettingAndNothingElse() throws {
        var r = DevelopOptions()
        r.dial = -1; r.sceneEV = 9; r.iso = 400; r.negativeFormat = 2; r.lightCast = [1, 1, 2]; r.processZero = true
        let plain = FrameEdit(stockID: "honey", recipe: r, blur: 0.5)
        XCTAssertEqual(plain.blur, 0.5)
        var e = plain
        e.stockID = "coast"; e.strength = 0.4; e.push = 1.5; e.cropShift = -0.3; e.aspect = nil; e.dateStamp = true; e.border = .film; e.leak = 0.5; e.dust = true
        e.lens = PortraitLens.allCases.last; e.blur = 0.2; e.focus = 0.1; e.grain = 1.75; e.halation = false; e.flare = 0.3; e.expired = 0.6; e.crisp = true
        e.scanner = ScannerLook.allCases.last
        var after = r; e.write(to: &after)
        XCTAssertEqual(FrameEdit(stockID: "coast", recipe: after, blur: 0.9), e, "what's written is what's read")
        XCTAssertEqual(try JSONDecoder().decode(FrameEdit.self, from: JSONEncoder().encode(e)), e)
        XCTAssertEqual([after.dial, after.sceneEV, after.iso], [-1, 9, 400]); XCTAssertEqual(after.negativeFormat, 2)
        XCTAssertEqual(after.lightCast, [1, 1, 2]); XCTAssertEqual(after.processZero, true); XCTAssertEqual(after.date, r.date)
        e.framing = FreeCrop(x: 0.1, y: 0.7, zoom: 2, tilt: -3.2, turns: 3, sideways: true)
        e.write(to: &after)
        XCTAssertEqual(FrameEdit(stockID: "coast", recipe: after, blur: 0.9), e); XCTAssertNil(after.cropShift)
        // Saved and read back too: a whole frame stays whole.
        let saved = try DevelopOptions.tolerant(from: JSONEncoder().encode(after), defaults: DevelopOptions())
        XCTAssertNil(saved.aspect); XCTAssertEqual(FrameEdit(stockID: "coast", recipe: saved, blur: 0.9), e)
        e.aspect = .r1x1; e.write(to: &after)
        XCTAssertEqual(try DevelopOptions.tolerant(from: JSONEncoder().encode(after), defaults: DevelopOptions()).aspect, .r1x1)
        e.aspect = nil; e.write(to: &after)
        XCTAssertEqual(try JSONDecoder().decode(FrameEdit.self, from: JSONEncoder().encode(e)), e)
        plain.write(to: &after)
        XCTAssertNil(after.crop)
        XCTAssertEqual(FrameEdit(stockID: "honey", recipe: after, blur: 0.9), plain, "and it can all be set back")
    }
}

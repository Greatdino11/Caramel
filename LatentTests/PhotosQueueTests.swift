import CoreImage
import CoreLocation
import XCTest
@testable import Latent

/// A frame that doesn't reach the Photos library is remembered and saved later, once.
@MainActor
final class PhotosQueueTests: XCTestCase {
    private struct Busy: LocalizedError { var errorDescription: String? { "Photos is busy" } }

    /// Stands in for the photo library.
    private final class Library {
        struct Photo { let print: Data; let original: Data?; let location: CLLocation?; let date: Date }
        var photos: [String: Photo] = [:]
        var refused = false, undecided = false, asked = 0
        var failure: Error?
        /// Photos makes the photo, but the app never hears back.
        var closesAfterMaking = false
        var finished = true
        var during: (() -> Void)?
        var tries = 0
        var updates: [String: Data] = [:]
        /// How many were in each library change.
        var changes: [Int] = []
        /// Photos the library refuses an edit for, taking the whole change down with it.
        var bad: Set<String> = []
        var duringUpdate: (([PhotoLibrary.Edit]) -> Void)?

        var door: PhotosDoor {
            PhotosDoor(isRefused: { self.refused },
                       authorize: { self.asked += 1; self.undecided = false; if self.refused { throw PhotoLibrary.Failure.denied } },
                       add: { print, original, _, location, date, expect in
                           self.tries += 1
                           if let failure = self.failure { throw failure }
                           let id = "PHOTO-\(self.photos.count + 1)"
                           expect(id)
                           try await Task.sleep(for: .milliseconds(60))       // long enough for two saves to overlap
                           self.photos[id] = Photo(print: print, original: original, location: location, date: date)
                           self.during?()
                           if self.closesAfterMaking { throw CancellationError() }
                           return .init(id: id, finished: self.finished)
                       },
                       exists: { self.photos[$0] != nil },
                       update: { edits in
                           self.changes.append(edits.count)
                           if let failure = self.failure { throw failure }
                           if edits.contains(where: { self.bad.contains($0.assetID) }) { throw Busy() }
                           for e in edits { self.updates[e.assetID] = try Data(contentsOf: e.print) }
                           self.duringUpdate?(edits)
                           return (edits.map(\.assetID), [])
                       },
                       delete: { ids in
                           if let failure = self.failure { throw failure }
                           let found = Set(ids).intersection(self.photos.keys)
                           found.forEach { self.photos[$0] = nil }
                           return found
                       },
                       cloudNames: { _ in [:] }, find: { _ in [:] }, isUndecided: { self.undecided })
        }
    }

    private var dir: URL!
    private var library: Library!
    private let base = "1800000000100"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        library = Library()
        UserDefaults.standard.removeObject(forKey: AppModel.toldPhotosIsOffKey)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: AppModel.toldPhotosIsOffKey)
    }

    /// The app as it is after being opened: everything it knows comes from disk.
    private func openApp() -> AppModel { AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: library.door) }
    private var owedFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("ForPhotos").path)) ?? []).sorted()
    }
    private var options: DevelopOptions {
        var o = DevelopOptions(); o.grainAmount = 0; o.date = Date(timeIntervalSince1970: 1_800_000_000.1)
        return o
    }
    private func cameraFile() throws -> Data {
        let small = SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.2, y: 0.2))
        let cg = try XCTUnwrap(CIContext().createCGImage(small, from: FilmPipeline.wholePixels(small.extent)))
        return try JPEGEncoder.encode(cg, metadata: [:])
    }
    /// Takes a shot the way the app does: kept, developed, put on the roll, and sent to Photos.
    private func takeShot(_ app: AppModel, base: String? = nil, original: Bool = false, saving: Bool = true) async throws {
        let shot = ShotStore.Shot(base: base ?? self.base, stock: .coast, options: options, saveToPhotos: saving, keepOriginal: original)
        try await app.shots.save(shot, frame: CapturedFrame(source: .processed(try cameraFile()), metadata: [:],
                                                            location: CLLocation(latitude: 40.1, longitude: -88.2)))
        await app.developKeptShots()
    }
    private func link(_ app: AppModel) -> String? { app.roll.item(id: base).flatMap { app.roll.photosID(for: $0) } }

    /// The camera says why before iOS asks; until then the photo is on the roll, and noted.
    func testPhotosIsExplainedBeforeIOSAsks() async throws {
        library.undecided = true
        let app = openApp(), shot = Task { try await takeShot(app) }
        for _ in 0..<1000 where !app.explainPhotos { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(app.explainPhotos)
        XCTAssertEqual(library.asked, 0); XCTAssertNotNil(app.roll.item(id: base)); XCTAssertFalse(owedFiles.isEmpty)
        app.photosExplained()
        try await shot.value
        XCTAssertFalse(app.explainPhotos); XCTAssertEqual(library.asked, 1); XCTAssertEqual(link(app), "PHOTO-1"); XCTAssertEqual(owedFiles, [])
        try await takeShot(app, base: "1800000000200")
        XCTAssertFalse(app.explainPhotos, "only the first time"); XCTAssertEqual(library.photos.count, 2)
    }

    func testSavedShotIsLinkedAndNothingIsOwed() async throws {
        let app = openApp()
        try await takeShot(app)
        XCTAssertEqual(link(app), "PHOTO-1")
        XCTAssertEqual(owedFiles, []); XCTAssertEqual(app.owedToPhotos, 0)
        try await takeShot(app, base: "1800000000200", saving: false)
        XCTAssertEqual(library.photos.count, 1, "saving was off for that one")
        XCTAssertEqual(owedFiles, [])
    }

    /// Access is off: the shot is remembered, the user is told once, and it's saved when they allow it.
    func testRefusedShotIsSavedOnceAllowed() async throws {
        library.refused = true
        var app = openApp()
        try await takeShot(app)
        XCTAssertNil(link(app)); XCTAssertEqual(app.owedToPhotos, 1)
        XCTAssertTrue(app.tellPhotosIsOff)
        app.tellPhotosIsOff = false
        try await takeShot(app, base: "1800000000200")
        XCTAssertFalse(app.tellPhotosIsOff, "an alert only the first time")
        XCTAssertEqual(app.owedToPhotos, 2); XCTAssertEqual(app.roll.items.count, 2)

        app = openApp()                             // still refused: nothing is tried, nothing is dropped
        await app.sendOwedToPhotos()
        XCTAssertEqual(app.owedToPhotos, 2); XCTAssertEqual(library.tries, 0)

        library.refused = false                     // iOS closes the app when access changes
        app = openApp()
        await app.sendOwedToPhotos()
        XCTAssertEqual(library.photos.count, 2); XCTAssertEqual(app.owedToPhotos, 0); XCTAssertEqual(owedFiles, [])
        XCTAssertEqual(Set(app.roll.items.compactMap { app.roll.photosID(for: $0) }), ["PHOTO-1", "PHOTO-2"])
        let photo = try XCTUnwrap(library.photos["PHOTO-1"])
        XCTAssertEqual(try XCTUnwrap(photo.location).coordinate.latitude, 40.1, accuracy: 1e-9)
        XCTAssertEqual(photo.date.timeIntervalSince1970, 1_800_000_000.1, accuracy: 0.001, "when it was taken, not saved")
        await app.sendOwedToPhotos()
        XCTAssertEqual(library.photos.count, 2, "once each")
    }

    /// Photos fails for another reason: tried again later, with the original that was to go underneath.
    func testFailedSaveKeepsTheOriginal() async throws {
        library.failure = Busy()
        var app = openApp()
        try await takeShot(app, original: true)
        XCTAssertEqual(owedFiles, ["\(base).json", "\(base).original"])
        app = openApp()
        let problem = await app.sendOwedToPhotos()
        XCTAssertEqual(problem, "Photos is busy"); XCTAssertEqual(app.owedToPhotos, 1)
        XCTAssertFalse(app.tellPhotosIsOff, "access isn't the problem")

        library.failure = nil
        let again = await app.sendOwedToPhotos()
        XCTAssertNil(again)
        let photo = try XCTUnwrap(library.photos["PHOTO-1"])
        XCTAssertEqual(photo.original, try cameraFile())
        XCTAssertEqual(photo.print, try Data(contentsOf: app.roll.items[0].url))
        XCTAssertEqual(owedFiles, [])
    }

    /// Photos made the photo but the app was closed before noting that: it's linked, not made again.
    func testPhotoAlreadyMadeIsNotMadeTwice() async throws {
        library.closesAfterMaking = true
        try await takeShot(openApp(), original: true)
        XCTAssertEqual(library.photos.count, 1)
        library.closesAfterMaking = false
        let app = openApp()
        XCTAssertNil(link(app))
        await app.sendOwedToPhotos()
        XCTAssertEqual(link(app), "PHOTO-1"); XCTAssertEqual(library.photos.count, 1); XCTAssertEqual(library.tries, 1)
        XCTAssertEqual(owedFiles, [])
    }

    /// Two goes at the same frame at once (the app comes back while a save is under way) make one photo.
    func testTwoGoesAtOnceMakeOnePhoto() async throws {
        library.failure = Busy()
        let app = openApp()
        try await takeShot(app)
        library.failure = nil
        let item = app.roll.items[0]
        async let a = app.sendOwedToPhotos()
        async let b = app.saveToPhotos(item)
        async let c = app.sendOwedToPhotos()
        _ = try await (a, b, c)
        XCTAssertEqual(library.photos.count, 1)
        XCTAssertEqual(link(app), "PHOTO-1")
    }

    /// The copy made for Photos is used only while it still matches the print.
    func testReDevelopedFrameIsSavedAsItIsNow() async throws {
        let app = openApp()
        let result = DevelopResult(jpeg: Data([1]), negative: Data([2]), options: options)
        let item = try app.roll.add(result, stock: .coast, base: base)
        func note() async throws {
            let entry = PhotosQueue.Entry(base: base, date: options.date, printMade: app.roll.printMade(item), location: nil)
            try await app.owed.add(entry, print: Data([9]), original: nil)
        }
        try await note()
        await app.sendOwedToPhotos()
        XCTAssertEqual(library.photos["PHOTO-1"]?.print, Data([9]), "the copy with Styles")

        app.roll.setPhotosID(nil, for: item)
        try await note()
        try await Task.sleep(for: .milliseconds(20))
        try app.roll.replace(item, stock: .honey, jpeg: Data([3]), options: options)
        await app.sendOwedToPhotos()
        XCTAssertEqual(library.photos["PHOTO-2"]?.print, Data([3]), "the new print")
    }

    /// Re-developed or deleted while Photos is busy with it.
    func testFrameChangedDuringTheSave() async throws {
        library.failure = Busy()
        let app = openApp()
        try await takeShot(app)
        try await takeShot(app, base: "1800000000200")
        library.failure = nil
        let first = app.roll.items[1], second = app.roll.items[0]
        XCTAssertEqual(first.base, base)
        try await Task.sleep(for: .milliseconds(20))
        library.during = { [library] in
            if library!.photos.count == 1 { try? app.roll.replace(first, stock: .honey, jpeg: Data([3]), options: self.options) }
            else { app.delete([second]) }
        }
        await app.sendOwedToPhotos()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(library.updates, ["PHOTO-1": Data([3])], "Photos gets the new print")
        XCTAssertEqual(app.roll.photosStaleItems(), [])
        XCTAssertEqual(link(app), "PHOTO-1")
        XCTAssertEqual(app.roll.items.map(\.base), [base], "the deleted one stays deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.photosURL.path), "and leaves no link behind")
        app.restore([second.base])
        XCTAssertEqual(app.roll.item(id: second.base).flatMap { app.roll.photosID(for: $0) }, "PHOTO-2", "but knows its photo if it's put back")
        XCTAssertEqual(owedFiles, [])
    }

    /// The original reached Photos but the print didn't go on top: linked, and the print is still to be sent.
    func testUnfinishedPhotoIsMarkedBehind() async throws {
        library.finished = false
        library.during = { [library] in library!.refused = true }       // so the follow-up edit waits
        let app = openApp()
        try await takeShot(app, original: true)
        XCTAssertEqual(link(app), "PHOTO-1")
        XCTAssertEqual(app.roll.photosStaleItems().map(\.base), [base])
        XCTAssertEqual(owedFiles, [])
        library.refused = false
        app.flushPhotos()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(library.updates["PHOTO-1"], try Data(contentsOf: app.roll.items[0].url))
        XCTAssertEqual(app.roll.photosStaleItems(), [])
    }

    /// A frame that was deleted, or that the user doesn't want in Photos after all, isn't owed.
    func testUnwantedFramesAreNotSaved() async throws {
        library.refused = true
        let app = openApp()
        for b in [base, "1800000000200", "1800000000300"] { try await takeShot(app, base: b, original: true) }
        app.delete([try XCTUnwrap(app.roll.item(id: base))])
        library.refused = false
        library.failure = Busy()
        await app.sendOwedToPhotos()
        XCTAssertEqual(app.owedToPhotos, 2); XCTAssertFalse(owedFiles.contains { $0.hasPrefix(base) })
        await app.forgetOwed()
        XCTAssertEqual(app.owedToPhotos, 0); XCTAssertEqual(owedFiles, []); XCTAssertEqual(app.roll.items.count, 2, "still on the roll")
        library.failure = nil
        await app.sendOwedToPhotos()
        XCTAssertTrue(library.photos.isEmpty)
    }

    /// Closed between the roll and Photos: the kept shot still says Photos should get it.
    func testClosedBeforeItWasNoted() async throws {
        var app = openApp()
        let shot = ShotStore.Shot(base: base, stock: .coast, options: options, saveToPhotos: true, keepOriginal: true)
        try await app.shots.save(shot, frame: CapturedFrame(source: .processed(try cameraFile()), metadata: [:]))
        try app.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: options), stock: .coast, base: base)
        app = openApp()
        await app.developKeptShots()
        await app.sendOwedToPhotos()
        XCTAssertEqual(app.roll.items.count, 1)
        XCTAssertEqual(library.photos["PHOTO-1"]?.print, Data([1])); XCTAssertEqual(library.photos["PHOTO-1"]?.original, try cameraFile())
        XCTAssertEqual(link(app), "PHOTO-1")
    }

    /// Frames that were never meant for Photos (imported ones, and those from before this) are left alone.
    func testFramesWithoutANoteAreLeftAlone() async throws {
        let app = openApp()
        try app.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: options), stock: .coast)
        await app.developKeptShots()
        await app.sendOwedToPhotos()
        XCTAssertTrue(library.photos.isEmpty); XCTAssertEqual(app.owedToPhotos, 0)
    }

    /// Closed in the middle of noting a frame: the remains are cleared.
    func testHalfWrittenNoteIsCleared() async throws {
        let queue = PhotosQueue(folder: dir)
        let entry = PhotosQueue.Entry(base: base, date: options.date, printMade: nil, location: nil)
        try await queue.add(entry, print: Data([1]), original: Data([2]))
        try Data([1]).write(to: dir.appendingPathComponent("1800000000200.original"))
        let waiting = await queue.waiting()
        XCTAssertEqual(waiting.map(\.base), [base])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["\(base).json", "\(base).original", "\(base).print"])
    }

    // MARK: re-developing many

    /// `n` frames in Photos whose prints have been made again since.
    private func behind(_ n: Int) throws -> AppModel {
        let app = openApp()
        for i in 0..<n {
            var o = options; o.date = options.date.addingTimeInterval(Double(i))
            let item = try app.roll.add(DevelopResult(jpeg: Data([UInt8(i)]), negative: Data([2]), options: o), stock: .coast)
            app.roll.setPhotosID("P\(i)", for: item)
            app.roll.markPhotosStale(item)
        }
        return app
    }
    private func finish(_ app: AppModel, until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(20))
    }

    /// Hundreds of prints don't fit in memory: they go a few at a time, each once.
    func testManyUpdatesGoAFewAtATime() async throws {
        let app = try behind(57)
        library.duringUpdate = { _ in app.flushPhotos() }       // the app is left or opened again in the middle of each
        app.flushPhotos()
        XCTAssertEqual(app.behindInPhotos, 57)
        app.flushPhotos()
        try await finish(app) { app.behindInPhotos == 0 }
        XCTAssertEqual(library.changes, [10, 10, 10, 10, 10, 7])
        XCTAssertEqual(library.updates.count, 57)
        XCTAssertEqual(app.notice, "Updated 57 photos in Photos")
        for i in 0..<57 { XCTAssertEqual(library.updates["P\(i)"], Data([UInt8(i)])) }
        XCTAssertEqual(app.roll.photosStaleItems(), [])
    }

    /// Each batch is ticked off as it's done, so closing the app loses at most the one under way.
    func testInterruptedUpdateCarriesOnNextTime() async throws {
        var app = try behind(35)
        var left: [Int] = []
        library.duringUpdate = { [library] _ in
            left.append(app.roll.photosStaleItems().count)
            if library!.changes.count == 2 { library!.failure = Busy() }            // nothing gets through after this
        }
        app.flushPhotos()
        try await finish(app) { self.library.changes.count >= 6 }
        XCTAssertEqual(left, [35, 25])
        XCTAssertEqual(library.changes, [10, 10, 10, 1, 1, 1], "it stops asking once Photos keeps saying no")

        library.failure = nil; library.changes = []; library.updates = [:]; library.duringUpdate = nil
        app = openApp()
        XCTAssertEqual(app.roll.photosStaleItems().count, 15)
        app.flushPhotos()
        try await finish(app) { app.behindInPhotos == 0 }
        XCTAssertEqual(library.updates.count, 15, "only what was left")
        XCTAssertEqual(app.roll.photosStaleItems(), [])
    }

    /// One photo that can't be updated doesn't hold up the others.
    func testOneBadPhotoDoesntHoldUpTheRest() async throws {
        library.bad = ["P20"]
        let app = try behind(25)
        app.flushPhotos()
        try await finish(app) { app.behindInPhotos == 1 }
        XCTAssertEqual(app.roll.photosStaleItems().compactMap { app.roll.photosID(for: $0) }, ["P20"], "still marked, for next time")
        XCTAssertEqual(library.updates.count, 24)
    }

    /// Re-developed again while Photos is taking the print before: Photos gets the newest one.
    func testReDevelopedAgainDuringTheUpdate() async throws {
        let app = try behind(3)
        let item = try XCTUnwrap(app.roll.items.first { app.roll.photosID(for: $0) == "P1" })
        try await Task.sleep(for: .milliseconds(20))
        library.duringUpdate = { [library] _ in
            guard library!.changes.count == 1 else { return }
            _ = try? app.roll.replace(item, stock: .honey, jpeg: Data([99]), options: self.options)
        }
        app.flushPhotos()
        try await finish(app) { app.behindInPhotos == 0 }
        XCTAssertEqual(library.updates["P1"], Data([99])); XCTAssertEqual(library.changes, [3, 1])
        XCTAssertEqual(app.roll.photosStaleItems(), [])
    }
}

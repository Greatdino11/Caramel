import CoreImage
import CoreLocation
import ImageIO
import XCTest
@testable import Latent

/// A shot is on disk before it's developed, so closing the app can't lose it.
@MainActor
final class ShotStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// The app as it is after being opened: everything it knows comes from disk.
    private func openApp() -> AppModel { AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll"))) }
    private var keptFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Undeveloped").path)) ?? []).sorted()
    }

    private var options: DevelopOptions {
        var o = DevelopOptions(); o.grainAmount = 0; o.date = Date(timeIntervalSince1970: 1_800_000_000.1)
        return o
    }
    private func shot(_ base: String = "1800000000100", stock: FilmStock = .coast) -> ShotStore.Shot {
        ShotStore.Shot(base: base, stock: stock, options: options, saveToPhotos: false, keepOriginal: true)
    }
    private var smallScene: CIImage { SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.2, y: 0.2)) }
    /// A camera file: the scene as a JPEG.
    private func cameraFile() throws -> Data {
        let cg = try XCTUnwrap(CIContext().createCGImage(smallScene, from: FilmPipeline.wholePixels(smallScene.extent)))
        return try JPEGEncoder.encode(cg, metadata: [:])
    }

    /// Everything a develop needs comes back from disk as it went in.
    func testShotComesBackWhole() async throws {
        let store = ShotStore(folder: dir)
        let exif: [String: Any] = [kCGImagePropertyExifISOSpeedRatings as String: [NSNumber(value: 640)],
                                   kCGImagePropertyExifExposureTime as String: 0.008]
        var frame = CapturedFrame(source: .raw(Data([1, 2, 3, 4]), hint: "com.adobe.raw-image"),
                                  metadata: [kCGImagePropertyExifDictionary as String: exif, "odd": NSNull()], flashFired: true,
                                  location: CLLocation(latitude: 40.1, longitude: -88.2))
        frame.singleFrame = true
        var o = options; o.pushPull = 1; o.border(.white)
        try await store.save(ShotStore.Shot(base: "1800000000100", stock: .coast, options: o, saveToPhotos: true, keepOriginal: true), frame: frame)

        let waiting = await store.waiting()
        let back = try XCTUnwrap(waiting.first)
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(back.stockID, "coast"); XCTAssertTrue(back.saveToPhotos); XCTAssertTrue(back.keepOriginal)
        XCTAssertEqual(back.options.pushPull, 1); XCTAssertEqual(back.options.frame, .white)
        XCTAssertEqual(back.options.seed, o.seed, "same dust and grain")
        let f = try await store.frame(of: back)
        guard case .raw(let data, let hint) = f.source else { return XCTFail("kind") }
        XCTAssertEqual(data, Data([1, 2, 3, 4])); XCTAssertEqual(hint, "com.adobe.raw-image")
        XCTAssertTrue(f.flashFired); XCTAssertTrue(f.singleFrame)
        XCTAssertEqual(try XCTUnwrap(f.location).coordinate.latitude, 40.1, accuracy: 1e-9)
        let e = try XCTUnwrap(f.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any])
        XCTAssertEqual((e[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.intValue, 640)
        XCTAssertEqual((e[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue, 0.008)

        await store.remove(back.base)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    /// A long exposure or panorama has no camera file: its light is kept, highlights above white included, right way up.
    func testSceneLightComesBack() async throws {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) -> CIImage {
            CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: linear)!).cropped(to: rect)
        }
        let top = fill(6, 0.5, 0.25, CGRect(x: 10, y: 24, width: 32, height: 8))
        let scene = top.composited(over: fill(0.02, 0.18, 0.4, CGRect(x: 10, y: 20, width: 32, height: 12)))
        let store = ShotStore(folder: dir)
        try await store.save(shot(), frame: CapturedFrame(source: .image(scene, sceneReferred: true), metadata: [:]))
        let kept = await store.waiting()
        let f = try await store.frame(of: try XCTUnwrap(kept.first))
        guard case .image(let back, let referred) = f.source else { return XCTFail("kind") }
        XCTAssertTrue(referred); XCTAssertEqual(back.extent.size, CGSize(width: 32, height: 12))
        func pixel(_ x: Int, _ y: Int) -> [Float] {
            var p = [Float](repeating: 0, count: 4)
            CIContext().render(back, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
            return p
        }
        for (a, b) in zip(pixel(5, 10), [6, 0.5, 0.25] as [Float]) { XCTAssertEqual(a, b, accuracy: 0.01 * max(1, b)) }
        for (a, b) in zip(pixel(5, 1), [0.02, 0.18, 0.4] as [Float]) { XCTAssertEqual(a, b, accuracy: 0.01) }
    }

    /// Closed in the middle of writing a shot: the remains are cleared, and nothing else is.
    func testHalfWrittenShotIsCleared() async throws {
        let store = ShotStore(folder: dir)
        try await store.save(shot("1800000000100"), frame: CapturedFrame(source: .processed(Data([1])), metadata: [:]))
        try await store.save(shot("1800000000200"), frame: CapturedFrame(source: .processed(Data([2])), metadata: [:]))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("1800000000200.shot"))
        let left = await store.waiting()
        XCTAssertEqual(left.map(\.base), ["1800000000100"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["1800000000100.json", "1800000000100.shot"])
    }

    /// The app is closed while a shot develops: next time it's developed, on its own film, in its own place on the roll.
    func testInterruptedShotIsDevelopedNextTime() async throws {
        let before = openApp()
        try await before.shots.save(shot(), frame: CapturedFrame(source: .processed(try cameraFile()), metadata: [:]))
        // A later shot made it onto the roll.
        var later = options; later.date = options.date.addingTimeInterval(60)
        try before.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: later), stock: .honey)

        let app = openApp()
        let waiting = await app.waitingShots()
        XCTAssertEqual(waiting, 1)
        await app.developKeptShots()
        XCTAssertEqual(app.roll.items.map(\.stockID), ["honey", "coast"], "newest first: the late one goes where it was taken")
        let item = try XCTUnwrap(app.roll.items.last)
        XCTAssertEqual(item.base, "1800000000100"); XCTAssertTrue(item.hasNegative)
        XCTAssertNotNil(RollStore.downsample(item.url, maxPixel: 100), "a readable print")
        XCTAssertEqual(app.roll.recipe(for: item).grainAmount, 0)
        XCTAssertEqual(keptFiles, [])
        XCTAssertFalse(app.isDeveloping)
        app.roll.reload()
        XCTAssertEqual(app.roll.items.map(\.stockID), ["honey", "coast"])
    }

    /// Closed just after the frame reached the roll: it isn't developed a second time.
    func testFinishedShotIsNotDevelopedTwice() async throws {
        let app = openApp()
        try await app.shots.save(shot(), frame: CapturedFrame(source: .processed(try cameraFile()), metadata: [:]))
        try app.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: options), stock: .coast, base: "1800000000100")
        await app.developKeptShots()
        XCTAssertEqual(app.roll.items.count, 1)
        XCTAssertEqual(try Data(contentsOf: app.roll.items[0].url), Data([1]), "left alone")
        XCTAssertEqual(keptFiles, [])
    }

    /// A shot that never develops stops being tried (the app must still open), but is never thrown away.
    func testShotThatKeepsFailingIsKept() async throws {
        let first = openApp()
        try await first.shots.save(shot(), frame: CapturedFrame(source: .processed(Data([0, 1, 2])), metadata: [:]))
        for n in 1...5 {
            let app = openApp()
            await app.developKeptShots()
            let tries = await app.shots.tries("1800000000100"), waiting = await app.waitingShots()
            XCTAssertEqual(tries, min(n, ShotStore.maxTries))
            XCTAssertEqual(waiting, 1)
            XCTAssertTrue(app.roll.items.isEmpty)
        }
        let app = openApp()
        await app.developKeptShots(again: true)
        let tries = await app.shots.tries("1800000000100")
        XCTAssertEqual(tries, 1, "the user can start it again")
        XCTAssertTrue(keptFiles.contains("1800000000100.shot"))
    }

    /// The phone is full when the frame goes on the roll: no half frame is left, the shot is kept, and it's finished
    /// once there's room.
    func testShotIsKeptWhenTheRollCantBeWritten() async throws {
        let app = openApp()
        try await app.shots.save(shot(), frame: CapturedFrame(source: .processed(try cameraFile()), metadata: [:]))
        // Something in the print's place makes the last write fail, after the negative was written.
        let block = app.roll.folderURL.appendingPathComponent("1800000000100_coast.jpg/x", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: block, withIntermediateDirectories: true)
        XCTAssertThrowsError(try app.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: options), stock: .coast, base: "1800000000100"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: app.roll.folderURL.path), [], "nothing half written")

        try fm.createDirectory(at: block, withIntermediateDirectories: true)
        await app.developKeptShots()
        XCTAssertTrue(app.roll.items.isEmpty)
        let tries = await app.shots.tries("1800000000100"), waiting = await app.waitingShots()
        XCTAssertEqual(tries, 0, "running out of room doesn't use up its tries"); XCTAssertEqual(waiting, 1)

        try? fm.removeItem(at: block.deletingLastPathComponent())
        await app.developKeptShots()
        XCTAssertEqual(app.roll.items.map(\.base), ["1800000000100"])
        XCTAssertEqual(keptFiles, [])
    }

    /// Work caught by the app leaving the screen (when iOS blocks the GPU) is done again, and none starts while away.
    func testWorkIsRepeatedAfterLeavingTheScreen() async throws {
        let screen = OnScreen(observing: NotificationCenter())
        var runs = 0
        let result = try await screen.run {
            runs += 1
            if runs == 1 { screen.left(); screen.returned(); return "blank" }
            if runs == 2 { screen.left(); screen.returned(); throw DarkroomError.render }
            return "developed"
        }
        XCTAssertEqual(result, "developed"); XCTAssertEqual(runs, 3)

        screen.left()
        var started = false
        let work = Task { try await screen.run { started = true } }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(started, "waits until the app is back")
        screen.returned()
        try await work.value
        XCTAssertTrue(started)

        do { _ = try await screen.run { throw DarkroomError.decode }; XCTFail("a real failure still comes through") } catch {}
    }
}

private extension DevelopOptions {
    mutating func border(_ style: FrameStyle) { frame = style }
}

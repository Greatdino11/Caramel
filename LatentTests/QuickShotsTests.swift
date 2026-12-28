import XCTest
@testable import Latent

/// Shooting faster than the darkroom works: every photo is taken, waits on disk, and is developed in its turn.
@MainActor
final class QuickShotsTests: XCTestCase {
    private struct Broken: Error {}

    /// Stands in for the camera and the darkroom. Its photos are numbered, and it knows which are in memory.
    private final class Works: @unchecked Sendable {
        private let lock = NSLock()
        private var alive: Set<UInt8> = []
        private var onBench: UInt8?
        private(set) var most = 0
        private(set) var developed: [UInt8] = []
        private var taken: UInt8 = 0
        var broken: Set<UInt8> = []
        /// The darkroom works while this is true, and gives up when it's nil.
        var open: Bool? = true
        var seen: () -> Void = {}

        var inMemory: Int { lock.withLock { count } }
        private var count: Int { alive.count + (onBench.map { alive.contains($0) ? 0 : 1 } ?? 0) }

        var bench: AppModel.Bench {
            .init(expose: { [self] _, _, _, _ in
                taken += 1
                let n = taken
                try await Task.sleep(for: .milliseconds(n % 2 == 1 ? 40 : 5))       // the second is ready before the first
                if broken.contains(n) { throw Broken() }
                return CapturedFrame(source: .processed(photo(n)), metadata: [:])
            }, develop: { [self] frame, _, options in
                guard case .processed(let data) = frame.source, let n = data.first else { throw Broken() }
                lock.withLock { onBench = n; most = max(most, count) }
                defer { lock.withLock { onBench = nil } }
                seen()
                while open == false { try await Task.sleep(for: .milliseconds(5)) }
                if open == nil { throw Broken() }
                developed.append(n)
                return DevelopResult(jpeg: Data([n]), negative: Data([n]), options: options)
            })
        }

        /// Its memory says when it's let go of.
        private func photo(_ n: UInt8) -> Data {
            let size = 4096, bytes = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
            bytes.initializeMemory(as: UInt8.self, repeating: n, count: size)
            lock.withLock { alive.insert(n); most = max(most, count) }
            return Data(bytesNoCopy: bytes, count: size, deallocator: .custom { p, _ in
                p.deallocate()
                self.lock.withLock { _ = self.alive.remove(n) }
            })
        }
    }

    private var dir: URL!
    private var works: Works!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        works = Works()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func openApp(_ works: Works) async -> AppModel {
        let app = AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), bench: works.bench)
        for key in ["saveToPhotos", "hires", "zero", "bigReveal"] { keep(key) }
        app.prefs.saveToPhotos = false; app.prefs.highResolution = false; app.prefs.panoMode = false; app.prefs.zeroProcess = false
        app.prefs.bigReveal = true
        await app.camera.start()
        return app
    }

    /// The tests run in the app itself: leave its settings as they were.
    private func keep(_ key: String) {
        let old = UserDefaults.standard.object(forKey: key)
        addTeardownBlock { UserDefaults.standard.set(old, forKey: key) }
    }

    private var onDisk: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Undeveloped").path)) ?? []).filter { $0.hasSuffix(".shot") }.count
    }
    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }
    private func numbers(_ app: AppModel) throws -> [UInt8] { try app.roll.items.map { try XCTUnwrap(Data(contentsOf: $0.url).first) } }

    func testEveryQuickShotIsTakenAndDevelopedInOrder() async throws {
        let app = await openApp(works)
        var early = 0
        works.seen = { if app.reveal != nil { early += 1 } }
        for _ in 0..<9 { app.capture() }
        XCTAssertEqual(app.refusals, 0); XCTAssertNil(app.notice)
        XCTAssertEqual(app.stillToCome, 9)
        try await wait("all developed") { app.developingCount == 0 }
        XCTAssertEqual(works.developed, Array(1...9), "in the order they were taken")
        XCTAssertEqual(try numbers(app), Array((1...9).reversed()), "newest first")
        XCTAssertEqual(onDisk, 0); XCTAssertFalse(app.isDeveloping)
        XCTAssertEqual(early, 0, "no reveal while there are more to come")
        XCTAssertEqual(app.reveal, app.roll.items.first); XCTAssertEqual(app.lastDeveloped, app.roll.items.first)
        XCTAssertNil(app.errorMessage)
    }

    /// A photo that comes up in the roll has been revealed: it doesn't come up again over the camera. One that nobody saw still does.
    func testAPhotoSeenInTheRollIsntRevealedAgain() async throws {
        let app = await openApp(works)
        app.capture()
        try await wait("developed") { app.developingCount == 0 }
        let first = try XCTUnwrap(app.roll.items.first)
        XCTAssertEqual(app.reveal, first)
        app.sawInRoll("another photo"); XCTAssertEqual(app.reveal, first, "looking at an older one changes nothing")
        app.sawInRoll(first.id); XCTAssertNil(app.reveal, "seen after it was due")

        // Seen the moment it lands, before the reveal is due.
        let watch = Task { @MainActor in
            while !Task.isCancelled { if let new = app.lastDeveloped, new.id != first.id { app.sawInRoll(new.id); return }; await Task.yield() }
        }
        app.capture()
        try await wait("developed") { app.developingCount == 0 && app.roll.items.count == 2 }
        await watch.value
        XCTAssertNil(app.reveal)

        app.capture()
        try await wait("developed") { app.developingCount == 0 && app.roll.items.count == 3 }
        XCTAssertEqual(app.reveal, app.roll.items.first, "the next one is new again")
    }

    /// The same in the grid of all photos: seen if its place is on the screen, and not while another photo is open over it.
    func testAPhotoThatLandsInTheGridHasBeenSeen() async throws {
        let app = await openApp(works)
        app.capture()
        try await wait("developed") { app.developingCount == 0 }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene); window.frame = CGRect(x: 0, y: 0, width: 390, height: 844); window.isHidden = false
        defer { window.isHidden = true }
        let grid = PhotoGridView(model: app, choice: RollChoice()); grid.frame = window.bounds; window.addSubview(grid)
        var revision = 0
        func show(viewing: String?) {
            revision += 1
            grid.show(RollDay.group(app.roll.items), revision: revision, columns: 3, selecting: false, chosen: [], viewing: viewing, covered: 0)
            grid.layoutIfNeeded()
        }
        let first = try XCTUnwrap(app.roll.items.first)
        XCTAssertEqual(app.reveal, first)
        show(viewing: "an older photo"); try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(app.reveal, first, "something else is over it")
        show(viewing: nil); try await wait("seen") { app.reveal == nil }

        app.capture()
        try await wait("developed") { app.developingCount == 0 && app.roll.items.count == 2 }
        XCTAssertEqual(app.reveal, app.roll.items.first)
        show(viewing: nil); try await wait("the next one lands in it") { app.reveal == nil }
    }

    private func checkMemory(_ app: AppModel) async throws {
        works.open = false
        for _ in 0..<12 { app.capture() }
        try await wait("all on disk") { onDisk == 12 }
        try await wait("let go of") { works.inMemory == 1 }
        XCTAssertEqual(app.stillToCome, 12)
        works.open = true
        try await wait("all developed") { app.developingCount == 0 }
        XCTAssertEqual(works.developed, Array(1...12))
        XCTAssertLessThanOrEqual(works.most, app.maxPending)
        XCTAssertGreaterThan(works.most, 1, "taken while another develops")
        try await wait("nothing kept in memory") { works.inMemory == 0 }
    }

    func testShotsWaitOnDiskNotInMemory() async throws {
        let app = await openApp(works)
        try await checkMemory(app)
    }

    func testAt48MPOnlyTwoAreInMemory() async throws {
        let app = await openApp(works)
        app.prefs.highResolution = true
        XCTAssertEqual(app.maxPending, 2)
        try await checkMemory(app)
    }

    /// The app is closed with several waiting: next time they're all developed, in order.
    func testClosedWithSeveralWaiting() async throws {
        works.open = false
        let app = await openApp(works)
        for _ in 0..<5 { app.capture() }
        try await wait("all on disk") { onDisk == 5 }

        let next = Works(), again = await openApp(next)
        next.seen = { [weak again] in XCTAssertEqual(again?.stillToCome, 5 - next.developed.count) }
        await again.developKeptShots()
        XCTAssertEqual(next.developed, [1, 2, 3, 4, 5])
        XCTAssertEqual(try numbers(again), [5, 4, 3, 2, 1])
        XCTAssertNil(again.reveal, "they arrive quietly")
        XCTAssertEqual(again.stillToCome, 0); XCTAssertEqual(onDisk, 0)
        works.open = nil                            // the first app is really gone
        try await wait("gone") { app.developingCount == 0 }
    }

    /// Shots left from before don't make new ones wait for all of them.
    func testNewShotsGoBeforeOnesFromLastTime() async throws {
        works.open = false
        let app = await openApp(works)
        for _ in 0..<3 { app.capture() }
        try await wait("all on disk") { onDisk == 3 }
        let next = Works(), again = await openApp(next)
        next.open = false
        let old = Task { await again.developKeptShots() }
        try await wait("the first is being developed") { again.developingKept }
        again.capture()                             // number 1 of the new camera
        next.open = true
        await old.value
        XCTAssertEqual(next.developed, [1, 1, 2, 3])
        XCTAssertEqual(try numbers(again), [1, 3, 2, 1])
        XCTAssertEqual(again.lastDeveloped, again.roll.items.first)
        works.open = nil
        try await wait("gone") { app.developingCount == 0 }
    }

    /// The phone is full: what can be held in memory is developed from there, and only then is a press refused.
    func testOnlyRefusedWhenThereIsNowhereToPutIt() async throws {
        try Data().write(to: dir.appendingPathComponent("Undeveloped"))         // in the folder's place, so nothing can be kept
        works.open = false
        let app = await openApp(works)
        for n in 1...3 {
            app.capture()
            try await wait("taken") { works.inMemory == n }
            try await Task.sleep(for: .milliseconds(60))
        }
        XCTAssertEqual(app.refusals, 0)
        app.capture()
        XCTAssertEqual(app.refusals, 1); XCTAssertNotNil(app.notice); XCTAssertEqual(app.developingCount, 3)
        works.open = true
        try await wait("all developed") { app.developingCount == 0 }
        XCTAssertEqual(try numbers(app), [3, 2, 1])
        app.capture()
        try await wait("and on") { works.developed.count == 4 }
        XCTAssertEqual(app.refusals, 1)
    }

    /// One the camera fails on doesn't hold up the ones after it.
    func testAFailedShotDoesNotHoldUpTheRest() async throws {
        works.broken = [1, 3]
        let app = await openApp(works)
        for _ in 0..<5 { app.capture() }
        try await wait("done") { app.developingCount == 0 }
        XCTAssertEqual(works.developed, [2, 4, 5]); XCTAssertNotNil(app.errorMessage)
        XCTAssertEqual(onDisk, 0)
    }

    /// Pressed while the camera is still waking up: the photo is taken as soon as it's awake.
    func testAPressWhileTheCameraWakesCounts() async throws {
        keep("saveToPhotos")
        let app = AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), bench: works.bench)
        app.prefs.saveToPhotos = false
        app.capture()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(app.developingCount, 0); XCTAssertEqual(app.refusals, 0)
        await app.camera.start()
        try await wait("taken") { works.developed == [1] }
    }
}

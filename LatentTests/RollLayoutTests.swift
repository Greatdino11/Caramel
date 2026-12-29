import SwiftUI
import XCTest
@testable import Latent

/// Where photos are on the roll, and what sliding a finger over them chooses.
final class RollLayoutTests: XCTestCase {
    private let roll = RollGeometry(width: 393, columns: 3, header: 56, counts: [20, 1, 7])

    func testEveryPhotoIsFoundWhereItIs() {
        for columns in RollLayout.sizes {
            let roll = RollGeometry(width: 393, columns: columns, header: 56, counts: [20, 1, 7])
            for (day, n) in roll.counts.enumerated() { for i in 0..<n {
                let f = roll.frame(day: day, index: i)
                XCTAssertEqual(roll.nearest(to: CGPoint(x: f.midX, y: f.midY)), IndexPath(item: i, section: day))
                XCTAssertTrue(roll.things(from: f.minY + 1, to: f.minY + 2).contains { $0.day == day && $0.photos.contains(i) })
                XCTAssertLessThanOrEqual(f.maxX, 393.01); XCTAssertLessThanOrEqual(f.maxY, roll.height + 0.01)
            } }
        }
    }

    /// Only what's on the screen is laid out, however long the roll.
    func testOnlyWhatIsInSightIsAskedFor() {
        let long = RollGeometry(width: 430, columns: 3, header: 56, counts: Array(repeating: 26, count: 30))
        let things = long.things(from: 5000, to: 5700)
        let photos = things.flatMap { t in t.photos.map { long.frame(day: t.day, index: $0) } }
        XCTAssertLessThan(photos.count, 27)
        for f in photos { XCTAssertGreaterThan(f.maxY, 5000 - 3); XCTAssertLessThan(f.minY, 5700) }
        XCTAssertTrue(RollGeometry(width: 430, columns: 3, header: 56, counts: []).things(from: 0, to: 900).isEmpty)
        XCTAssertNil(RollGeometry(width: 430, columns: 3, header: 56, counts: []).nearest(to: .zero))
    }

    func testAFingerBetweenPhotosMeansTheNearest() {
        XCTAssertEqual(roll.nearest(to: CGPoint(x: 200, y: 10)), IndexPath(item: 0, section: 0), "over the day's name")
        let last = roll.frame(day: 0, index: 19)
        XCTAssertEqual(roll.nearest(to: CGPoint(x: 380, y: last.midY)), IndexPath(item: 19, section: 0), "past the end of a short row")
        XCTAssertEqual(roll.nearest(to: CGPoint(x: 5, y: 99_999)), IndexPath(item: 6, section: 2), "below the roll")
        XCTAssertEqual(roll.nearest(to: CGPoint(x: 5, y: -500)), IndexPath(item: 0, section: 0))
    }

    /// The day's name stays on top while its photos pass, and is pushed out by the next.
    func testNamesStayUntilTheNextOne() {
        XCTAssertEqual(roll.headerFrame(day: 0, pinnedAt: 300).minY, 300)
        let next = roll.headerFrame(day: 1, pinnedAt: 0).minY
        XCTAssertEqual(roll.headerFrame(day: 0, pinnedAt: next - 10).maxY, next, accuracy: 2.01)
        XCTAssertEqual(roll.headerFrame(day: 1, pinnedAt: 300).minY, next)
    }

    func testSlidingChoosesARunAndGoingBackLetsGo() {
        let ids = (0..<10).map(String.init)
        let slide = SlideChoice(start: 3, ids: ids, chosen: ["8"])
        XCTAssertEqual(slide.chosen(to: 6, ids: ids), ["3", "4", "5", "6", "8"])
        XCTAssertEqual(slide.chosen(to: 4, ids: ids), ["3", "4", "8"])
        XCTAssertEqual(slide.chosen(to: 1, ids: ids), ["1", "2", "3", "8"])
        // From one that's chosen, it takes away, and what it passes twice comes back.
        let off = SlideChoice(start: 3, ids: ids, chosen: ["2", "3", "4", "9"])
        XCTAssertEqual(off.chosen(to: 5, ids: ids), ["2", "9"])
        XCTAssertEqual(off.chosen(to: 3, ids: ids), ["2", "4", "9"])
        // What's still developing can't be chosen.
        let tray = [RollView.developingID] + ids
        XCTAssertEqual(SlideChoice(start: 2, ids: tray, chosen: []).chosen(to: 0, ids: tray), ["0", "1"])
    }

    func testDevelopingPhotoStartsToday() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        func item(_ back: Double) -> RollItem {
            RollItem(base: String(Int64((now.timeIntervalSince1970 - back) * 1000)), stockID: "honey", date: now.addingTimeInterval(-back), folder: URL(fileURLWithPath: "/tmp"))
        }
        let today = RollDay.group([item(5), item(400_000)], developing: 2, now: now)
        XCTAssertEqual(today.count, 2)
        XCTAssertEqual(today[0].ids, [RollView.developingID, item(5).id]); XCTAssertEqual(today[0].items.count, 1)
        XCTAssertEqual(today[1].developing, 0)
        // Nothing else from today: it has a day of its own.
        let alone = RollDay.group([item(400_000)], developing: 1, now: now)
        XCTAssertEqual(alone.map(\.ids.count), [1, 1]); XCTAssertEqual(alone[0].ids, [RollView.developingID])
        XCTAssertEqual(RollDay.group([], now: now).count, 0)
        // Two prints of one photo, left by a change of film that was cut off: the grid can only hold it once.
        let old = item(5), new = RollItem(base: old.base, stockID: "peach", date: old.date, folder: old.folder)
        XCTAssertEqual(RollDay.group([new, old, item(9)], now: now).flatMap(\.ids), [new.id, item(9).id])
        // A photo from a camera whose clock was ahead: today is still there once, or the grid crashes on the next shot.
        let ahead = RollDay.group([item(-200_000), item(5), item(400_000)], developing: 1, now: now)
        XCTAssertEqual(ahead.count, 3); XCTAssertEqual(Set(ahead.map(\.key)).count, 3)
        XCTAssertEqual(ahead[1].ids, [RollView.developingID, item(5).id])
    }
}

/// The grid itself: what a pinch and a new photo do to where you are.
@MainActor
final class PhotoGridTests: XCTestCase {
    private var dir: URL!, app: AppModel!, window: UIWindow!

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "rollColumns")
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = dir.appendingPathComponent("Roll")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let print = UIGraphicsImageRenderer(size: .init(width: 30, height: 20)).jpegData(withCompressionQuality: 0.9) { UIColor.gray.setFill(); $0.fill(.init(x: 0, y: 0, width: 30, height: 20)) }
        for i in 0..<120 { try print.write(to: folder.appendingPathComponent("\(1_797_000_000_000 + (i / 20) * 86_400_000 + (i % 20) * 60_000)_honey.jpg")) }
        app = AppModel(roll: RollStore(folder: folder))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = .init(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: RollGrid(viewing: nil, undone: 0, open: { _ in }, exit: {}).environment(app))
        window.isHidden = false
        await draw()
    }
    override func tearDown() async throws {
        window.isHidden = true; window = nil
        UserDefaults.standard.removeObject(forKey: "rollColumns")
        try? FileManager.default.removeItem(at: dir)
    }
    private func draw(_ times: Int = 8) async { for _ in 0..<times { window.layoutIfNeeded(); try? await Task.sleep(for: .milliseconds(25)) } }
    private func scroller() throws -> UICollectionView {
        func find(_ v: UIView) -> UICollectionView? { (v as? UICollectionView) ?? v.subviews.lazy.compactMap(find).first }
        return try XCTUnwrap(find(window))
    }

    func testDaysAreCalledWhatPeopleCallThem() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0, minute: 30)))
        func day(_ hoursAgo: Double) -> RollDay { RollDay(key: "k", title: "Sat 26 Dec", items: [RollItem(base: "1", stockID: "coast", date: now - hoursAgo * 3600, folder: URL(fileURLWithPath: "/tmp"))]) }
        XCTAssertEqual(day(0.2).said(now: now, calendar: cal), "Today")
        XCTAssertEqual(day(1).said(now: now, calendar: cal), "Yesterday", "half an hour after midnight")
        XCTAssertEqual(day(30).said(now: now, calendar: cal), "Sat 26 Dec")
        XCTAssertEqual(RollDay(key: "k", title: "t", items: [], developing: 1).said(now: now, calendar: cal), "Today")
    }

    /// While the strip runs past, it must still be plain which photo is open.
    @MainActor
    func testTheOpenPhotoIsFramedWhileTheStripMoves() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = (0..<30).map { RollItem(base: "\(1_800_000_000_000 - $0 * 1000)", stockID: "coast", date: Date(timeIntervalSince1970: 1_800_000_000 - Double($0)), folder: dir) }
        let strip = PhotoStripView(viewing: Viewing(), roll: RollStore(folder: dir))
        strip.frame = CGRect(x: 0, y: 0, width: 430, height: PhotoStrip.height)
        strip.update(items: items, tray: false, open: items[10].id)
        strip.layoutIfNeeded()
        let scroller = try XCTUnwrap(strip.subviews.first as? UIScrollView)
        // The frame stays in the middle; the photos run through it.
        let gate = try XCTUnwrap(strip.subviews.first { $0.layer.borderWidth > 0 })
        func check(_ open: Int, _ when: String) throws {
            XCTAssertEqual(strip.current, open, when)
            XCTAssertEqual(gate.frame.midX, strip.bounds.midX, accuracy: 0.5, when)
            let photos = scroller.subviews.filter { $0 is UIImageView }.map { ($0, scroller.convert($0.frame, to: strip)) }
            XCTAssertGreaterThan(photos.count, 9, when)
            let one = try XCTUnwrap(photos.min { abs($0.1.midX - gate.frame.midX) < abs($1.1.midX - gate.frame.midX) })
            XCTAssertTrue(photos.allSatisfy { $0.0 === one.0 || $0.1.height < one.1.height + 0.01 }, when)
            XCTAssertTrue(one.1.intersects(gate.frame.insetBy(dx: gate.frame.width * 0.3, dy: 0)), "nothing in the frame, " + when)
        }
        try check(10, "at rest")
        strip.scrollViewWillBeginDragging(scroller)
        try check(10, "under a finger")
        for at in [10.3, 10.6, 14.2, 20.8] as [CGFloat] {
            strip.follow(at)
            try check(Int(at.rounded()), "at \(at)")
        }
        strip.scrollViewDidEndDragging(scroller, willDecelerate: false)
        try check(21, "let go")
    }

    /// The tray comes up under the roll when choosing starts: the photos under the finger mustn't move.
    func testTheTrayDoesntMoveThePhotos() async throws {
        let grid = try scroller()
        grid.contentOffset.y = 900
        await draw(2)
        let before = grid.bounds.height
        window.frame.size.height -= 70
        await draw()
        XCTAssertLessThan(grid.bounds.height, before)
        XCTAssertEqual(grid.contentOffset.y, 900, accuracy: 0.5)
    }

    /// The photo in the middle is still about there at every size.
    func testChangingTheSizeKeepsThePhotoInPlace() async throws {
        let list = try scroller(), grid = try XCTUnwrap(app.stage.grid)
        list.setContentOffset(.init(x: 0, y: 2600), animated: false)
        await draw()
        let middle = list.convert(CGPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil)
        let held = try XCTUnwrap(app.stage.cells.min { hypot($0.value.midX - middle.x, $0.value.midY - middle.y) < hypot($1.value.midX - middle.x, $1.value.midY - middle.y) })
        for size in [5, 2, 3] {
            UserDefaults.standard.set(size, forKey: "rollColumns")
            await draw(40)
            let now = try XCTUnwrap(grid.place(of: held.key), "out of sight at \(size)")
            XCTAssertEqual(now.midY, held.value.midY, accuracy: 3, "at \(size)")
            XCTAssertEqual(now.width, (393 - CGFloat(size - 1) * 2) / CGFloat(size), accuracy: 0.5)
        }
    }

    /// What you're looking at doesn't move when a photo lands above it.
    func testANewPhotoMovesNothingYouAreLookingAt() async throws {
        let list = try scroller(), grid = try XCTUnwrap(app.stage.grid)
        list.setContentOffset(.init(x: 0, y: 1500), animated: false)
        await draw()
        let (id, before) = try XCTUnwrap(app.stage.cells.first { $0.value.minY > 200 && $0.value.maxY < 600 })
        let made = DevelopResult(jpeg: try Data(contentsOf: app.roll.items[0].url), negative: Data([1]), options: DevelopOptions(date: app.roll.items[0].date.addingTimeInterval(9 * 86_400)), depth: nil)
        try app.roll.add(made, stock: .honey)
        await draw(24)
        XCTAssertEqual(try XCTUnwrap(grid.place(of: id)).minY, before.minY, accuracy: 1)
        XCTAssertGreaterThan(list.contentOffset.y, 1600, "the roll got longer above it")
    }

    func testAPhotoInTheAirLeavesItsPlaceEmpty() async throws {
        let list = try scroller(), grid = try XCTUnwrap(app.stage.grid), id = app.roll.items[1].id
        func cell() throws -> PhotoCell { try XCTUnwrap(list.cellForItem(at: IndexPath(item: 1, section: 0)) as? PhotoCell) }
        XCTAssertFalse(try cell().away)
        grid.set(id, away: true); XCTAssertTrue(try cell().away)
        grid.set(id, away: false); XCTAssertFalse(try cell().away)
    }

    /// Closed, a photo is back in its place, however it was closed. Pulled away with Reduce Motion on, its place stayed grey.
    func testAClosedPhotoIsBackInItsPlace() async throws {
        defer { Motion.pretended = nil }
        window.rootViewController = UIHostingController(rootView: RollView(openLatest: false).environment(app))
        await draw()
        func find<V: UIView>(_ v: UIView, _ kind: V.Type) -> V? { (v as? V) ?? v.subviews.lazy.compactMap { find($0, kind) }.first }
        let id = app.roll.items[1].id
        for (still, pulled) in [(false, true), (false, false), (true, true), (true, false)] {
            let how = "Reduce Motion \(still ? "on" : "off"), \(pulled ? "pulled away" : "by the button")"
            Motion.pretended = still
            let grid = try XCTUnwrap(app.stage.grid)
            grid.act.open(id)
            await draw(40)
            XCTAssertEqual(app.frameOpen, id, how)
            let pages = try XCTUnwrap(find(window, PhotoPages.self), how)
            if pulled {
                pages.actions.pulling(true)
                pages.page?.lifted = 1
                let flight = try XCTUnwrap(pages.flight(velocity: CGSize(width: 0, height: 900)), how)
                XCTAssertEqual(flight.lifted, 1)
                pages.actions.close(flight)
            } else { pages.close() }
            await draw(60)
            XCTAssertNil(app.frameOpen, how)
            XCTAssertFalse(app.stage.isFlying(id), how)
            let list = try scroller()
            XCTAssertFalse(try XCTUnwrap(list.cellForItem(at: IndexPath(item: 1, section: 0)) as? PhotoCell).away, how)
        }
    }
}

/// Pictures for the grid are read once, kept, and made again when the print changes.
final class PrintPicturesTests: XCTestCase {
    func testSmallPictureIsKeptOnDiskUntilThePrintChanges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let kept = dir.appendingPathComponent("kept")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func print(_ color: UIColor) throws {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            try UIGraphicsImageRenderer(size: .init(width: 1500, height: 1000), format: format).jpegData(withCompressionQuality: 0.9) { color.setFill(); $0.fill(.init(x: 0, y: 0, width: 1500, height: 1000)) }
                .write(to: dir.appendingPathComponent("1000_honey.jpg"))
        }
        func color(_ image: UIImage?) throws -> [UInt8] {
            var px = [UInt8](repeating: 0, count: 4)
            let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            c?.draw(try XCTUnwrap(image?.cgImage), in: .init(x: 0, y: 0, width: 1, height: 1))
            return px
        }
        var item = RollItem(base: "1000", stockID: "honey", date: Date(timeIntervalSince1970: 1), folder: dir)
        try print(.red)
        let first = PrintPictures(folder: kept)
        XCTAssertNil(first.now(item, PrintPictures.grid))
        // Several at once are one piece of work, and all get it.
        async let a = first.picture(item, PrintPictures.grid), b = first.picture(item, PrintPictures.grid)
        let (one, two) = await (a, b)
        XCTAssertEqual(one?.size.width, CGFloat(PrintPictures.grid)); XCTAssertTrue(one === two)
        XCTAssertNotNil(first.now(item, PrintPictures.grid))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept.path).count, 1)

        // The app is opened again: the kept one is used for smaller sizes too.
        let small = await PrintPictures(folder: kept).picture(item, 400)
        XCTAssertEqual(small?.size.width, 400); XCTAssertGreaterThan(try color(small)[0], 200)

        try await Task.sleep(for: .milliseconds(20))
        try print(.blue); item.stamp = 5
        let changed = await PrintPictures(folder: kept).picture(item, 400)
        XCTAssertGreaterThan(try color(changed)[2], 200); XCTAssertLessThan(try color(changed)[0], 60)
        await first.prepare([item])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: kept.path).count, 1, "the one of the print that's gone is cleared")
    }

    func testAPictureNobodyWaitsForIsDropped() async throws {
        let item = RollItem(base: "1", stockID: "honey", date: Date(), folder: URL(fileURLWithPath: "/nowhere"))
        let pictures = PrintPictures(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let asked = Task { await pictures.picture(item, 400) }
        asked.cancel()
        let got = await asked.value
        XCTAssertNil(got)
    }
}

/// Photos from the library don't get what the camera adds to its own, unless that's asked for.
@MainActor
final class ImportOptionsTests: XCTestCase {
    func testTheCamerasExtrasAreLeftOff() {
        let app = AppModel(roll: RollStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        let p = app.prefs, was = (p.frameStyle, p.lightLeak, p.dust, p.dateStamp)
        defer { (p.frameStyle, p.lightLeak, p.dust, p.dateStamp) = was }
        (p.frameStyle, p.lightLeak, p.dust, p.dateStamp) = (.white, 0.5, true, true)
        let taken = Date(timeIntervalSince1970: 1_000_000), size = CGSize(width: 4000, height: 3000)
        let plain = app.importOptions(for: .coast, with: [], size: size, date: taken)
        XCTAssertEqual(plain.frame, .none); XCTAssertNil(plain.lightLeak); XCTAssertNil(plain.dust); XCTAssertFalse(plain.dateStamp)
        XCTAssertEqual(plain.date, taken); XCTAssertEqual(plain.aspect, .r3x2)
        let some = app.importOptions(for: .coast, with: [.border, .date], size: CGSize(width: 3000, height: 3000), date: taken)
        XCTAssertEqual(some.frame, .white); XCTAssertTrue(some.dateStamp); XCTAssertNil(some.lightLeak); XCTAssertNil(some.dust)
        XCTAssertNil(some.aspect, "a square stays square")
        XCTAssertEqual(app.cameraExtras, [.border, .leak, .dust, .date])
        p.dust = false; XCTAssertEqual(app.cameraExtras, [.border, .leak, .date])
    }
}

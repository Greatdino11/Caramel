import ImageIO
import XCTest
@testable import Latent

/// Looking at a photo: zoom that shows its real pixels where the finger is, pages that agree with the screen about which photo is open.
@MainActor
final class ViewerTests: XCTestCase {
    private var dir: URL!, window: UIWindow!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = whole
    }
    override func tearDown() async throws { window = nil; try? FileManager.default.removeItem(at: dir) }

    private func picture(_ w: Int, _ h: Int, _ color: UIColor = .gray) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: .init(width: w, height: h), format: f).image { color.setFill(); $0.fill(.init(x: 0, y: 0, width: w, height: h)) }
    }
    private func assertSame(_ a: CGRect, _ b: CGRect, _ within: CGFloat = 0.5, _ why: String = "", line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: within, "\(why) \(a) \(b)", line: line) }
    }

    // MARK: zoom

    private let home = CGRect(x: 0, y: 60, width: 430, height: 500), whole = CGRect(x: 0, y: 0, width: 430, height: 932)
    private func page() -> PhotoPage {
        let page = PhotoPage(frame: whole)
        window.addSubview(page)
        page.arrange(home: home, room: home)
        page.show(picture(800, 1200)); page.pixels = CGSize(width: 2688, height: 4032)
        return page
    }

    func testAPhotoRestsInTheMiddleOfItsPlace() {
        let page = self.page()
        assertSame(page.photoOnScreen, CGRect(x: (430 - 1000 / 3.0) / 2, y: 60, width: 1000 / 3.0, height: 500))
        page.arrange(home: whole, room: whole)
        assertSame(page.photoOnScreen, CGRect(x: 0, y: (932 - 645) / 2, width: 430, height: 645))
    }

    func testDoubleTapShowsThePointAtOneToOneAndGoesBack() {
        let page = self.page(), rest = page.photoOnScreen
        page.zoomStarts = { page.arrange(home: self.home, room: self.whole) }
        let spot = CGPoint(x: 215, y: 310)
        func under() -> CGPoint { let r = page.photoOnScreen; return CGPoint(x: (spot.x - r.minX) / r.width, y: (spot.y - r.minY) / r.height) }
        let before = under()
        page.toggleZoom(at: spot, animated: false)
        XCTAssertEqual(page.magnification, 1, accuracy: 0.001, "one pixel of the print on one of the screen's")
        XCTAssertEqual(under().x, before.x, accuracy: 0.002); XCTAssertEqual(under().y, before.y, accuracy: 0.002)
        XCTAssertGreaterThanOrEqual(page.maximumZoomScale / page.zoomScale, 1.99, "and on to 2:1")
        page.toggleZoom(at: spot, animated: false)
        assertSame(page.photoOnScreen, rest)
    }

    /// The first tap of a double tap hides the controls, which moves the photo before the second lands.
    func testDoubleTapZoomsToWhatWasFirstTouched() {
        let page = self.page(), spot = CGPoint(x: 215, y: 310)
        func under() -> CGFloat { let r = page.photoOnScreen; return (spot.y - r.minY) / r.height }
        let touched = under()
        page.aim(at: spot)
        page.arrange(home: whole, room: whole)
        XCTAssertNotEqual(under(), touched, accuracy: 0.02)
        page.toggleZoom(at: spot, animated: false)
        XCTAssertEqual(under(), touched, accuracy: 0.002)
    }

    /// Bringing the controls back over a zoomed photo changes where it will go back to, not what's seen.
    func testAZoomedPhotoStaysPutWhenItsPlaceChanges() {
        let page = self.page()
        page.zoomStarts = { page.arrange(home: self.home, room: self.whole) }
        page.toggleZoom(at: CGPoint(x: 215, y: 310), animated: false)
        let seen = page.photoOnScreen
        page.arrange(home: whole, room: whole)
        assertSame(page.photoOnScreen, seen, 1)
        XCTAssertEqual(page.magnification, 1, accuracy: 0.002)
        page.toggleZoom(at: .zero, animated: false)
        assertSame(page.photoOnScreen, CGRect(x: 0, y: (932 - 645) / 2, width: 430, height: 645))
    }

    func testANewPrintKeepsTheZoomUnlessItsShapeChanged() {
        let page = self.page()
        page.toggleZoom(at: CGPoint(x: 215, y: 310), animated: false)
        let seen = page.photoOnScreen
        page.show(picture(1600, 2400, .red))
        assertSame(page.photoOnScreen, seen)
        page.show(picture(1000, 1000))
        XCTAssertFalse(page.isZoomed)
        assertSame(page.photoOnScreen, CGRect(x: 0, y: 95, width: 430, height: 430))
    }

    // MARK: letting go

    func testWhereAPulledPhotoLands() {
        typealias P = PhotoPages
        XCTAssertEqual(P.landing(y: 40, speed: 0), .page)
        XCTAssertEqual(P.landing(y: 40, speed: 1500), .away, "a short flick is enough")
        XCTAssertEqual(P.landing(y: 200, speed: 0), .away)
        XCTAssertEqual(P.landing(y: 240, speed: -600), .page, "thrown back")
        XCTAssertEqual(P.landing(y: -60, speed: -900), .info)
        XCTAssertEqual(P.landing(y: -60, speed: 0), .page)
    }

    // MARK: pages

    private func roll(_ n: Int) throws -> RollStore {
        let folder = dir.appendingPathComponent("Roll")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let jpeg = try XCTUnwrap(picture(30, 20).jpegData(compressionQuality: 0.9))
        for i in 0..<n { try jpeg.write(to: folder.appendingPathComponent("\(1_797_000_000_000 + i * 60_000)_honey.jpg")) }
        return RollStore(folder: folder)
    }
    private func pages(_ roll: RollStore) -> (PhotoPages, () -> [String]) {
        final class Heard { var ids: [String] = [] }
        let heard = Heard(), pages = PhotoPages(viewing: Viewing(), roll: roll)
        pages.frame = whole
        window.addSubview(pages)
        pages.actions.open = { heard.ids.append($0) }
        return (pages, { heard.ids })
    }
    private func update(_ pages: PhotoPages, _ roll: RollStore, open: String, tray: Bool = false) {
        pages.update(items: roll.items, tray: tray, open: open, area: home, angle: 0, quick: nil, busy: false)
        pages.layoutIfNeeded()
    }

    func testPagesFollowTheOpenPhotoWhenTheRollChanges() throws {
        let roll = try self.roll(6), (pages, heard) = self.pages(roll), ids = roll.items.map(\.id)
        update(pages, roll, open: ids[3])
        XCTAssertEqual(pages.current, 3)
        roll.trash([roll.items[0]], photoToo: false)             // one before it goes
        update(pages, roll, open: ids[3])
        XCTAssertEqual(pages.current, 2)
        roll.trash([roll.items[2]], photoToo: false)             // it goes itself: the screen opens the next
        update(pages, roll, open: ids[4])
        XCTAssertEqual(pages.current, 2)
        XCTAssertEqual(heard(), [], "told by the screen, so nothing to tell it")
    }

    func testScrubbingOpensOnlyThePhotoItStopsAt() throws {
        let roll = try self.roll(9), (pages, heard) = self.pages(roll), ids = roll.items.map(\.id)
        update(pages, roll, open: ids[0])
        for i in 1...6 { pages.scrub(to: i) }
        XCTAssertEqual(heard(), []); XCTAssertEqual(pages.viewing.passing, ids[6])
        pages.scrubbed()
        XCTAssertEqual(heard(), [ids[6]]); XCTAssertNil(pages.viewing.passing)
        pages.turnPage(by: 1); pages.turnPage(by: 5)
        XCTAssertEqual(heard(), [ids[6], ids[7]], "and not past the end")
    }

    func testAPhotoLandsInTheTraysPlace() throws {
        let roll = try self.roll(3), (pages, _) = self.pages(roll)
        update(pages, roll, open: PhotoPages.tray, tray: true)
        XCTAssertEqual(pages.current, 0)
        let tray = pages.page
        let made = DevelopResult(jpeg: Data([1]), negative: Data([2]), options: DevelopOptions(date: Date(timeIntervalSince1970: 1_798_000_000)), depth: nil)
        let new = try roll.add(made, stock: .honey)
        update(pages, roll, open: new.id)
        XCTAssertEqual(pages.current, 0)
        XCTAssertTrue(pages.page === tray, "the same page, so it comes up where it was awaited")
    }

    // MARK: the border, and the facts

    /// Compared with a real print: the photo is red, and has to be exactly where the border leaves it.
    func testTheBordersOpening() throws {
        let photo = try XCTUnwrap(picture(400, 600, .red).cgImage)
        for border in [FrameStyle.none, .white, .black] {
            var o = DevelopOptions(); o.frame = border; o.dateStamp = false
            let print = Finisher.finish(photo, stock: .honey, options: o), w = print.width, h = print.height
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let c = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.draw(print, in: CGRect(x: 0, y: 0, width: w, height: h))
            var red = CGRect.null
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4] > 200 && px[(y * w + x) * 4 + 1] < 60 { red = red.union(CGRect(x: x, y: y, width: 1, height: 1)) } }
            let o2 = PrintBorder.opening(photo: CGSize(width: 400, height: 600), border: border)
            assertSame(CGRect(x: o2.minX * CGFloat(w), y: o2.minY * CGFloat(h), width: o2.width * CGFloat(w), height: o2.height * CGFloat(h)), red, 1.5, "\(border)")
        }
    }

    func testFacts() {
        let exif: [String: Any] = [kCGImagePropertyExifExposureTime as String: 0.0008250825, kCGImagePropertyExifFNumber as String: 1.78,
                                   kCGImagePropertyExifISOSpeedRatings as String: [100], kCGImagePropertyExifFocalLenIn35mmFilm as String: 48]
        let f = PhotoFacts([kCGImagePropertyExifDictionary as String: exif, kCGImagePropertyPixelWidth as String: 2688, kCGImagePropertyPixelHeight as String: 4032])
        XCTAssertEqual(f.shutter, "1/1212"); XCTAssertEqual(f.iso, "100"); XCTAssertEqual(f.lens, "48 mm")
        XCTAssertEqual(PhotoFacts.shutter(2), "2 s"); XCTAssertNil(PhotoFacts.shutter(0))
        XCTAssertEqual(PhotoFacts([:]), PhotoFacts([:])); XCTAssertNil(PhotoFacts([:]).shutter); XCTAssertNil(PhotoFacts([:]).size)
    }
}

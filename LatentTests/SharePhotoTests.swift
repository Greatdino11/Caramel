import ImageIO
import XCTest
@testable import Latent

/// Sharing a photo in a border or laid out for Instagram: always a copy, never the photo on the roll.
final class SharePhotoTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func photo(border: FrameStyle = .none, film: FilmStock? = .honey) throws -> SharedPhoto {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let picture = UIGraphicsImageRenderer(size: .init(width: 400, height: 600), format: f).image { UIColor.systemTeal.setFill(); $0.fill(.init(x: 0, y: 0, width: 400, height: 600)) }
        let url = dir.appendingPathComponent("a.jpg")
        try JPEGEncoder.encode(XCTUnwrap(picture.cgImage), metadata: [kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifFNumber as String: 1.8]]).write(to: url)
        return SharedPhoto(url: url, base: "a", film: film, border: border, date: Date(timeIntervalSince1970: 7))
    }

    func testAsItIsSharesThePrintItself() throws {
        let p = try photo()
        XCTAssertEqual(try p.file(.photo), p.url)
    }

    func testEveryOtherOneIsACopyInItsOwnShape() throws {
        let p = try photo(), before = try Data(contentsOf: p.url)
        for style in ShareStyle.allCases where style != .photo {
            let url = try p.file(style)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertNotEqual(url, p.url)
            let size = try XCTUnwrap(PhotoPager.pixelSize(url)), shape = size.height / size.width
            switch style {
            case .post: XCTAssertEqual(shape, 5 / 4, accuracy: 0.01)
            case .story: XCTAssertEqual(shape, 16 / 9, accuracy: 0.01)
            default: XCTAssertGreaterThan(size.width, 400, style.rawValue); XCTAssertGreaterThan(size.height, 600, style.rawValue)
            }
            XCTAssertEqual(PhotoFacts.read(url).aperture, "f/1.8", "how it was taken goes along")
        }
        XCTAssertEqual(try Data(contentsOf: p.url), before, "the photo on the roll isn't touched")
    }

    /// The small picture on the sheet is what will be shared.
    func testTheBorderIsTheOneTheDarkroomMakes() throws {
        let p = try photo(), src = try XCTUnwrap(CGImageSourceCreateWithURL(p.url as CFURL, nil)), print = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        var o = DevelopOptions(); o.frame = .white; o.date = p.date
        let made = try XCTUnwrap(p.picture(.white, of: print)), real = Finisher.finish(print, stock: .honey, options: o)
        XCTAssertEqual(made.width, real.width); XCTAssertEqual(made.height, real.height)
        XCTAssertEqual(made.dataProvider?.data, real.dataProvider?.data)
    }

    func testNoBorderRoundABorder() {
        XCTAssertEqual(ShareStyle.choices(border: .none, hasFilm: true), ShareStyle.allCases)
        XCTAssertEqual(ShareStyle.choices(border: .white, hasFilm: true), [.photo, .post, .story])
        XCTAssertEqual(ShareStyle.choices(border: .none, hasFilm: false), [.photo, .post, .story], "the border carries the film's name")
    }
}

import XCTest
@testable import Latent

/// What the widgets are given, and where a tap on them goes.
final class WidgetTests: XCTestCase {
    private let photo = CGSize(width: 1000, height: 750), wide = CGSize(width: 364, height: 170), square = CGSize(width: 170, height: 170)

    func testACropIsAsLargeAsItCanBeInTheWidgetsShape() {
        for shape in [wide, square, CGSize(width: 100, height: 300)] {
            let r = WidgetFeed.crop(photo, to: shape, focus: CGPoint(x: 0.5, y: 0.5))
            XCTAssertEqual(r.width / r.height, shape.width / shape.height, accuracy: 0.001)
            XCTAssertTrue(abs(r.width - photo.width) < 0.01 || abs(r.height - photo.height) < 0.01)
        }
    }

    func testACropKeepsWhatMattersAndStaysInsideThePhoto() {
        let whole = CGRect(origin: .zero, size: photo)
        for x in stride(from: 0.0, through: 1, by: 0.25) {
            for y in stride(from: 0.0, through: 1, by: 0.25) {
                let r = WidgetFeed.crop(photo, to: wide, focus: CGPoint(x: x, y: y))
                XCTAssertTrue(whole.insetBy(dx: -0.01, dy: -0.01).contains(r))
                XCTAssertTrue(r.insetBy(dx: -0.01, dy: -0.01).contains(CGPoint(x: x * 1000, y: y * 750)) , "\(x) \(y)")
            }
        }
        // A face near the top of an upright photo isn't cut off by the wide widget, as a crop round the middle would.
        let upright = CGSize(width: 750, height: 1000)
        XCTAssertLessThan(WidgetFeed.crop(upright, to: wide, focus: CGPoint(x: 0.5, y: 0.2)).minY, 100)
    }

    func testAnIndexFromAnOlderVersionStillReads() throws {
        let old = #"[{"file":"a-1.jpg","stock":"Honey 200","date":0,"landscape":true}]"#
        let entry = try XCTUnwrap(JSONDecoder().decode([WidgetFeed.Entry].self, from: Data(old.utf8)).first)
        XCTAssertEqual(entry.stock, "Honey 200")
        XCTAssertNil(entry.base)
        XCTAssertNil(entry.focus)
    }

    func testATapFindsItsWayBack() throws {
        for link in [WidgetLink.camera, .photo("20261226-181102"), .photo("a b_2")] {
            XCTAssertEqual(WidgetLink(try XCTUnwrap(link.url)), link)
        }
        XCTAssertNil(WidgetLink(try XCTUnwrap(URL(string: "https://photo/x"))))
        XCTAssertNil(WidgetLink(try XCTUnwrap(URL(string: "latent://photo"))))
    }
}

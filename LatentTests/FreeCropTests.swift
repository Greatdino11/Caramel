import CoreImage
import XCTest
@testable import Latent

/// Cropping closer, level and turned.
final class FreeCropTests: XCTestCase {
    private let tall = CGSize(width: 3024, height: 4032), wide = CGSize(width: 4032, height: 3024)

    /// However it's set, none of its corners is off the negative, and it has its shape.
    func testNoCornerIsEverOffTheNegative() {
        for n in [tall, wide] { for a in [nil] + AspectRatio.allCases.map(Optional.some) { for sideways in [false, true] {
            for tilt in stride(from: -45.0, through: 45, by: 7.5) { for zoom in [1, 1.3, 4] { for x in [-1, 0, 1.0] { for y in [-1, 0.5, 1.0] {
                let g = CropGeometry(negative: n, aspect: a, crop: FreeCrop(x: x, y: y, zoom: zoom, tilt: tilt, sideways: sideways))
                for (i, j) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
                    let p = CGPoint(x: i * g.size.width / 2, y: j * g.size.height / 2).turned(-tilt)
                    XCTAssertLessThanOrEqual(abs(g.centre.x + p.x), n.width / 2 + 0.01); XCTAssertLessThanOrEqual(abs(g.centre.y + p.y), n.height / 2 + 0.01)
                }
                let long = a?.longOverShort ?? 4 / 3
                XCTAssertEqual(max(g.size.width, g.size.height) / min(g.size.width, g.size.height), long, accuracy: 0.001)
                if let a, a != .r1x1 { XCTAssertEqual(g.size.height > g.size.width, (n == tall) != sideways) }
            } } } }
        } } }
    }

    /// Only slid, it's the crop there always was.
    func testPlainCropsAreAsTheyWere() {
        for n in [tall, wide] { for a in AspectRatio.allCases { for shift in [-1, -0.35, 0, 0.8, 1] {
            let old = FilmPipeline.cropRect(CGRect(origin: .zero, size: n), to: a, shift: shift), g = CropGeometry(negative: n, aspect: a, crop: FreeCrop(x: shift, y: shift))
            XCTAssertEqual(g.size.width, old.width, accuracy: 1.5); XCTAssertEqual(g.size.height, old.height, accuracy: 1.5)
            XCTAssertEqual(n.width / 2 + g.centre.x, old.midX, accuracy: 1.5); XCTAssertEqual(n.height / 2 - g.centre.y, old.midY, accuracy: 1.5)
        } } }
        var e = FrameEdit(stockID: "honey", recipe: DevelopOptions(), blur: 0.6)
        e.framing = FreeCrop(x: 0.3, y: 0.3)
        XCTAssertNil(e.crop); XCTAssertEqual(e.cropShift, 0.3)
        e.framing.zoom = 2
        XCTAssertEqual(e.crop, FreeCrop(x: 0.3, y: 0.3, zoom: 2)); XCTAssertEqual(e.cropShift, 0)
        e.framing = FreeCrop()
        XCTAssertNil(e.crop); XCTAssertEqual(e.cropShift, 0)
    }

    /// The right piece comes out, the right way up: a white spot off to one side lands where it should.
    func testWhatIsCutOut() {
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        // 400 × 300 with a spot 100 right of the middle and 50 up.
        let spot = CIImage(color: .white).cropped(to: CGRect(x: 294, y: 194, width: 12, height: 12))
        let image = spot.composited(over: CIImage(color: .black)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 300))
        func found(_ c: FreeCrop, _ aspect: AspectRatio? = nil) -> (size: CGSize, at: CGPoint) {
            let out = CropGeometry(negative: CGSize(width: 400, height: 300), aspect: aspect, crop: c).cut(image), w = Int(out.extent.width), h = Int(out.extent.height)
            XCTAssertEqual(out.extent.origin, .zero)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            context.render(out, toBitmap: &px, rowBytes: w * 4, bounds: out.extent, format: .RGBA8, colorSpace: nil)
            XCTAssertTrue(stride(from: 3, to: px.count, by: 4).allSatisfy { px[$0] == 255 }, "nothing is see-through at the edges")
            var x = 0.0, y = 0.0, n = 0.0
            for i in 0..<w * h where px[i * 4] > 128 { x += Double(i % w) + 0.5; y += Double(i / w) + 0.5; n += 1 }
            return (out.extent.size, n == 0 ? .zero : CGPoint(x: x / n - Double(w) / 2, y: y / n - Double(h) / 2))       // from the middle, down
        }
        func check(_ c: FreeCrop, _ size: CGSize, _ at: CGPoint, line: UInt = #line) {
            let f = found(c)
            XCTAssertEqual(f.size.width, size.width, accuracy: 1.01, line: line); XCTAssertEqual(f.size.height, size.height, accuracy: 1.01, line: line)
            XCTAssertEqual(f.at.x, at.x, accuracy: 1.5, line: line); XCTAssertEqual(f.at.y, at.y, accuracy: 1.5, line: line)
        }
        check(FreeCrop(), CGSize(width: 400, height: 300), CGPoint(x: 100, y: -50))
        check(FreeCrop(x: 1, y: 1, zoom: 2), CGSize(width: 200, height: 150), CGPoint(x: 0, y: 25))
        check(FreeCrop(turns: 1), CGSize(width: 300, height: 400), CGPoint(x: 50, y: 100))               // clockwise: right goes down
        check(FreeCrop(turns: 3), CGSize(width: 300, height: 400), CGPoint(x: -50, y: -100))
        let tilted = CropGeometry(negative: CGSize(width: 400, height: 300), aspect: nil, crop: FreeCrop(tilt: 10))
        check(FreeCrop(tilt: 10), tilted.size, CGPoint(x: 100, y: -50).turned(10))
    }

    /// Made level or put in another shape, it stays about the same spot.
    func testItKeepsItsPlace() {
        let c = FreeCrop(x: 0.5, y: -0.4, zoom: 3), was = CropGeometry(negative: tall, aspect: .r3x2, crop: c).centre
        let level = c.keepingPlace(on: tall, from: .r3x2, to: .r3x2) { $0.tilt = 8 }, square = c.keepingPlace(on: tall, from: .r3x2, to: .r1x1) { _ in }
        for (d, a) in [(level, AspectRatio.r3x2), (square, .r1x1)] {
            let now = CropGeometry(negative: tall, aspect: a, crop: d).centre
            XCTAssertEqual(now.x, was.x, accuracy: 1); XCTAssertEqual(now.y, was.y, accuracy: 1)
        }
    }

    /// Photos from before have nothing of this, and read as they did.
    func testOldRecipesStillRead() throws {
        var o = DevelopOptions(); o.cropShift = 0.4
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(o)) as? [String: Any])
        XCTAssertNil(json["crop"], "and older ones can still read it")
        XCTAssertNil(try JSONDecoder().decode(DevelopOptions.self, from: JSONSerialization.data(withJSONObject: json)).crop)
        o.crop = FreeCrop(x: 0.2, zoom: 1.5, tilt: 2, turns: 2)
        XCTAssertEqual(try JSONDecoder().decode(DevelopOptions.self, from: JSONEncoder().encode(o)).crop, o.crop)
    }

    @MainActor func testTheTiltWheel() {
        let wheel = DialWheel(); wheel.per = TiltDial.per; wheel.ends = -225...225
        var heard: [Double] = []
        wheel.arrived = { heard.append($0) }
        wheel.turn(to: 12)
        XCTAssertEqual(heard.last ?? 0, 2.4, accuracy: 0.001); wheel.stop()
        XCTAssertEqual(TiltDial.label(-2.4), "2.4°"); XCTAssertEqual(TiltDial.spoken(-2.4), "2.4 degrees anticlockwise"); XCTAssertEqual(TiltDial.spoken(0), "Not tilted")
    }

    // MARK: the new photo, larger than its slot

    @MainActor func testAFreshPhotoStaysClearOfTheShutter() {
        for screen in [375.0, 393, 430, 440] {
        for size in [tall, wide, CGSize(width: 1000, height: 1000), CGSize(width: 6500, height: 2400), CGSize(width: 2400, height: 6500)] {
            let f = FreshSize.fit(size, on: screen)
            XCTAssertLessThan(Space.edge + f.width, screen / 2 - ShutterButton.size / 2); XCTAssertLessThanOrEqual(f.height, 180)
            XCTAssertGreaterThanOrEqual(min(f.width, f.height), RollThumb.side)
        } }
        XCTAssertEqual(FreshSize.fit(CGSize(width: 2000, height: 3000), on: 430), CGSize(width: 120, height: 180))
        XCTAssertGreaterThan(FreshSize.stays, 2.6, "until the picture is up")
    }
}

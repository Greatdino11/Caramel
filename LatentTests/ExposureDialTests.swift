import CoreImage
import ImageIO
import XCTest
@testable import Latent

/// What the exposure dial says is what the photo gets: whichever camera is in use, and all the way through developing.
final class ExposureDialTests: XCTestCase {
    private final class Camera: ExposureShifting {
        let minExposureTargetBias: Float, maxExposureTargetBias: Float
        var shift: Float = 0
        init(_ range: ClosedRange<Float> = -8...8) { minExposureTargetBias = range.lowerBound; maxExposureTargetBias = range.upperBound }
        func shiftExposure(_ ev: Float) { shift = ev }
    }

    // MARK: the camera

    func testTheDialGoesAlongWhenTheCameraChanges() {
        let dial = ExposureKeeper(), back = Camera(), front = Camera()
        dial.camera = back
        dial.ev = 1
        XCTAssertEqual(back.shift, 1)
        dial.camera = front                             // flipped, dial still at +1
        XCTAssertEqual(front.shift, 1)
        dial.ev = 0                                     // turned back to 0 on the front …
        XCTAssertEqual(front.shift, 0)
        dial.camera = back                              // … so the back camera mustn't still be at +1
        XCTAssertEqual(back.shift, 0)
    }

    func testTheDialSurvivesACameraResetAndStaysWithinItsRange() {
        let dial = ExposureKeeper(), camera = Camera(-1.5...1.5)
        dial.ev = -1                                    // before there is a camera
        dial.camera = camera
        XCTAssertEqual(camera.shift, -1)
        camera.shift = 0                                // a new format put it back to 0
        dial.apply()
        XCTAssertEqual(camera.shift, -1)
        dial.ev = 2                                     // past what this camera can do: it would throw
        XCTAssertEqual(camera.shift, 1.5)
        dial.ev = .nan
        XCTAssertEqual(camera.shift, 1.5)
    }

    // MARK: the recipe

    func testTheRecipeNotesTheDialAndOldOnesHaveNone() throws {
        var o = DevelopOptions()
        o.setDial(-4.0 / 3, bySensor: true)
        XCTAssertEqual(o.exposure, 0)                   // the camera did it: not a second time in the darkroom
        XCTAssertEqual(try XCTUnwrap(DevelopOptions.tolerant(from: JSONEncoder().encode(o), defaults: DevelopOptions()).dial), -4.0 / 3, accuracy: 1e-9)
        o.setDial(0, bySensor: true)
        XCTAssertNil(o.dial)
        o.setDial(1, bySensor: false)                   // the simulator
        XCTAssertEqual(o.exposure, 1); XCTAssertNil(o.dial)
        XCTAssertNil(try DevelopOptions.tolerant(from: Data(#"{"exposure":0,"sceneReferred":true}"#.utf8), defaults: DevelopOptions()).dial)
    }

    // MARK: the print

    /// The test scene as the sensor records it with the exposure moved by `ev`.
    private func scene(_ ev: Double) -> CIImage {
        let s = SimulatedScene.capture
        let small = s.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 480 / max(s.extent.width, s.extent.height)])
        let e = small.extent.insetBy(dx: 2, dy: 2).integral
        return small.cropped(to: e).transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
    }

    /// Mean lightness (0…1, as seen).
    private func brightness(_ jpeg: Data) throws -> Double {
        let image = try XCTUnwrap(CIImage(data: jpeg))
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)]), toBitmap: &px, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return (0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])) / 255
    }

    private func shot(_ ev: Double, noted: Bool = true, on stock: FilmStock) async throws -> DevelopResult {
        var o = DevelopOptions(date: Date(timeIntervalSince1970: 1_790_000_000))
        o.sceneEV = 11; o.lightCast = [1, 1, 1]; o.flareAmount = 0
        if noted { o.setDial(ev, bySensor: true) }
        return try await Darkroom.shared.develop(CapturedFrame(source: .image(scene(ev), sceneReferred: true), metadata: [:]), stock: stock, options: o)
    }

    private func checkPrints(_ stock: FilmStock) async throws {
        let plain = try await brightness(shot(0, on: stock).jpeg)
        let up = try await shot(1, on: stock), down = try await shot(-1, on: stock)
        let (brighter, darker) = try (brightness(up.jpeg), brightness(down.jpeg))
        XCTAssertGreaterThan(brighter - plain, 0.06, "\(stock.id) at +1")
        XCTAssertGreaterThan(plain - darker, 0.06, "\(stock.id) at -1")
        // Not told about the dial, the lab evens most of it out: what used to happen.
        let evened = try await brightness(shot(-1, noted: false, on: stock).jpeg)
        XCTAssertLessThan(plain - evened, 0.6 * (plain - darker), stock.id)
        // Developed again later, the same photo.
        let again = try await Darkroom.shared.redevelop(negative: up.negative, metadata: [:], stock: stock, options: up.options)
        XCTAssertEqual(try brightness(again), brighter, accuracy: 0.02, "\(stock.id) again")
    }

    func testACurveFilmKeepsTheDial() async throws { try await checkPrints(.honey) }
    func testACameraProfileKeepsTheDial() async throws { try await checkPrints(.memory) }
    func testPhysicalGoldKeepsTheDial() async throws { try await checkPrints(.physicalGold) }

    func testTheSceneIsAsBrightWhateverTheDialSays() async throws {
        // 1/60 s at the dial's 0; at +1 the camera takes 1/30 s of the same scene, at -1 1/120 s.
        for ev in [0.0, 1, -1] {
            var o = DevelopOptions(); o.setDial(ev, bySensor: true)
            let exif: [String: Any] = [kCGImagePropertyExifExposureTime as String: pow(2, ev) / 60, kCGImagePropertyExifFNumber as String: 1.78,
                                       kCGImagePropertyExifISOSpeedRatings as String: [NSNumber(value: 100)]]
            let frame = CapturedFrame(source: .image(scene(ev), sceneReferred: true), metadata: [kCGImagePropertyExifDictionary as String: exif])
            let made = try await Darkroom.shared.develop(frame, stock: .honey, options: o)
            XCTAssertEqual(try XCTUnwrap(made.options.sceneEV), log2(1.78 * 1.78 * 60), accuracy: 0.01, "dial at \(ev)")
        }
    }

    func testAPrintMadeDarkerKeepsItsColours() {
        var c = PrintControls(); c.darker = 1
        XCTAssertTrue(c.changesPrint)
        for v in [0.0, 1] { XCTAssertEqual(c.apply(RGB(repeating: v)).y, v, accuracy: 1e-6) }                     // black and white stay
        let grey = c.apply(RGB(repeating: 0.3))
        XCTAssertEqual(grey.x, grey.y, accuracy: 1e-9); XCTAssertEqual(grey.y, grey.z, accuracy: 1e-9)
        XCTAssertEqual(LUT.srgbToLinear(grey.y) / LUT.srgbToLinear(0.3), 0.5, accuracy: 0.03)                      // a stop darker
        let lamp = RGB(0.8, 0.55, 0.25), dark = c.apply(lamp)
        func ratio(_ a: Double, _ b: Double) -> Double { LUT.srgbToLinear(a) / LUT.srgbToLinear(b) }
        XCTAssertEqual(ratio(dark.x, dark.y), ratio(lamp.x, lamp.y), accuracy: 1e-6)
        XCTAssertEqual(ratio(dark.z, dark.y), ratio(lamp.z, lamp.y), accuracy: 1e-6)
    }
}

import CoreImage
import XCTest
@testable import Latent

/// Every slider of a custom stock does its job on every film it can be based on, and a film nobody adjusted prints as it always did.
final class SliderTests: XCTestCase {
    private static let sky = RGB(0.98, 0.76, 0.42)          // a print's orange sunset
    private let scene = [RGB(repeating: 0.02), RGB(repeating: 0.18), RGB(repeating: 0.7), RGB(0.45, 0.16, 0.08), RGB(0.1, 0.22, 0.6), RGB(0.12, 0.25, 0.07)]

    private func custom(_ base: FilmStock, _ change: (inout CustomStock) -> Void = { _ in }) -> FilmStock {
        var c = CustomStock(); c.baseID = base.id; change(&c); return c.stock
    }

    /// What a film prints for a scene colour. Physical Gold's own colours come from its physics; its sliders act on the print.
    private func print(_ light: RGB, _ s: FilmStock) -> RGB {
        s.physical == nil ? LUT.transform(light, s.forRAW()) : s.controls.apply(LUT.transform(light, FilmStock.physicalGold.forRAW()))
    }
    private func chroma(_ c: RGB) -> Double { max(c.x, c.y, c.z) - min(c.x, c.y, c.z) }
    private func hue(_ c: RGB) -> Double {
        let lab = ProfileModel.oklab(RGB(LUT.srgbToLinear(c.x), LUT.srgbToLinear(c.y), LUT.srgbToLinear(c.z)))
        return atan2(lab.z, lab.y) * 180 / .pi
    }

    func testLightAndColourSlidersWorkOnEveryFilm() {
        let (dark, mid, light, red) = (scene[0], scene[1], scene[2], scene[3])
        for film in FilmStock.all {
            let name = film.id, plain = custom(film)
            func both(_ path: WritableKeyPath<CustomStock, Double>, _ measure: (FilmStock) -> Double) -> (Double, Double, Double) {
                (measure(custom(film) { $0[keyPath: path] = -1 }), measure(plain), measure(custom(film) { $0[keyPath: path] = 1 }))
            }
            func rises(_ v: (Double, Double, Double), by step: Double, _ what: String) {
                XCTAssertGreaterThan(v.1 - v.0, step, "\(name): \(what) down"); XCTAssertGreaterThan(v.2 - v.1, step, "\(name): \(what) up")
            }
            rises(both(\.brightness) { $0.exposureBias }, by: 0.5, "brightness")
            rises(both(\.contrast) { luma(self.print(light, $0)) - luma(self.print(dark, $0)) }, by: 0.03, "contrast")
            XCTAssertGreaterThan(luma(print(dark, custom(film) { $0.fade = 1 })) - luma(print(dark, plain)), 0.03, "\(name): fade")
            let warmth = both(\.warmth) { let p = self.print(mid, $0); return p.x - p.z }
            let tint = both(\.tint) { let p = self.print(mid, $0); return (p.x + p.z) / 2 - p.y }
            let colour = both(\.saturation) { self.chroma(self.print(red, $0)) }
            if film.isMonochrome {                                  // the editor turns these off
                XCTAssertEqual(warmth.0, warmth.2); XCTAssertEqual(tint.0, tint.2); XCTAssertEqual(colour.0, colour.2)
            } else {
                rises(warmth, by: 0.015, "warmth"); rises(tint, by: 0.003, "tint"); rises(colour, by: 0.03, "saturation")
            }
        }
    }
    private func luma(_ c: RGB) -> Double { LUT.luma(c) }

    func testTextureSlidersReachEveryFilm() {
        func amount(_ s: FilmStock, _ own: KeyPath<FilmStock, Double>, _ control: KeyPath<PrintControls, Double>) -> Double {
            s.physical == nil ? s[keyPath: own] : s.controls[keyPath: control]
        }
        for film in FilmStock.all {
            for (slider, own, control) in [(\CustomStock.grain, \FilmStock.grain, \PrintControls.grain), (\.halation, \.halation, \.halation)] {
                let v = [0.0, 1, 2].map { x in amount(custom(film) { $0[keyPath: slider] = x }, own, control) }
                XCTAssertEqual(v[0], 0, "\(film.id)"); XCTAssertGreaterThan(v[1], 0, "\(film.id)"); XCTAssertEqual(v[2], 2 * v[1], accuracy: 1e-9, "\(film.id)")
            }
            for (slider, own) in [(\CustomStock.glow, \FilmStock.bloom), (\.softness, \.softness), (\.vignette, \.vignette)] {
                XCTAssertGreaterThan(custom(film) { $0[keyPath: slider] = 1 }[keyPath: own], film[keyPath: own], "\(film.id)")
                if film[keyPath: own] > 0 { XCTAssertLessThan(custom(film) { $0[keyPath: slider] = -1 }[keyPath: own], film[keyPath: own], "\(film.id)") }
            }
        }
    }

    func testAnUnadjustedCustomFilmPrintsLikeItsBase() {
        for film in FilmStock.all {
            let s = custom(film)
            XCTAssertEqual(s.controls, PrintControls(), film.id); XCTAssertFalse(s.controls.changesPrint)
            for c in scene { XCTAssertEqual(LUT.transform(c, s), LUT.transform(c, film), film.id) }
        }
        for c in scene { XCTAssertEqual(PrintControls().apply(c), c) }
        XCTAssert(FilmStock.all.allSatisfy { $0.controls == PrintControls() }, "only custom stocks have adjustments")
    }

    /// Channel by channel, less contrast turned an orange sky pink and a near-black purple.
    func testContrastKeepsColoursAndBlacks() {
        for k in [0.6, 0.8, 1.2, 1.4] {
            let p = PrintControls(contrast: k)
            for c in [Self.sky, RGB(0.55, 0.72, 0.88), RGB(0.72, 0.2, 0.14), RGB(0.33, 0.4, 0.2)] {
                XCTAssertEqual(hue(p.apply(c)), hue(c), accuracy: 2, "contrast \(k), \(c)")
            }
            XCTAssertEqual(p.apply(.zero), .zero); XCTAssertEqual(p.apply(RGB(repeating: 1)).min(), 1, accuracy: 1e-3)
            XCTAssertLessThan(chroma(p.apply(RGB(0.05, 0.045, 0.05))), 0.012, "contrast \(k)")
            XCTAssertLessThan(chroma(p.apply(RGB(repeating: 0.5))), 1e-3)
        }
        // More colour keeps its hue too, even where the print can't show it all.
        XCTAssertEqual(hue(PrintControls(saturation: 1.6).apply(Self.sky)), hue(Self.sky), accuracy: 2)
    }

    func testSlidersAtTheirEndsStayPrintable() {
        for w in [-0.6, 0.6] { for t in [-0.5, 0.5] { for k in [0.6, 1.4] { for f in [0.0, 1] { for s in [0.4, 1.6] {
            let p = PrintControls(warmth: w, tint: t, contrast: k, fade: f, saturation: s)
            var last = -1.0
            for i in 0...16 {                                       // no value out of range, and greys never swap places
                let grey = p.apply(RGB(repeating: Double(i) / 16)), y = LUT.luma(grey)
                XCTAssert(grey.min() >= 0 && grey.max() <= 1 && y.isFinite); XCTAssertGreaterThan(y, last - 1e-6); last = y
            }
            for c in [RGB(1, 0, 0), RGB(0, 0, 1), RGB(1, 1, 0), RGB(0, 1, 1), RGB(0.02, 0, 0.01)] {
                let v = p.apply(c); XCTAssert(v.min() >= 0 && v.max() <= 1 && v.x.isFinite && v.y.isFinite && v.z.isFinite)
            }
        } } } } }
    }

    // MARK: Physical Gold's real prints

    /// A dim room with a small lamp, a grey ramp and three colours.
    private func negative() -> CIImage {
        let e = CGRect(x: 0, y: 0, width: 240, height: 160)
        func patch(_ c: RGB, _ r: CGRect) -> CIImage {
            CIImage(color: CIColor(red: c.x, green: c.y, blue: c.z, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)!).cropped(to: r)
        }
        var img = patch(RGB(repeating: 0.03), e)
        for i in 0..<6 { img = patch(RGB(repeating: 0.02 * pow(2, Double(i))), CGRect(x: 10 + i * 36, y: 10, width: 34, height: 40)).composited(over: img) }
        for (i, c) in scene[3...].enumerated() { img = patch(c, CGRect(x: 10 + i * 50, y: 60, width: 46, height: 40)).composited(over: img) }
        return patch(RGB(repeating: 16), CGRect(x: 190, y: 110, width: 9, height: 9)).composited(over: img)
    }

    private func gold(_ change: (inout CustomStock) -> Void = { _ in }, halation: Bool = true, stock: FilmStock? = nil) -> [Double] {
        var o = DevelopOptions(date: Date(timeIntervalSince1970: 7)); o.sceneReferred = true; o.halation = halation; o.flareAmount = 0; o.iso = 100
        let s = stock ?? custom(.physicalGold, change), img = negative(), ctx = CIContext(options: [.cacheIntermediates: false])
        let out = FilmPipeline.apply(stock: s, to: img, options: o, cube: LUT.build(.neutral, dimension: 9), context: ctx, labEV: 0, cubeDimension: 9)
        var px = [Float](repeating: 0, count: 240 * 160 * 4)
        ctx.render(out, toBitmap: &px, rowBytes: 240 * 16, bounds: CGRect(x: 0, y: 0, width: 240, height: 160), format: .RGBAf,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px.map(Double.init)
    }
    private func difference(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(a.count) }

    /// Slow in debug builds, so the plain print is made once for both tests.
    private static var plainGold: [Double]?
    private func plainGold() -> [Double] {
        if let made = Self.plainGold { return made }
        let made = gold(); Self.plainGold = made; return made
    }

    func testPhysicalGoldPrintsFollowItsSliders() {
        let plain = plainGold()
        func mean(_ px: [Double], _ channel: Int) -> Double { stride(from: channel, to: px.count, by: 4).reduce(0) { $0 + px[$1] } / Double(px.count / 4) }
        let warm = gold { $0.warmth = 1; $0.fade = 1; $0.saturation = -1 }
        XCTAssertGreaterThan(mean(warm, 0) - mean(warm, 2), 0.01, "warm")
        XCTAssertGreaterThan(warm.enumerated().filter { $0.offset % 4 != 3 }.map(\.element).min()!, 0.05, "faded: no deep black left")
        XCTAssertGreaterThan(difference(plain, warm), 0.02)
        XCTAssertGreaterThan(difference(plain, gold { $0.grain = 0 }), 0.0005, "grain")
    }

    func testHalationButtonAndSliderWorkOnPhysicalGold() {
        // The glow around the lamp is what grows and goes.
        func red(_ px: [Double]) -> Double {
            var s = 0.0; for y in 0..<160 { for x in 180..<210 { s += px[(y * 240 + x) * 4] } }; return s
        }
        let on = red(plainGold()), off = red(gold(halation: false)), double = red(gold { $0.halation = 2 })
        XCTAssertGreaterThan(on - off, 1); XCTAssertGreaterThan(double - on, 1)
    }
}

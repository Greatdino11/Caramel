import XCTest
@testable import Latent

/// The look drawer: its sliders, what it says isn't normal, putting it all back, and the print that keeps up with it.
@MainActor
final class LookTests: XCTestCase {
    // MARK: Sliders

    private func travel(_ value: Double, _ range: ClosedRange<Double> = 0...1, step: Double = 0.05, normal: Double? = nil, width: CGFloat = 200) -> SliderTravel {
        SliderTravel(value: value, range: range, step: step, normal: normal, width: width)
    }

    func testCapFollowsTheFingerAndTheValueGoesInSteps() {
        var t = travel(0.5)
        XCTAssertEqual(t.move(by: 3), .none)
        XCTAssertEqual(t.cap, 103); XCTAssertEqual(t.value, 0.5)            // not far enough for a step, but the cap is with the finger
        XCTAssertEqual(t.move(by: 6), .step)
        XCTAssertEqual(t.cap, 106); XCTAssertEqual(t.value, 0.55)
        // Fast or slow, it ends in the same place.
        var fast = travel(0.5); _ = fast.move(by: 47)
        for x in stride(from: 6.0, through: 47, by: 1) { _ = t.move(by: x) }
        XCTAssertEqual(t.value, fast.value); XCTAssertEqual(t.value, 0.75)
    }

    func testEndsStopOnceAndGiveALittle() {
        var t = travel(0.5)
        var feels: [SliderTravel.Feel] = []
        for x in stride(from: 0.0, through: 300, by: 5) { feels.append(t.move(by: x)) }
        XCTAssertEqual(feels.filter { $0 == .end }.count, 1)
        XCTAssertEqual(t.value, 1); XCTAssertGreaterThan(t.cap, 200); XCTAssertLessThan(t.cap, 211)
        XCTAssertNotEqual(t.move(by: 60), .end)                             // away from it…
        XCTAssertEqual(t.move(by: 200), .end)                               // …and back: another arrival
        XCTAssertEqual(t.move(by: -400), .end); XCTAssertEqual(t.value, 0); XCTAssertLessThan(t.cap, 0)
    }

    func testNormalValueIsFeltAndExact() {
        var t = travel(0.3, 0...1.5, step: 0.1, normal: 0.6, width: 300)
        XCTAssertEqual(t.move(by: 60), .normal); XCTAssertEqual(t.value, 0.6)
        XCTAssertEqual(t.move(by: 80), .step)                               // leaving it is a plain step, either way
        XCTAssertEqual(t.move(by: 60), .normal); XCTAssertEqual(t.move(by: 40), .step)
        XCTAssertEqual(t.move(by: 200), .normal)                            // passed in one go
        // Not on a step at all, and on a slider without steps.
        XCTAssertEqual(SliderTravel.snapped(0.52, range: 0...1, step: 0.25, normal: 0.55), 0.55)
        XCTAssertEqual(SliderTravel.snapped(0.01, range: -1...1, step: 0, normal: 0), 0)
        XCTAssertEqual(SliderTravel.snapped(0.2, range: -1...1, step: 0, normal: 0), 0.2)
        XCTAssertEqual(SliderTravel.snapped(1, range: 0...1, step: 0.3, normal: nil), 0.9, accuracy: 1e-9)
    }

    func testClicksDontRunTogether() {
        var t = travel(0, step: 0.01), clicks = 0
        for x in stride(from: 0.0, to: 200, by: 1) where t.move(by: x) == .step { clicks += 1 }
        XCTAssertGreaterThan(clicks, 20); XCTAssertLessThanOrEqual(clicks, 40)
    }

    // MARK: What's switched on

    func testWhatChangesHowAPhotoIsTakenIsOnTheViewfinder() {
        XCTAssert(LookSettings.plain.said.isEmpty)
        var s = LookSettings(); s.grain = 2; s.flare = 1
        XCTAssert(s.said.isEmpty, "taste isn't a state")
        s.timer = 10; s.flash = .auto; s.raw = .zero
        XCTAssertEqual(s.said.map(\.words), ["10 s", "Auto flash", "Zero"])
        s.mode = .pano
        XCTAssertEqual(s.said.map(\.words), ["Panorama", "10 s", "Zero"], "a panorama doesn't flash")
        XCTAssertEqual(LookSettings.spoken(.timer, "10 s"), "Self-timer, 10 seconds")
    }

    func testResetLeavesThePhotoSizeAndARunningPanoramaAlone() {
        var s = LookSettings(); s.mode = .pano; s.raw = .zero; s.grain = 2; s.flare = 1; s.timer = 3; s.flash = .on
        var after = LookSettings.plain; after.raw = .zero
        XCTAssertEqual(s.reset(keepingCamera: false), after)
        after.mode = .pano; after.timer = 3; after.flash = .on
        XCTAssertEqual(s.reset(keepingCamera: true), after)
    }

    private func app() -> (AppModel, () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/Roll")
        let model = AppModel(roll: RollStore(folder: folder)), kept = LookSettings(model)
        return (model, { kept.set(model); try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) })
    }

    func testUndoingAResetBringsEverythingBack() {
        let (model, tidy) = app(); defer { tidy() }
        var s = LookSettings()
        s.grain = 0.25; s.flare = 1; s.timer = 10; s.flash = .on; s.raw = .full; s.mode = .pano
        s.set(model)
        XCTAssertEqual(LookSettings(model), s)
        s.reset(keepingCamera: false).set(model)
        XCTAssertEqual(LookSettings(model).grain, 1.5); XCTAssertEqual(LookSettings(model).mode, .photo); XCTAssertEqual(LookSettings(model).raw, .full)
        s.set(model)
        XCTAssertEqual(LookSettings(model), s)
    }

    func testATagTurnsOffWhatItNames() {
        let (model, tidy) = app(); defer { tidy() }
        var s = LookSettings(); s.timer = 10; s.flash = .on; s.raw = .zero; s.mode = .pano
        s.set(model)
        XCTAssertTrue(model.prefs.panoMode); XCTAssertTrue(model.prefs.zeroProcess)
        for setting in [LookSetting.mode, .timer, .flash, .raw] {
            LookSettings.turnOff(setting, model)
            XCTAssertFalse(LookSettings(model).said.contains { $0.setting == setting }, "\(setting)")
        }
        XCTAssert(LookSettings(model).said.isEmpty)
        XCTAssertFalse(model.prefs.panoMode); XCTAssertFalse(model.prefs.zeroProcess); XCTAssertEqual(model.timerSeconds, 0); XCTAssertEqual(model.flash, .off)
    }

    /// The camera has no switch for these any more, so one that was left on mustn't stay on.
    func testNothingIsStuckOnFromTheOldDrawer() {
        let d = UserDefaults.standard, keys = ["halation", "dateStamp", "frame", "lightLeak", "dust", "expired", "scanner"]
        let was = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, was) { d.set(v, forKey: k) } }
        d.set(false, forKey: "halation"); d.set(true, forKey: "dateStamp"); d.set("white", forKey: "frame"); d.set(1.0, forKey: "lightLeak")
        d.set(true, forKey: "dust"); d.set(0.5, forKey: "expired"); d.set("noritsu", forKey: "scanner")
        let p = Preferences()
        XCTAssertTrue(p.halation); XCTAssertFalse(p.dateStamp); XCTAssertEqual(p.frameStyle, .none); XCTAssertEqual(p.lightLeak, 0)
        XCTAssertFalse(p.dust); XCTAssertEqual(p.expired, 0); XCTAssertNil(p.scanner)
    }

    // MARK: The print

    private func job(_ grain: Double, border: FrameStyle = .none) -> LookPrint.Job {
        var o = DevelopOptions(); o.grainAmount = grain; o.frame = border
        return .init(photo: nil, film: .honey, options: o)
    }

    func testOnlyTheNewestIsPrinted() async throws {
        var printed: [Double] = [], plains = 0
        let live = LookPrint { job, plain in
            if plain { plains += 1 } else { printed.append(job.options.grainAmount) }
            try await Task.sleep(for: .milliseconds(20))
            return UIImage()
        }
        for g in 1...9 { live.show(job(Double(g))); if g == 1 { await Task.yield(); await Task.yield() } }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(printed, [1, 9]); XCTAssertNotNil(live.image)
        XCTAssertEqual(plains, 1); XCTAssertNotNil(live.plain)
        live.show(job(3)); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(plains, 1, "the plain print doesn't depend on the grain")
        live.show(job(3, border: .white)); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(plains, 2)
    }

    func testAPrintThatFailsDoesntStopTheNext() async throws {
        let live = LookPrint { job, _ in if job.options.grainAmount == 1 { throw DarkroomError.decode }; return UIImage() }
        live.show(job(1)); try await Task.sleep(for: .milliseconds(100))
        XCTAssert(live.failed); XCTAssertNil(live.image)
        live.show(job(2)); try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(live.failed); XCTAssertNotNil(live.image)
    }

    /// The settings are the camera's; the light, the crop and the date are the photo's.
    func testPrintTakesSettingsFromTheCameraAndTheRestFromThePhoto() {
        var now = DevelopOptions(aspect: .r3x2, grainAmount: 2, flareAmount: 0, dateStamp: true, frame: .film)
        now.expired = 0.4; now.lightLeak = 1; now.scanner = .frontier; now.dust = true; now.strength = 0.5; now.dial = 1; now.exposure = 1
        var photo = DevelopOptions(aspect: .r3x2, grainAmount: 0, date: Date(timeIntervalSince1970: 5))
        photo.sceneReferred = true; photo.negativeFormat = 2; photo.lightCast = [1, 1, 0.5]; photo.iso = 800; photo.cropShift = 0.3; photo.dial = -1; photo.expired = 1; photo.scanner = .noritsu
        let o = LookPrint.options(now, for: photo, film: .physicalGold)
        XCTAssertEqual(o.grainAmount, 2); XCTAssertEqual(o.expired, 0.4); XCTAssertEqual(o.scanner, .frontier); XCTAssertEqual(o.lightLeak, 1)
        XCTAssertEqual(o.dust, true); XCTAssertEqual(o.strength, 0.5); XCTAssert(o.dateStamp); XCTAssertEqual(o.frame, .film)
        XCTAssertEqual(o.date, photo.date); XCTAssert(o.sceneReferred); XCTAssertEqual(o.negativeFormat, 2); XCTAssertEqual(o.lightCast, [1, 1, 0.5])
        XCTAssertEqual(o.iso, 800); XCTAssertEqual(o.cropShift, 0.3); XCTAssertEqual(o.dial, -1); XCTAssertEqual(o.exposure, 0)
        now.aspect = .r1x1
        XCTAssertNil(LookPrint.options(now, for: photo, film: .honey).cropShift, "a crop belongs to its shape")
        photo.aspect = nil
        XCTAssertNil(LookPrint.options(now, for: photo, film: .honey).aspect, "a panorama stays whole")
    }

    /// Strength, dust, date and border all reach the small print.
    func testSmallPrintShowsEverySetting() async throws {
        let scene = try await Darkroom.shared.sampleScene(negative: nil, format: nil, maxPixel: 320)
        func print(_ change: (inout DevelopOptions) -> Void = { _ in }) async throws -> (CGSize, [UInt8]) {
            var o = DevelopOptions(aspect: .r3x2, grainAmount: 0, flareAmount: 0, date: Date(timeIntervalSince1970: 1_700_000_000)); change(&o)
            let cg = try await Darkroom.shared.quickPrint(scene, stock: .honey, options: o)
            var px = [UInt8](repeating: 0, count: 60 * 90 * 4)
            px.withUnsafeMutableBytes { p in
                let c = CGContext(data: p.baseAddress, width: 60, height: 90, bitsPerComponent: 8, bytesPerRow: 240, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                c?.draw(cg, in: CGRect(x: 0, y: 0, width: 60, height: 90))
            }
            return (CGSize(width: cg.width, height: cg.height), px)
        }
        let plain = try await print()
        for (name, change) in [("strength", { $0.strength = 0.2 }), ("dust", { $0.dust = true }), ("date", { $0.dateStamp = true }), ("expired", { $0.expired = 1 }),
                               ("leak", { $0.lightLeak = 1 }), ("scanner", { $0.scanner = .noritsu })] as [(String, (inout DevelopOptions) -> Void)] {
            let other = try await print(change)
            XCTAssertEqual(other.0, plain.0); XCTAssertNotEqual(other.1, plain.1, name)
        }
        let bordered = try await print { $0.frame = .white }
        XCTAssertGreaterThan(bordered.0.width, plain.0.width)
    }

    func testLabelsAreReadableAloud() {
        XCTAssertEqual(LookLabels.spoken("48MP"), "48 megapixels")
        XCTAssertEqual(LookLabels.spoken("35mm"), "35 mm"); XCTAssertEqual(LookLabels.spoken("White border"), "White Border")
        XCTAssertEqual(LookLabels.spoken("Expired 40%"), "Expired 40%"); XCTAssertEqual(LookLabels.spoken("10 s"), "10 seconds")
    }
}

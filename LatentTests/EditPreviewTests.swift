import CoreImage
import XCTest
@testable import Latent

/// The quick picture shown while a tool is used: always the newest, never another photo's, and what the photo will be once it's developed.
@MainActor
final class EditPreviewTests: XCTestCase {
    private var dir: URL!
    private let a = "1800000000100", b = "1800000000200"

    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir); QuickRoom.letGo() }

    private func openApp() -> AppModel {
        let door = PhotosDoor(isRefused: { false }, authorize: {}, add: { _, _, _, _, _, _ in throw CancellationError() },
                              exists: { _ in true }, update: { _ in ([], []) }, delete: { _ in [] }, cloudNames: { _ in [:] }, find: { _ in [:] })
        return AppModel(roll: RollStore(folder: dir.appendingPathComponent("Roll")), photos: door)
    }
    private func shoot(_ app: AppModel, _ base: String, on stock: FilmStock = .honey, own: CustomStock? = nil) async throws -> RollItem {
        var o = DevelopOptions(); o.grainAmount = 0; o.flareAmount = 0; o.customStock = own; o.date = Date(timeIntervalSince1970: Double(base)! / 1000)
        let scene = SimulatedScene.capture.transformed(by: CGAffineTransform(scaleX: 0.12, y: 0.12))
        let made = try await Darkroom.shared.develop(CapturedFrame(source: .image(scene, sceneReferred: false), metadata: [:]), stock: stock, options: o)
        return try app.roll.add(made, stock: stock, base: base)
    }
    private func fake(_ app: AppModel, _ base: String) throws -> RollItem {
        try app.roll.add(DevelopResult(jpeg: Data([1]), negative: Data([2]), options: DevelopOptions(date: Date(timeIntervalSince1970: Double(base)! / 1000)), depth: nil), stock: .honey, base: base)
    }

    // MARK: which one is shown

    /// Stands in for the darkroom: every picture waits until the test lets it out.
    @MainActor private final class Tray {
        var asked: [Double] = [], out: [CheckedContinuation<UIImage, Never>] = []
        lazy var preview = EditPreview { p in
            self.asked.append(p.edit.push)
            return await withCheckedContinuation { self.out.append($0) }
        }
        func finish() async {
            for _ in 0..<1000 where out.isEmpty { await Task.yield() }
            guard !out.isEmpty else { return XCTFail("nothing was being made") }
            out.removeFirst().resume(returning: UIImage())
            for _ in 0..<20 { await Task.yield() }
        }
        func show(_ push: Double, _ item: RollItem) {
            var e = FrameEdit(stockID: item.stockID, recipe: DevelopOptions(), blur: 0.6); e.push = push
            preview.show(e, of: item, recipe: DevelopOptions(), stock: .honey)
        }
    }

    func testOnlyTheNewestWaits() async throws {
        let app = openApp(), item = try fake(app, a), tray = Tray()
        tray.show(0.1, item)
        for _ in 0..<20 { await Task.yield() }
        for push in [0.2, 0.3, 0.4, 0.5] { tray.show(push, item) }              // the finger went on meanwhile
        await tray.finish()
        XCTAssertEqual(tray.preview.edit?.push, 0.1, "what's ready shows, so the picture moves with the finger")
        await tray.finish()
        XCTAssertEqual(tray.asked, [0.1, 0.5], "the ones between are skipped")
        XCTAssertEqual(tray.preview.edit?.push, 0.5); XCTAssertEqual(tray.preview.frame, a)
    }

    func testAnotherPhotosPictureIsNeverShown() async throws {
        let app = openApp(), one = try fake(app, a), two = try fake(app, b), tray = Tray()
        tray.show(1, one)
        for _ in 0..<20 { await Task.yield() }
        tray.show(2, two)                                                       // swiped on while it was being made
        await tray.finish()
        XCTAssertNil(tray.preview.image); XCTAssertNil(tray.preview.frame)
        await tray.finish()
        XCTAssertEqual(tray.preview.frame, b)
        // put away: what was still on its way doesn't come up any more, and the next one does
        tray.show(1, two)
        for _ in 0..<20 { await Task.yield() }
        tray.preview.clear()
        await tray.finish()
        XCTAssertNil(tray.preview.image)
        tray.show(-1, two)
        await tray.finish()
        XCTAssertEqual(tray.preview.edit?.push, -1)
    }

    // MARK: what it shows

    private func settings(_ o: DevelopOptions) throws -> String {
        var o = o; o.customStock = nil                                          // the frame's own copy of a film doesn't change its print
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return String(decoding: try e.encode(o), as: UTF8.self)
    }
    private func colours(_ cg: CGImage) -> [Double] {
        let w = 24, h = 32, i = CIImage(cgImage: cg)                            // not Core Graphics: it shrinks a JPEG differently
        let small = i.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 1, y: CGFloat(h) / CGFloat(w) * i.extent.width / i.extent.height))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(w) / i.extent.width])
        var px = [UInt8](repeating: 0, count: w * h * 4)
        CIContext().render(small, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return stride(from: 0, to: px.count, by: 4).flatMap { px[$0..<$0 + 3].map(Double.init) }
    }
    private func difference(_ a: CGImage, _ b: CGImage) -> Double { zip(colours(a), colours(b)).map { abs($0 - $1) }.reduce(0, +) / Double(24 * 32 * 3) }

    /// It's made with exactly the settings the photo is then developed with, and looks the same: crop, border, date and all.
    func testItIsWhatTheChangeWillDevelop() async throws {
        let app = openApp(), item = try await shoot(app, a), recipe = app.roll.recipe(for: item), start = app.latestEdit(for: item)
        let before = try XCTUnwrap(UIImage(contentsOfFile: item.url.path)?.cgImage)
        var e = start
        e.stockID = "coast"; e.strength = 0.7; e.push = 1; e.aspect = .r16x9; e.cropShift = 0.6; e.border = .white; e.dateStamp = true
        e.leak = 1; e.dust = true; e.expired = 0.5; e.scanner = .frontier; e.crisp = true; e.halation = false
        let quick = QuickPrint(e, of: item, recipe: recipe, stock: try XCTUnwrap(e.film(for: item, recipe: recipe)))
        XCTAssertEqual(quick.stock.id, "coast")
        let picture = try await QuickRoom.print(quick)

        _ = await app.edit(a, to: e).task.value
        let after = try XCTUnwrap(app.roll.item(id: a)), print = try XCTUnwrap(UIImage(contentsOfFile: after.url.path)?.cgImage)
        XCTAssertEqual(try settings(quick.options), try settings(app.roll.recipe(for: after)))
        let shape = { (i: CGImage) in Double(i.width) / Double(i.height) }
        XCTAssertEqual(shape(try XCTUnwrap(picture.cgImage)), shape(print), accuracy: 0.01)
        XCTAssertLessThan(difference(try XCTUnwrap(picture.cgImage), print), 1)
        XCTAssertGreaterThan(difference(before, print), 12, "or the test above says nothing")
    }

    // MARK: the user's own film, changed since

    /// Films can't be made any more: a photo on one keeps its look through any other change, even if the phone has since lost the film.
    func testAPhotoOnAFilmTheUserMadeKeepsIt() async throws {
        let app = openApp(), films = app.prefs.customStocks
        defer { app.prefs.customStocks = films }
        var own = CustomStock(); own.name = "Mine"
        app.prefs.save(own)
        let item = try await shoot(app, a, on: own.stock, own: own), old = own
        own.brightness = 1; own.saturation = -1
        for later in [[own], []] {                                              // changed since, then gone
            app.prefs.customStocks = later
            var e = app.latestEdit(for: item); e.dust.toggle()
            XCTAssertEqual(e.film(for: item, recipe: app.roll.recipe(for: item))?.exposureBias, old.stock.exposureBias)
            let changed = await app.edit(a, to: e).task.value
            XCTAssertTrue(changed)
            XCTAssertEqual(app.roll.recipe(for: try XCTUnwrap(app.roll.item(id: a))).customStock, old)
        }
    }

    /// Changes an older version of the app left behind are still read.
    func testKeptChangesFromBeforeStillOpen() throws {
        let edit = FrameEdit(stockID: "coast", recipe: DevelopOptions(), blur: 0.6)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(edit)) as? [String: Any])
        json["newer"] = ["name": "Mine"]                                        // a setting there isn't any more
        XCTAssertEqual(try JSONDecoder().decode(FrameEdit.self, from: JSONSerialization.data(withJSONObject: json)), edit)
    }

    // MARK: putting a tool back

    func testAToolIsPutBackByItself() {
        var o = DevelopOptions(); o.aspect = .r3x2; o.grainAmount = 0.3
        let first = FrameEdit(stockID: "honey", recipe: o, blur: 0.6)
        var e = first
        XCTAssertTrue(DevelopTool.allCases.allSatisfy { !e.changed($0, since: first) })
        e.push = 0.1 + 0.2; e.stockID = "coast"; e.aspect = .r1x1; e.leak = 1; e.scanner = .noritsu; e.crisp = true; e.lens = .swirl
        for tool in DevelopTool.allCases {
            XCTAssertTrue(e.changed(tool, since: first), tool.rawValue)
            let back = e.taking(tool, from: first)
            XCTAssertFalse(back.changed(tool, since: first), tool.rawValue)
            for other in DevelopTool.allCases where other != tool { XCTAssertTrue(back.changed(other, since: first), "\(tool.rawValue) also put back \(other.rawValue)") }
        }
        XCTAssertEqual(DevelopTool.allCases.reduce(e) { $0.taking($1, from: first) }, first, "every setting belongs to a tool")
        // what makes no difference to the print isn't a change
        var same = first; same.blur = 0.2; same.focus = 0.1; same.grain = 0.1 + 0.2
        XCTAssertTrue(same.prints(like: first))
    }

    // MARK: the crop, on the photo

    func testTheFrameLiesWhereThePrintIs() async throws {
        let app = openApp(), item = try await shoot(app, a), recipe = app.roll.recipe(for: item), size = CGSize(width: 363, height: 484)
        let area = CGSize(width: 430, height: 560)
        for border in FrameStyle.allCases { for aspect in [AspectRatio.r3x2, .pano, .r1x1, nil] {
            var e = app.latestEdit(for: item); e.border = border; e.aspect = aspect
            let plan = CropPlan(in: area, negative: size, aspect: aspect, shift: 0, border: border)
            let print = try await QuickRoom.print(QuickPrint(e, of: item, recipe: recipe, stock: .honey))
            XCTAssertEqual(plan.print.width / plan.print.height, print.size.width / print.size.height, accuracy: 0.02, "\(border) \(aspect?.label ?? "full")")
            XCTAssertTrue(plan.print.insetBy(dx: -0.01, dy: -0.01).contains(plan.window))
            XCTAssertTrue(plan.photo.insetBy(dx: -0.5, dy: -0.5).contains(plan.window))
        } }
    }

    func testSlidingTheCrop() {
        let area = CGSize(width: 430, height: 560), tall = CGSize(width: 3024, height: 4032), wide = CGSize(width: 4032, height: 3024)
        XCTAssertNil(CropPlan(in: area, negative: tall, aspect: nil, shift: 0, border: .none).axis)
        XCTAssertNil(CropPlan(in: area, negative: tall, aspect: .r4x3, shift: 0, border: .none).axis)
        for (negative, axis) in [(tall, FilmPipeline.SlideAxis.horizontal), (wide, .vertical)] {
            let plan = CropPlan(in: area, negative: negative, aspect: .r3x2, shift: 0, border: .none)
            XCTAssertEqual(plan.axis, axis)
            for shift in [-1, -0.4, 0, 0.7, 1.0] {
                // Where a finger puts the photo is where that crop then lies.
                let there = CropPlan(in: area, negative: negative, aspect: .r3x2, shift: shift, border: .none), slid = plan.slid(to: plan.offset(shift))
                XCTAssertEqual(slid.photo.minX, there.photo.minX, accuracy: 0.2); XCTAssertEqual(slid.photo.minY, there.photo.minY, accuracy: 0.2)
                XCTAssertEqual(plan.shift(plan.offset(shift)), shift, accuracy: 1e-9)
            }
            XCTAssertEqual(plan.follow(plan.room / 2), plan.room / 2, "with the finger")
            XCTAssertEqual(plan.follow(3), 0, "it catches in the middle")
            let past = plan.follow(plan.room + 100)
            XCTAssertGreaterThan(past, plan.room); XCTAssertLessThan(past, plan.room + 60)
            XCTAssertEqual(plan.land(past, velocity: 0), plan.room, "and comes back from past the end")
            XCTAssertEqual(plan.land(plan.room / 2, velocity: 3000), plan.room, "thrown, it goes on")
            XCTAssertEqual(plan.land(-plan.room / 2, velocity: 0), -plan.room / 2)
        }
        // Photo slid to the right: the frame shows more of its left. Slid down: more of its top (+1, as `cropShift` says).
        XCTAssertEqual(CropPlan(in: area, negative: tall, aspect: .r3x2, shift: 0, border: .none).shift(1000), -1)
        XCTAssertEqual(CropPlan(in: area, negative: wide, aspect: .r3x2, shift: 0, border: .none).shift(1000), 1)
        XCTAssertEqual(CropOverlay.place(1, .vertical), "At the top"); XCTAssertEqual(CropOverlay.place(-0.3, .horizontal), "30% towards the left")
    }

    func testLightInWords() {
        XCTAssertEqual(LightTool.title(0), "As shot"); XCTAssertEqual(LightTool.title(1), "Brighter +1"); XCTAssertEqual(LightTool.title(-2.0 / 3), "Darker −⅔")
        XCTAssertEqual(LightTool.note(4.0 / 3), "Pushed 1\u{200A}⅓ stops"); XCTAssertEqual(LightTool.note(-1), "Pulled 1 stop")
    }
}

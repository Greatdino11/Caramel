import CoreImage
import XCTest
@testable import Latent

/// The camera has five films. The others stay for the photos taken on them, which keep their look.
@MainActor
final class FilmPickerTests: XCTestCase {
    private static let keys = ["selectedStock", "customStocks", "stockOrder", "hidden", "notInRandom", "favourites", "stockStrength"]
    private var saved: [String: Any] = [:]

    override func setUp() async throws {
        saved = UserDefaults.standard.dictionaryWithValues(forKeys: Self.keys).filter { !($0.value is NSNull) }
        Self.keys.forEach(UserDefaults.standard.removeObject)
    }
    override func tearDown() async throws {
        for key in Self.keys { UserDefaults.standard.set(saved[key], forKey: key) }
        _ = Preferences()                                                       // the films they made are known again
    }

    // MARK: which films there are

    func testTheCameraHasFiveFilms() {
        XCTAssertEqual(FilmStock.camera.map(\.displayName), ["Gold 200", "Memory 400", "Pine 400", "Clear 100", "Press 400"])
        XCTAssertEqual(FilmStock.camera.first?.id, "gold-physical")             // the id photos have on disk never changes
        XCTAssertEqual(Set(FilmStock.all.map(\.displayName)).count, FilmStock.all.count, "two films with one name")
    }

    /// Photos on disk name their film by its id: one that can't be found has no look any more.
    func testEveryFilmThereHasBeenIsStillKnown() {
        for id in ["honey", "coast", "valley", "pine", "dusk", "twilight", "night", "reel", "sunny", "cross", "bypass", "clear", "gold", "gold-physical", "street", "memory",
                   "portrait", "vivid", "verde", "mint", "slide", "peach", "cream", "silver", "umber", "noir", "press"] {
            XCTAssertEqual(FilmStock.with(id: id)?.id, id)
        }
    }

    func testWhatWasSetBeforeIsCarriedOver() {
        let d = UserDefaults.standard
        XCTAssertEqual(Preferences().film.id, "gold-physical")                  // someone new
        for (before, now) in [("memory", "memory"), ("press", "press"), ("gold-physical", "gold-physical"),
                              ("random", "gold-physical"), ("honey", "gold-physical"), ("gold", "gold-physical"), ("custom-gone", "gold-physical")] {
            d.set(before, forKey: "selectedStock")
            XCTAssertEqual(Preferences().selectedStockID, now, before); XCTAssertEqual(Preferences().film.id, now, before)
        }
        // Hidden, weaker, or in another order: there's nowhere to change that now, so it mustn't last.
        d.set(["pine", "clear"], forKey: "hidden"); d.set(["memory": 0.3], forKey: "stockStrength"); d.set("memory", forKey: "selectedStock")
        let app = AppModel()
        XCTAssertEqual(app.currentOptions(for: app.prefs.film).strength, 1)
        app.prefs.selectedStockID = "pine"
        XCTAssertEqual(Preferences().film.id, "pine")
    }

    func testAPhotoCanGoBackToTheFilmItWasOn() {
        XCTAssertEqual(FilmStock.choices(also: []), FilmStock.camera)
        XCTAssertEqual(FilmStock.choices(also: ["memory", "press"]), FilmStock.camera)          // no film twice
        XCTAssertEqual(FilmStock.choices(also: ["honey", "slide", "honey", "deleted"]).map(\.id), ["honey", "slide"] + FilmStock.camera.map(\.id))
        // One the user made, while the app could do that.
        let p = Preferences(), own = CustomStock(name: "Mine", baseID: "coast")
        p.save(own)
        _ = Preferences()                                                       // the next launch
        XCTAssertEqual(FilmStock.choices(also: [own.id]).first?.name, "Mine")
    }

    /// All five side by side on every iPhone, until the type is made larger.
    func testTheFilmsFitOnTheScreen() {
        for width in [375.0, 390, 393, 402, 430, 440] {
            let box = StockStrip.box(in: width, type: 1)
            XCTAssertLessThanOrEqual(box * 5 + 16, width); XCTAssertGreaterThanOrEqual(box, 70)
        }
        XCTAssertGreaterThan(StockStrip.box(in: 393, type: 1.25), 80)
    }

    func testEveryFilmIsInOneFamilyAndSaysWhatItDoes() {
        let placed = FilmFamily.allCases.flatMap(\.films)
        XCTAssertEqual(placed.sorted(), FilmStock.all.map(\.id).sorted())       // none forgotten, none twice, none that doesn't exist
        for film in FilmStock.all { XCTAssertGreaterThan(film.blurb.count, 20, film.name) }
        for film in FilmStock.all { XCTAssertEqual(FilmFamily.mono.films.contains(film.id), film.isMonochrome, film.name) }
        XCTAssertEqual(Set(FilmStock.camera.map { FilmFace.of($0).mark }.map(String.init(describing:))).count, 5)      // each has a mark of its own
    }

    // MARK: its picture

    private func colours(_ cg: CGImage, side: Int = 24) -> [Double] {
        let i = CIImage(cgImage: cg)
        let small = i.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(side) / i.extent.width])
        var px = [UInt8](repeating: 0, count: side * side * 4)
        CIContext().render(small, toBitmap: &px, rowBytes: side * 4, bounds: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return stride(from: 0, to: px.count, by: 4).flatMap { px[$0..<$0 + 3].map(Double.init) }
    }
    private func difference(_ a: CGImage, _ b: CGImage) -> Double {
        let (a, b) = (colours(a), colours(b)); return zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
    }

    /// The picture is the photo you'd get, for each kind of film.
    func testAPictureLooksLikeThePhoto() async throws {
        let scene = try await Darkroom.shared.sampleScene(negative: nil, format: nil)
        XCTAssertLessThanOrEqual(max(scene.extent.width, scene.extent.height), 1281)
        var pictures: [String: CGImage] = [:]
        for id in ["honey", "memory", "press", "gold-physical"] {
            let film = try XCTUnwrap(FilmStock.with(id: id)), options = Darkroom.sampleOptions(nil, film: film, strength: 1)
            let picture = try await Darkroom.shared.sample(scene, options: options, stock: film)
            XCTAssertEqual(picture.width, picture.height); XCTAssertLessThanOrEqual(picture.width, 600)
            let photo = try await Darkroom.shared.develop(CapturedFrame(source: .image(SimulatedScene.capture, sceneReferred: false), metadata: [:]),
                                                          stock: film, options: options).jpeg
            let full = try XCTUnwrap(CGImageSourceCreateWithData(photo as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertLessThan(difference(picture, full), 5, id)
            pictures[id] = picture
        }
        XCTAssertGreaterThan(difference(try XCTUnwrap(pictures["honey"]), try XCTUnwrap(pictures["memory"])), 8)       // and films can be told apart
    }

    func testAPictureUsesThePhotosSettingsButNotWhatHidesTheFilm() throws {
        var r = DevelopOptions()
        r.pushPull = 1; r.dial = -1; r.sceneEV = 9; r.grainAmount = 1; r.strength = 0.4; r.aspect = .pano; r.cropShift = 0.3; r.lightLeak = 1; r.expired = 1
        let honey = Darkroom.sampleOptions(r, film: .honey, strength: 0.8), gold = Darkroom.sampleOptions(r, film: .physicalGold, strength: 1)
        XCTAssertEqual(honey.pushPull, 1); XCTAssertEqual(honey.dial, -1); XCTAssertEqual(honey.sceneEV, 9)
        XCTAssertEqual(honey.strength, 0.8)                                     // what choosing it would give, not what the last film had
        XCTAssertNil(honey.lightLeak); XCTAssertNil(honey.expired); XCTAssertNil(honey.cropShift); XCTAssertEqual(honey.aspect, .r1x1)
        XCTAssertLessThan(honey.grainAmount, 1); XCTAssertEqual(gold.grainAmount, 1)
    }

    /// Pictures of one photo never end up under another.
    func testPicturesBelongToThePhotoShown() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func photo(_ base: String, _ colour: CIColor) throws -> RollItem {
            let item = RollItem(base: base, stockID: "honey", date: .now, folder: dir)
            let image = CIImage(color: colour).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200))
            try CIContext().writePNGRepresentation(of: image, to: item.negativeURL, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return item
        }
        let red = try photo("\(UUID())", CIColor(red: 0.8, green: 0.1, blue: 0.1)), blue = try photo("\(UUID())", CIColor(red: 0.1, green: 0.1, blue: 0.8))
        var recipe = DevelopOptions(); recipe.sceneReferred = false; recipe.negativeFormat = nil
        let samples = FilmSamples()
        func warm(_ id: String) throws -> Bool { let c = colours(try XCTUnwrap(samples.pictures[id]?.cgImage), side: 1); return c[0] > c[2] }
        await samples.print(.honey, on: red, recipe: recipe, strength: 1)
        await samples.print(.coast, on: red, recipe: recipe, strength: 1)
        XCTAssertTrue(try warm("honey")); XCTAssertTrue(try warm("coast"))
        // Still being made when the photo changes. A plain task, as in the picker: `async let` might not have begun by then.
        let begun = expectation(description: "begun")
        let late = Task { begun.fulfill(); await samples.print(.pine, on: red, recipe: recipe, strength: 1) }
        await fulfillment(of: [begun])
        await samples.print(.honey, on: blue, recipe: recipe, strength: 1)
        await late.value
        XCTAssertFalse(try warm("honey"))
        XCTAssertNil(samples.pictures["coast"])                                 // not made for this photo yet: shows as such
        if samples.pictures["pine"] != nil { XCTAssertFalse(try warm("pine")) }
        await samples.print(.honey, on: red, recipe: recipe, strength: 1)       // back again: the kept one
        XCTAssertTrue(try warm("honey"))
    }

    func testAPhotoThatCantBeReadShowsNoPicture() async {
        let gone = RollItem(base: "gone", stockID: "honey", date: .now, folder: URL(fileURLWithPath: "/nowhere"))
        let samples = FilmSamples()
        await samples.print(.honey, on: gone, recipe: DevelopOptions(), strength: 1)
        XCTAssertTrue(samples.pictures.isEmpty)
    }
}

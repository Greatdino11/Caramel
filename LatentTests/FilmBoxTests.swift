import XCTest
@testable import Latent

/// The printed boxes.
@MainActor
final class FilmBoxTests: XCTestCase {
    func testEveryNameCanBeReadOnItsBox() {
        var films = FilmStock.all
        for i in 0..<60 {
            let base = FilmStock.all[i % FilmStock.all.count].id, warmth = Double(i % 7) / 3 - 1, brightness = Double(i % 5) / 2 - 1
            films.append(CustomStock(id: "custom-\(i)", name: "Mine", baseID: base, brightness: brightness, warmth: warmth, saturation: -warmth).stock)
        }
        for film in films { XCTAssertGreaterThanOrEqual(FilmFace(film).legibility, 4.5, film.id) }
    }

    func testBoxesCanBeToldApart() {
        let faces = FilmStock.all.map { FilmFace.of($0) }
        XCTAssertEqual(faces.count, FilmStock.all.count)
        for (i, a) in faces.enumerated() {
            for b in faces[(i + 1)...] where a.mark == b.mark {
                let d = a.ground - b.ground
                XCTAssertGreaterThan((d * d).sum().squareRoot(), 0.05, "\(a.name) and \(b.name)")
            }
        }
        for film in FilmStock.all { XCTAssertNotEqual(film.gist, CustomStock().stock.gist, film.name); XCTAssertLessThanOrEqual(film.gist.count, 26, film.name) }
    }

    /// Two versions of a film you made have the same id and count as equal; its box still has to change.
    func testAChangedFilmGetsAChangedBox() {
        var own = CustomStock(id: "custom-box", name: "Mine")
        let before = FilmFace.of(own.stock)
        own.warmth = 1; own.iso = 800
        XCTAssertNotEqual(FilmFace.of(own.stock), before)
        XCTAssertEqual(FilmFace.of(own.stock).speed, "800")
    }

    /// The upper pictures first, whatever order the cards asked in.
    func testPicturesArePrintedFromTheTopDown() async {
        let samples = FilmSamples()
        let films: [(FilmStock, Int)] = [(.coast, 3), (.pine, 1), (.dusk, 2), (.reel, 0)]
        var done: [String] = []
        await withTaskGroup(of: Void.self) { group in
            for (film, order) in films {
                group.addTask { @MainActor in
                    await samples.print(film, on: nil, recipe: nil, strength: 0.91, order: order)
                    done.append(film.id)
                }
            }
        }
        XCTAssertEqual(done, ["reel", "pine", "dusk", "coast"])
        XCTAssertEqual(samples.pictures.count, 4)
    }

    /// In Edit too, all the camera's films are in sight at once, on the narrowest phone and the widest.
    func testEveryFilmIsInSightInEdit() {
        let n = CGFloat(FilmStock.camera.count)
        for row in [375.0, 393, 402, 430, 440] as [CGFloat] {
            let tile = PhotoFilmStrip.tile(in: row, type: 1)
            XCTAssertLessThanOrEqual(tile * n + (n - 1) * Space.s + 2 * Space.edge, row)
            XCTAssertGreaterThanOrEqual(tile, 58)
        }
        XCTAssertGreaterThan(PhotoFilmStrip.tile(in: 393, type: 2), 150, "large type gets wide pictures, to scroll through")
    }
}

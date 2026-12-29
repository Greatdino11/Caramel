import SwiftUI
import XCTest
@testable import Latent

/// A photo developing, its reveal, and the first launch.
@MainActor
final class MomentTests: XCTestCase {

    // MARK: the full-screen reveal's setting

    func testSomeoneNewSeesOnlyTheFirstPhotoFullScreen() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "moment"))
        d.removePersistentDomain(forName: "moment")
        XCTAssertFalse(Preferences.bigReveal(in: d))
        XCTAssertTrue(Preferences.firstReveal(in: d, isNew: true))
        XCTAssertTrue(Preferences.firstReveal(in: d, isNew: false))              // the next launch: they've been through the introduction
    }

    func testTurningTheRevealOffTurnsOffTheFirstToo() {
        let d = UserDefaults.standard, was = ["bigReveal", "firstReveal"].map { ($0, d.object(forKey: $0)) }
        defer { for (key, value) in was { d.set(value, forKey: key) } }
        d.set(false, forKey: "bigReveal"); d.set(true, forKey: "firstReveal")
        let prefs = Preferences()
        XCTAssertTrue(prefs.reveals(first: true)); XCTAssertFalse(prefs.reveals(first: false))
        prefs.bigReveal = true
        XCTAssertTrue(prefs.reveals(first: false))
        prefs.bigReveal = false
        XCTAssertFalse(prefs.reveals(first: true))
    }

    func testRevealIsLeftAloneForSomeoneWithPhotos() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "moment"))
        d.removePersistentDomain(forName: "moment")
        XCTAssertFalse(Preferences.bigReveal(in: d))              // never chose: off, as it was
        XCTAssertFalse(Preferences.firstReveal(in: d, isNew: false))
        d.set(true, forKey: "bigReveal")
        XCTAssertTrue(Preferences.bigReveal(in: d))               // chose it
    }

    // MARK: developing

    /// The last moments mustn't jump: just before the end every part of the effect is all but gone.
    func testDevelopingEndsAsThePhoto() {
        XCTAssertFalse(Bath(1).working)
        let last = Bath(0.995)
        XCTAssertEqual(last.colour, 1, accuracy: 0.004)
        XCTAssertLessThan(last.cover, 0.004)
        XCTAssertEqual(last.glow, 0); XCTAssertEqual(last.grain, 0, accuracy: 0.001)
        XCTAssertEqual(Bath.lampColour(0.995), [1, 1, 1])
    }

    /// On the way no tone is brighter than in the photo (screens differ in what they do past white), and the bright ones are ahead of the dark ones.
    func testBrightPartsComeFirstAndNeverOvershoot() {
        for i in 0..<100 {
            let b = Bath(Double(i) / 100)
            func seen(_ tone: Double) -> Double { (tone + b.brightness - 0.5) * b.contrast + 0.5 }
            XCTAssertEqual(seen(1), 1, accuracy: 1e-9)
            XCTAssertLessThan(seen(0.8), 1); XCTAssertLessThan(seen(0.3), seen(0.8))
        }
        let early = Bath(0.1)
        XCTAssertGreaterThan(early.threshold, 0.5); XCTAssertEqual(early.colour, 0)
    }

    /// Nothing at first; then brighter all the way, and never pink, purple or green: red at least green, green at least blue.
    func testLampIsWarmAllTheWay() {
        var before = 0.0
        for i in 0...100 {
            let c = Bath.lampColour(Double(i) / 100)
            XCTAssertGreaterThanOrEqual(c.x, c.y); XCTAssertGreaterThanOrEqual(c.y, c.z)
            XCTAssertGreaterThan(c.y - c.z, (c.x - c.y) * 0.1 - 1e-9)           // green well clear of blue while red leads: orange, not rose
            XCTAssertGreaterThanOrEqual(c.x + c.y + c.z, before - 1e-9)
            before = c.x + c.y + c.z
        }
    }

    // MARK: where things go

    func testRevealFitsHoweverThePhoneIsHeld() {
        let room = CGRect(x: 0, y: 59, width: 430, height: 739)
        for angle in [0.0, 90, -90] {
            for size in [CGSize(width: 2, height: 3), CGSize(width: 3, height: 2), CGSize(width: 65, height: 24), CGSize(width: 1, height: 1)] {
                let l = RevealLayout(room: room, photo: size, caption: 78, turned: .degrees(angle))
                let turned = angle == 0 ? l.photo : CGSize(width: l.photo.height, height: l.photo.width)
                let photo = CGRect(x: l.centre.x - turned.width / 2, y: l.centre.y - turned.height / 2, width: turned.width, height: turned.height)
                XCTAssertTrue(room.insetBy(dx: -0.5, dy: -0.5).contains(photo), "\(size) at \(angle): \(photo)")
                XCTAssertEqual(l.photo.width / l.photo.height, size.width / size.height, accuracy: 0.001)
                XCTAssertTrue(room.contains(l.caption))
                XCTAssertFalse(photo.insetBy(dx: 1, dy: 1).contains(l.caption))         // beside the photo, not on it
            }
        }
    }

    func testOneLineIsTheFirstSentence() {
        XCTAssertEqual(FilmStock.honey.inOneLine, "Golden-hour colour.")
        XCTAssertEqual(FilmStock.memory.inOneLine, "After Fujifilm's Classic Chrome.")        // a long one, cut at its first pause
        for film in FilmStock.all {
            XCTAssertTrue(film.inOneLine.hasSuffix(".") && !film.inOneLine.hasSuffix(".."), film.name)
            XCTAssertTrue((9...50).contains(film.inOneLine.count), "\(film.name): \(film.inOneLine)")
        }
    }

    // MARK: the first photo

    /// The scene is in the app, and the darkroom develops it like any other negative: a different picture on each film.
    func testPracticeSceneDevelops() async throws {
        XCTAssertNotNil(FirstLesson().scene)
        var looks: [Data] = []
        for film in FirstLesson.films {
            let made = try await FirstLesson.print(film)
            let print = try XCTUnwrap(made)
            XCTAssertGreaterThan(print.size.width, 900)
            looks.append(try XCTUnwrap(print.jpegData(compressionQuality: 0.5)))
        }
        XCTAssertEqual(Set(looks).count, FirstLesson.films.count)
    }
}

import XCTest
@testable import Latent

/// Photos carried between the roll and the viewer.
@MainActor
final class PhotoStageTests: XCTestCase {
    private func flight(_ id: String) -> PhotoFlight {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }
        return PhotoFlight(id: id, image: image, frame: CGRect(x: 20, y: 60, width: 200, height: 300))
    }

    /// A photo on its way back to the roll was left lying on top of the next one, if that was opened within half a second.
    func testOpeningAPhotoPutsDownTheOneStillInTheAir() {
        let stage = PhotoStage()
        stage.lift(flight("a"))
        stage.send("a", to: CGRect(x: 0, y: 500, width: 90, height: 90), by: .dropped, onRoll: true)
        XCTAssert(stage.isFlying("a"))
        stage.clear(for: "b")
        stage.lift(flight("b"))
        XCTAssertFalse(stage.isFlying("a")); XCTAssert(stage.isFlying("b"))
        stage.land("b", softly: false)
    }

    /// The same photo, opened again before it's home, is caught where it is.
    func testOpeningTheSamePhotoAgainCatchesIt() {
        let stage = PhotoStage()
        stage.lift(flight("a"))
        stage.send("a", to: CGRect(x: 0, y: 500, width: 90, height: 90), by: .dropped, onRoll: true)
        stage.clear(for: "a")
        XCTAssert(stage.isFlying("a"))
        stage.land("a", softly: false)
    }

    /// What's felt comes as it's seen to arrive, not when the spring has stopped moving.
    func testTheKnockComesWithTheLanding() {
        Motion.pretended = false; defer { Motion.pretended = nil }
        for carry in [Carry.up, .back, .dropped] {
            let at = Motion.contact(carry.spring)
            XCTAssertGreaterThan(at, 0.15); XCTAssertLessThan(at, 0.4)
            XCTAssertEqual(carry.spring.value(fromValue: 0, toValue: 1, initialVelocity: 0, time: at), 1, accuracy: 0.02)
        }
        let past = (0..<200).map { Carry.dropped.spring.value(fromValue: 0, toValue: 1, initialVelocity: 0, time: Double($0) / 200) }.max() ?? 0
        XCTAssertLessThan(past, 1.01, "a print lies down where it belongs; it only straightens")
    }

    /// Held sideways, half of a wide photo was softened by iOS, and it came up upright before it turned.
    func testAWidePhotoFillsAPhoneHeldSideways() {
        let screen = CGSize(width: 430, height: 932), safe = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let wide = PhotoStage.turned(CGSize(width: 3000, height: 2000), on: screen, safe: safe)
        XCTAssertEqual(wide.height, 430, accuracy: 0.01, "as high as the phone is wide"); XCTAssertEqual(wide.width, 645, accuracy: 0.01)
        XCTAssertEqual(wide.midX, 215, accuracy: 0.01); XCTAssertEqual(wide.midY, 466, accuracy: 0.01)
        XCTAssertLessThanOrEqual(PhotoStage.turned(CGSize(width: 6500, height: 2400), on: screen, safe: safe).width, 932 - 118, "clear of the island")
        XCTAssert(PhotoStage.isWide(CGSize(width: 4, height: 3))); XCTAssertFalse(PhotoStage.isWide(CGSize(width: 3, height: 3)))
    }

    func testNothingSoftensThePhoto() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Only iOS 26 and later soften edges") }
        let page = PhotoPage(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
        let pages = PhotoPages(viewing: Viewing(), roll: RollStore())
        func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        let all = scrolls(pages) + [page]
        XCTAssertGreaterThan(all.count, 1)
        for s in all { for edge in [s.topEdgeEffect, s.bottomEdgeEffect, s.leftEdgeEffect, s.rightEdgeEffect] { XCTAssert(edge.isHidden) } }
    }
}

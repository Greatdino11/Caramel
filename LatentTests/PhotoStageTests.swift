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
        XCTAssertGreaterThan(past, 1.02, "let go of, it drops a little past its place"); XCTAssertLessThan(past, 1.06)
    }
}

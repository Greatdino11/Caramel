import SwiftUI
import XCTest
@testable import Latent

/// The small movements: they leave everything where it was, and there are none with Reduce Motion.
@MainActor
final class LivelyTests: XCTestCase {
    override func tearDown() { Motion.pretended = nil }

    func testWhatWasPrintedOnABoxComesToRest() {
        for times in [0.0, 1, 2, 7] { for part in 0..<5 { XCTAssertEqual(Hop.sway(times, part), 0, accuracy: 1e-9) } }
        for part in 0..<5 { XCTAssertLessThan(abs(Hop.sway(0.999, part)), 0.02) }
    }

    /// The one soft thing is wider when it's lower and the other way round, and there's always about as much of it.
    func testWhatGivesKeepsItsSize() {
        XCTAssertGreaterThan(Splat.flat.x, 1); XCTAssertLessThan(Splat.flat.y, 1)
        XCTAssertLessThan(Splat.tall.x, 1); XCTAssertGreaterThan(Splat.tall.y, 1)
        for s in [Splat.flat, Splat.tall] { XCTAssertEqual(s.x * s.y, 1, accuracy: 0.09) }
    }

    /// The roll goes on by whole teeth, with the ratchet that's felt, and by exactly one frame.
    func testTheRollGoesOnByItsTeeth() {
        XCTAssertEqual(WindOn.far(0), 0); XCTAssertEqual(WindOn.far(WindOn.end), 1, accuracy: 1e-9)
        var last = 0.0
        for t in stride(from: 0, through: WindOn.end, by: 0.001) { let far = WindOn.far(t); XCTAssertGreaterThanOrEqual(far, last); last = far }
        for (i, tooth) in WindOn.teeth.enumerated() { XCTAssertEqual(WindOn.far(tooth), Double(i + 1) / Double(WindOn.teeth.count + 1), accuracy: 0.02, "still between two teeth") }
    }

    /// Held in every step, a dial or a slider is still where it says it is, and never goes back.
    func testAStepHoldsWhatIsInIt() {
        for p in [-3.0, 0, 0.5, 1, 2.5, 6] { XCTAssertEqual(Notch.caught(p), p, accuracy: 1e-9) }
        XCTAssertLessThan(Notch.caught(1.2) - 1, 0.1)
        for p in stride(from: -2.0, to: 2, by: 0.01) { XCTAssertLessThan(Notch.caught(p), Notch.caught(p + 0.01)) }
        var hand = SliderTravel(value: 0, range: 0...4, step: 1, normal: nil, width: 200)
        _ = hand.move(by: 60); XCTAssertLessThan(hand.held(1), 55, "still held by the first step")
        _ = hand.move(by: 230); XCTAssertEqual(hand.held(1), hand.cap, "past the end it gives as before")
    }

    /// A box is back on its row, and still, soon enough for the next to be picked.
    func testABoxIsSoonAtRest() { XCTAssertLessThan(Rocking.lands, Rocking.rests); XCTAssertLessThanOrEqual(Rocking.rests, 0.45) }

    /// On the way from the row to the page a box is never anywhere but between the two, and it's a box when it leaves and a picture when it's there.
    func testABoxBecomesItsPicture() {
        let slot = CGRect(x: 20, y: 760, width: 74, height: 64), card = CGRect(x: 220, y: 140, width: 191, height: 191)
        for order in 0..<5 {
            let from = FilmsBoard.pose(from: slot, to: card, lift: 0, order: order, on: false), to = FilmsBoard.pose(from: slot, to: card, lift: 1, order: order, on: false)
            XCTAssertEqual(from.rect.minX, slot.minX, accuracy: 0.01); XCTAssertEqual(from.rect.height, slot.height, accuracy: 0.01); XCTAssertEqual(from.picture, 0)
            XCTAssertEqual(to.rect.midY, card.midY, accuracy: 0.01); XCTAssertEqual(to.rect.width, card.width, accuracy: 0.01); XCTAssertEqual(to.picture, 1); XCTAssertEqual(to.shade, 0)
            var last = slot.midY + 1
            for lift in stride(from: 0.0, through: 1, by: 0.02) {
                let p = FilmsBoard.pose(from: slot, to: card, lift: lift, order: order, on: false)
                XCTAssertLessThanOrEqual(p.rect.midY, last); last = p.rect.midY
                XCTAssertTrue(slot.union(card).insetBy(dx: -1, dy: -1).contains(p.rect))
            }
        }
    }

    /// Reduce Motion is the iPhone's; only whoever uses Caramel can lift it, and only for Caramel.
    func testFullAnimationsAreAChoice() {
        let was = Motion.anyway
        defer { Motion.anyway = was }
        Motion.anyway = false
        XCTAssertEqual(Motion.isReduced, Motion.isReducedByPhone)
        Motion.anyway = true
        XCTAssertFalse(Motion.isReduced)
    }

    /// The box is the same picture before and after.
    func testAMarkAtRestIsDrawnAsItAlwaysWas() throws {
        let face = FilmFace.of(.pine), r = CGRect(x: 0, y: 0, width: 60, height: 60)
        func drawn(_ mark: FilmMark, _ times: Double) throws -> Data {
            let view = Canvas { c, _ in mark.draw(in: r, colours: face.colours, ground: face.ground, swaying: times, &c) }.frame(width: 60, height: 60)
            return try XCTUnwrap(ImageRenderer(content: view).uiImage?.pngData())
        }
        for mark in [FilmMark.stripes, .stairs, .sunrise, .moon, .zigzag, .wedge, .flower] {
            XCTAssertEqual(try drawn(mark, 0), try drawn(mark, 3), "\(mark)")
            XCTAssertNotEqual(try drawn(mark, 0), try drawn(mark, 0.15), "\(mark) doesn't move")
        }
    }

    func testNoFilmFliesWithReduceMotion() async throws {
        let stage = PhotoStage()
        stage.gate = CGRect(x: 0, y: 60, width: 400, height: 600); stage.thumb = CGRect(x: 18, y: 800, width: 60, height: 60)
        Motion.pretended = true
        stage.windOn(closing: true)
        try await Task.sleep(for: .seconds(ShotFlight.leaves + ShotFlight.lasts + 0.15))
        XCTAssertEqual(stage.caught, 0)
    }

    /// The knock of the frame dropping in is over before anyone can take the next photo in earnest, and is the lightest there is.
    func testTheFrameLandsSoonAndSoftly() throws {
        XCTAssertLessThan(ShotFlight.leaves + ShotFlight.lasts, 0.5)
        let knock = try XCTUnwrap(Feel.caught.knocks.first)
        XCTAssertLessThan(knock.strength, Feel.land.knocks[0].strength)
        XCTAssertNil(SoundWorkshop.sound(of: .caught))
    }

    /// The light on the caramel moves only when the phone does.
    func testASteadyHandRedrawsNothing() {
        let level = LevelMonitor()
        for i in 0..<200 { level.leans(x: 0.008 * sin(Double(i)), z: 0.008 * cos(Double(i))) }
        XCTAssertEqual(level.lean, .zero)
        for _ in 0..<60 { level.leans(x: 0.4, z: 0) }
        XCTAssertGreaterThan(level.lean.x, 0.5)
        for _ in 0..<200 { level.leans(x: 9, z: -9) }
        XCTAssertLessThanOrEqual(level.lean.x, 1); XCTAssertGreaterThanOrEqual(level.lean.y, -1)
    }
}

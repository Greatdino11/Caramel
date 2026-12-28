import XCTest
@testable import Latent

/// How the exposure dial turns, and what it says.
@MainActor
final class DialWheelTests: XCTestCase {
    private var wheel: DialWheel!
    private var heard: [Double] = []

    override func setUp() async throws {
        wheel = DialWheel()
        heard = []
        wheel.arrived = { self.heard.append($0) }
    }

    private func settle() async throws {
        for _ in 0..<300 where wheel.isTurning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(wheel.isTurning)
    }

    func testItFollowsTheFingerAndClicksIntoThirds() {
        for p in [0.2, 0.55] { wheel.turn(to: p) }
        XCTAssertEqual(wheel.position, 0.55); XCTAssertEqual(heard, [], "not yet")
        wheel.turn(to: 0.7)
        XCTAssertEqual(heard, [1.0 / 3])
        for p in [0.5, 0.45, 0.55, 0.45] { wheel.turn(to: p) }
        XCTAssertEqual(heard.count, 1, "a resting finger doesn't chatter")
        wheel.turn(to: 0.3)
        XCTAssertEqual(heard, [1.0 / 3, 0])
        wheel.turn(to: 4)                               // quickly past several
        XCTAssertEqual(heard.last, 4.0 / 3)
    }

    func testItGivesAtTheEndsButNeverGoesPastThem() async throws {
        wheel.turn(to: 6.4); wheel.turn(to: 12); wheel.turn(to: 40)
        XCTAssertEqual(heard, [2], "arrives once")
        XCTAssertGreaterThan(wheel.position, 6); XCTAssertLessThan(wheel.position, 7.6)
        wheel.release(speed: 50)
        try await settle()
        XCTAssertEqual(wheel.position, 6); XCTAssertEqual(heard, [2])
        wheel.step(1)
        try await settle()
        XCTAssertEqual(wheel.position, 6); XCTAssertEqual(heard, [2])
    }

    func testAThrowLandsWhereItWouldCoastTo() async throws {
        let ends = -6...6
        XCTAssertEqual(DialWheel.landing(from: 0.4, speed: 0, ends: ends), 0)
        XCTAssertEqual(DialWheel.landing(from: 0, speed: 30, ends: ends), 3)
        XCTAssertEqual(DialWheel.landing(from: 2, speed: -30, ends: ends), -1)
        XCTAssertEqual(DialWheel.landing(from: 0, speed: 900, ends: ends), 6)
        wheel.release(speed: 30)
        try await settle()
        XCTAssertEqual(wheel.position, 3); XCTAssertEqual(heard.last, 1); XCTAssertEqual(wheel.detent, 3)
    }

    func testItCanBeCaught() async throws {
        wheel.release(speed: 45)
        try await Task.sleep(for: .milliseconds(80))
        let p = wheel.grab()
        XCTAssertFalse(wheel.isTurning)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(wheel.position, p)
        wheel.release(speed: 0)
        try await settle()
        XCTAssertEqual(wheel.position, Double(wheel.detent))
    }

    private func tap(_ side: Int, at time: Double) { _ = wheel.grab(); wheel.tap(side, at: time) }

    func testTapsAddUpAndZeroIsZero() async throws {
        for t in [1, 1.08, 1.2] { tap(1, at: t) }       // faster than it turns
        try await settle()
        XCTAssertEqual(wheel.detent, 3); XCTAssertEqual(heard.last, 1)
        let before = heard
        tap(0, at: 5)
        try await settle()
        tap(0, at: 6)
        XCTAssertTrue(wheel.isTurning, "it shows that it turns")
        try await settle()
        XCTAssertEqual(heard, before, "one tap in the middle changes nothing"); XCTAssertEqual(wheel.position, 3)
        tap(0, at: 6.2)
        try await settle()
        XCTAssertEqual(heard.last, 0); XCTAssertEqual(wheel.position, 0)
        tap(0, at: 7); tap(1, at: 7.1); tap(0, at: 7.2)     // one beside it in between: not a double tap
        try await settle()
        XCTAssertEqual(wheel.position, 1)
        tap(0, at: 9); tap(0, at: 9.2)                      // the second while it's still moving from the first
        try await settle()
        XCTAssertEqual(wheel.position, 0)
    }

    func testATapOnACoastingWheelOnlyStopsIt() async throws {
        wheel.release(speed: 45)
        try await Task.sleep(for: .milliseconds(60))
        _ = wheel.grab()
        let there = wheel.detent
        wheel.tap(1, at: 1)
        try await settle()
        XCTAssertEqual(wheel.detent, there)
    }

    /// Another photo is opened in the editor: the wheel goes to its value without saying it was turned.
    func testAValueSetFromOutsideIsNotSentBack() async throws {
        wheel.run(to: 1.5, quietly: true)
        try await settle()
        XCTAssertEqual(wheel.position, 1.5); XCTAssertEqual(heard, []); XCTAssertNil(wheel.sent)
    }

    func testWhatIsFelt() {
        let ends = -6...6
        XCTAssertEqual(DialWheel.feel(from: 0, to: 1, ends: ends), .click(.third))
        XCTAssertEqual(DialWheel.feel(from: 2, to: 3, ends: ends), .click(.whole))
        XCTAssertEqual(DialWheel.feel(from: 2, to: 4, ends: ends), .click(.whole), "passed on the way")
        XCTAssertEqual(DialWheel.feel(from: 3, to: 2, ends: ends), .click(.third), "leaving isn't passing")
        XCTAssertEqual(DialWheel.feel(from: -1, to: 0, ends: ends), .click(.rest))
        XCTAssertEqual(DialWheel.feel(from: 4, to: -4, ends: ends), .click(.rest))
        XCTAssertEqual(DialWheel.feel(from: 5, to: 6, ends: ends), .stop)
        XCTAssertEqual(DialWheel.feel(from: -5, to: -6, ends: ends), .stop)
    }

    func testWhatItSays() {
        XCTAssertEqual(ExposureDial.label(0), "0.0"); XCTAssertEqual(ExposureDial.label(2.0 / 3), "+0.7"); XCTAssertEqual(ExposureDial.label(-4.0 / 3), "\u{2212}1.3")
        let said = [0: "0", 1: "plus one third of a stop", 2: "plus two thirds of a stop", 3: "plus 1 stop", 4: "plus 1 and a third stops", 5: "plus 1 and two thirds stops",
                    6: "plus 2 stops", -1: "minus one third of a stop", -3: "minus 1 stop", -5: "minus 1 and two thirds stops"]
        for (thirds, words) in said { XCTAssertEqual(ExposureDial.spoken(Double(thirds) / 3), words) }
        XCTAssertEqual(ExposureDial.spoken(0.5), "plus 0.5 stops")
    }
}

import CoreHaptics
import XCTest
@testable import Latent

/// What's felt, what's heard, and that they agree.
final class FeelTests: XCTestCase {
    // MARK: patterns

    /// It comes by itself, all day long.
    func testTheLevelIsTheLightestKnock() {
        let level = Feel.level.knocks[0].strength
        for feel in [Feel.shutter, .rest, .whole, .selection, .lift, .land, .caught] { XCTAssertLessThan(level, feel.knocks[0].strength) }
        XCTAssertNil(SoundWorkshop.sound(of: .level))
    }

    func testEveryFeelIsAPatternThePhoneCanPlay() throws {
        for feel in Feel.allCases {
            XCTAssertFalse(feel.knocks.isEmpty, "\(feel)")
            XCTAssertNoThrow(try feel.pattern(), "\(feel)")
            for k in feel.knocks { XCTAssertTrue((0...1).contains(k.strength) && (0...1).contains(k.sharp), "\(feel)") }
        }
    }

    /// A slow exposure must be left alone: all of the release is over before the light comes in, and the settling is kept for `closed`.
    func testASlowShutterDoesNotShakeTheExposure() throws {
        let last = try XCTUnwrap(Feel.open.knocks.map { $0.at + $0.lasts }.max())
        XCTAssertLessThan(last, 0.02)
        XCTAssertEqual(try XCTUnwrap(Feel.shutter.knocks.last).at, 0.06, accuracy: 0.001)
    }

    func testTheSwellIsBarelyThereAndAsLongAsAPrintTakes() throws {
        let top = try XCTUnwrap(Feel.developing.swell.max { $0.strength < $1.strength })
        XCTAssertEqual(top.at, 2.6, accuracy: 0.01)         // Motion.develop
        XCTAssertLessThan(top.strength, 0.35)
        XCTAssertEqual(Feel.developing.swell.first?.strength, 0)
        XCTAssertEqual(Feel.developing.swell.last?.strength, 0)
    }

    // MARK: a dial, spun

    /// Clicks of a dial passing `perSecond` thirds: which are felt.
    private func spin(_ perSecond: Double, thirds: Int) -> [(third: Int, feel: Feel)] {
        var gate = ClickGate()
        return (1...thirds).compactMap { i in
            gate.pass(i % 3 == 0 ? .whole : .third, at: Double(i) / perSecond).map { (i, $0) }
        }
    }

    func testTurnedSlowlyEveryClickIsFelt() {
        XCTAssertEqual(spin(8, thirds: 12).map(\.feel), (1...12).map { $0 % 3 == 0 ? .whole : .third })
    }

    func testSpunFastTheWholeStopsStillStandOut() {
        let felt = spin(60, thirds: 30)
        XCTAssertEqual(felt.filter { $0.feel == .whole }.map(\.third), Array(stride(from: 3, through: 30, by: 3)))
        XCTAssertLessThan(felt.count, 30, "too close to tell apart, and still played")
        XCTAssertFalse(felt.dropFirst().contains { $0.feel == .third }, "thirds as strong as when turned slowly")
    }

    func testClicksThatArriveTogetherArentSavedUp() {
        var gate = ClickGate()
        XCTAssertEqual((0..<10).compactMap { _ in gate.pass(.third, at: 5) }.count, 1)
    }

    // MARK: sound

    private func loudest(_ wave: ArraySlice<Float>) -> Float { wave.reduce(0) { max($0, abs($1)) } }

    /// Every knock of winding on is heard within 2 ms of when it's felt, and stands clear of what came just before.
    func testTheRatchetIsHeardWhenItsFelt() throws {
        let wave = try XCTUnwrap(SoundWorkshop.sound(of: .advance)), rate = SoundWorkshop.rate
        func part(_ from: Double, _ to: Double) -> ArraySlice<Float> { wave[max(0, Int(from * rate))..<min(wave.count, Int(to * rate))] }
        for knock in Feel.advance.knocks {
            let hit = loudest(part(knock.at, knock.at + 0.002))
            XCTAssertGreaterThan(hit, 0.08, "nothing heard at \(knock.at)")
            if knock.at > 0 { XCTAssertGreaterThan(hit, loudest(part(knock.at - 0.012, knock.at - 0.007)) * 3, "not a separate click at \(knock.at)") }
        }
    }

    func testSoundsStayWithinBoundsAndEndQuietly() throws {
        var heard = 0
        for feel in Feel.allCases {
            guard let wave = SoundWorkshop.sound(of: feel) else { continue }
            heard += 1
            XCTAssertTrue(wave.allSatisfy { $0.isFinite })
            XCTAssertLessThanOrEqual(loudest(wave[...]), 0.51, "\(feel)")
            XCTAssertLessThan(loudest(wave.suffix(8)), 0.002, "\(feel) ends with a click")
        }
        XCTAssertEqual(heard, 7)
        // Heavier clicks are louder, as they are stronger.
        let levels = try [Feel.thirdFast, .third, .whole, .rest].map { loudest(try XCTUnwrap(SoundWorkshop.sound(of: $0))[...]) }
        XCTAssertEqual(levels, levels.sorted())
    }
}

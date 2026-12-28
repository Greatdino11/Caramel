import XCTest
@testable import Latent

/// The film measures each photo with plain numbers on every core; it must get exactly what the readable versions of the same sums give.
final class SpeedTests: XCTestCase {
    private func film() throws -> PhysicalFilm { try XCTUnwrap(PhysicalFilm.load("gold200", bundle: Bundle(for: AppModel.self))) }

    func testTheFastLookupIsTheSameLookup() throws {
        let film = try film(), n = film.c.curveDimension
        let table = try XCTUnwrap(film.lutC["frontier"]).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var random = SystemRandomNumberGenerator()
        for i in 0..<2000 {
            // the corners and edges too, where a cell has no neighbour
            let x = (0..<3).map { _ in i < 200 ? [0.0, 1, 0.5][Int.random(in: 0..<3, using: &random)] : Double.random(in: 0...1, using: &random) }
            let slow = film.sampleCube(table, n, x), fast = table.withUnsafeBufferPointer { PhysicalFilm.sample($0.baseAddress!, n, SIMD3(x[0], x[1], x[2])) }
            for k in 0..<3 { XCTAssertEqual(slow[k], fast[k], accuracy: 1e-12) }
        }
    }

    func testGrainByToneIsTheSameTable() throws {
        let c = try film().c, tones = PhysicalFilm.Constants.Tones(c.grainTone)
        XCTAssertNotNil(c.grainTone)
        for i in -5...1005 { XCTAssertEqual(tones.value(Double(i) / 1000), c.grainStrength(luminance: Double(i) / 1000), accuracy: 1e-12) }
        XCTAssertEqual(PhysicalFilm.Constants.Tones(nil).value(0.4), 1)
    }
}

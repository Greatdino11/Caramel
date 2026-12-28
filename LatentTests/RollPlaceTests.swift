import SwiftUI
import XCTest
@testable import Latent

/// The roll stays where it was when a photo opened from it is closed.
@MainActor
final class RollPlaceTests: XCTestCase {
    @Observable final class Viewer { var viewing: String? }
    private struct Host: View {
        let viewer: Viewer
        var body: some View { RollGrid(viewing: viewer.viewing, undone: 0, open: { _ in }, exit: {}) }
    }

    private var dir: URL!, app: AppModel!, window: UIWindow!
    private let viewer = Viewer()
    private static let reds: Set<Int> = [40, 200, 359]            // far apart, so only one can be on screen

    /// 360 frames, 20 a day, on a grid the size of the phone's.
    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "rollColumns")
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = dir.appendingPathComponent("Roll")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shot(_ color: UIColor) -> Data {
            UIGraphicsImageRenderer(size: .init(width: 30, height: 20)).jpegData(withCompressionQuality: 0.9) { color.setFill(); $0.fill(.init(x: 0, y: 0, width: 30, height: 20)) }
        }
        let gray = shot(.gray), red = shot(.red)
        for i in 0..<360 {
            let ms = 1_797_000_000_000 + (i / 20) * 86_400_000 + (i % 20) * 60_000
            try (Self.reds.contains(359 - i) ? red : gray).write(to: folder.appendingPathComponent("\(ms)_honey.jpg"))
        }
        app = AppModel(roll: RollStore(folder: folder))
        XCTAssertEqual(app.roll.items.count, 360)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = .init(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: Host(viewer: viewer).environment(app))
        window.isHidden = false
        await draw()
    }
    override func tearDown() async throws { window.isHidden = true; window = nil; try? FileManager.default.removeItem(at: dir) }

    private func draw() async { for _ in 0..<8 { window.layoutIfNeeded(); try? await Task.sleep(for: .milliseconds(25)) } }
    private func scroller() throws -> UIScrollView {
        func find(_ v: UIView) -> UIScrollView? { (v as? UIScrollView) ?? v.subviews.lazy.compactMap(find).first }
        return try XCTUnwrap(find(window))
    }
    private func scroll(to y: CGFloat) async throws { try scroller().setContentOffset(.init(x: 0, y: y), animated: false); await draw() }
    private func view(_ id: String?) async { viewer.viewing = id; await draw() }
    /// About where a frame is (the scroll view only estimates the days it hasn't drawn).
    private func top(of index: Int) throws -> CGFloat {
        // 20 frames a day are 7 rows and one name.
        let cell = (393.0 - 4) / 3, day = index / 20, row = (index % 20) / 3
        let header = try (scroller().contentSize.height - 18 * (7 * cell + 7 * 2) - 17 * 2) / 18
        return Double(day) * (header + 7 * (cell + 2) + 2) + header + 2 + Double(row) * (cell + 2)
    }

    /// The part of the screen that's red.
    private func redOnScreen() async -> CGRect {
        var box = CGRect.null
        for _ in 0..<20 where box.isNull {
            let w = Int(window.bounds.width), h = Int(window.bounds.height)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(c)
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            UIGraphicsPopContext()
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4] > 200 && px[(y * w + x) * 4 + 1] < 60 && px[(y * w + x) * 4 + 2] < 60 {
                box = box.union(.init(x: x, y: y, width: 1, height: 1))
            } }
            if box.isNull { await draw() }
        }
        return box
    }

    func testClosingAPhotoLeavesTheRollWhereItWas() async throws {
        let ids = app.roll.items.map(\.id)
        for y in [0.0, 700, 5213] {
            try await scroll(to: y)
            let before = try scroller().contentOffset.y
            XCTAssertEqual(before, y, accuracy: 1)
            // any frame that's in sight under the names of the roll and the day, even one that's half off it
            let names = try scroller().contentInset.top + 56
            for i in 0..<360 where try top(of: i) > y + names - 125 && top(of: i) < y + Double(scroller().bounds.height) - 20 && i % 3 == 1 {
                await view(ids[i])
                await view(nil)
                XCTAssertEqual(try scroller().contentOffset.y, before, accuracy: 1, "frame \(i) at \(y)")
            }
        }
    }

    func testAPhotoSwipedToIsInSightWhenClosed() async throws {
        let ids = app.roll.items.map(\.id)
        for (from, to) in [(0, 200), (0, 359), (300, 40)] {
            try await scroll(to: from == 0 ? 0 : top(of: from) - 300)
            await view(ids[from])
            for i in stride(from: from, to: to, by: to > from ? 25 : -25) { viewer.viewing = ids[i]; try await Task.sleep(for: .milliseconds(5)) }
            await view(ids[to])
            await view(nil)
            // The whole of it, below the day's name.
            let red = await redOnScreen(), list = try scroller().convert(try scroller().bounds, to: window)
            XCTAssertEqual(red.width, 130, accuracy: 3, "\(from) to \(to)"); XCTAssertEqual(red.height, 130, accuracy: 3, "\(from) to \(to)")
            XCTAssertGreaterThan(red.minY, list.minY + 25); XCTAssertLessThan(red.maxY, list.maxY + 1)
        }
    }

    /// A few along, still on screen: nothing needs to move.
    func testSwipingToANeighbourMovesNothing() async throws {
        let ids = app.roll.items.map(\.id)
        try await scroll(to: top(of: 100) - 200)
        let before = try scroller().contentOffset.y
        await view(ids[100]); await view(ids[101]); await view(ids[104]); await view(nil)
        XCTAssertEqual(try scroller().contentOffset.y, before, accuracy: 1)
    }

    /// In the roll itself: the grid under an open photo is the same one, still scrolled, that's there when it closes.
    func testTheGridIsKeptUnderAnOpenPhoto() async throws {
        window.rootViewController = UIHostingController(rootView: RollView(openLatest: true).environment(app))
        await draw()
        XCTAssertEqual(app.frameOpen, app.roll.items[0].id)
        func grid(_ v: UIView) -> UIScrollView? { (v as? UIScrollView).flatMap { $0.contentSize.height > 5000 ? $0 : nil } ?? v.subviews.lazy.compactMap(grid).first }
        let under = try XCTUnwrap(grid(window))
        under.setContentOffset(.init(x: 0, y: 2000), animated: false)
        await draw()
        _ = app.roll.trash([app.roll.items[0]], photoToo: false)            // which closes it
        for _ in 0..<5 { await draw() }
        XCTAssertNil(app.frameOpen)
        XCTAssertTrue(grid(window) === under)
        XCTAssertEqual(under.contentOffset.y, 2000, accuracy: 1)
    }

    /// Deleted while it was open: there's nothing to go to.
    func testAPhotoThatLeftTheRollMovesNothing() async throws {
        let items = app.roll.items
        try await scroll(to: top(of: 100) - 200)
        let before = try scroller().contentOffset.y
        await view(items[100].id); await view(items[300].id)
        _ = app.roll.trash([items[300]], photoToo: false)
        await view(nil)
        XCTAssertEqual(try scroller().contentOffset.y, before, accuracy: 1)
    }
}

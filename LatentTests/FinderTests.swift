import SwiftUI
import XCTest
@testable import Latent

/// The camera screen's own logic: the lenses under a pinch, the level's click, and messages waiting their turn.
@MainActor
final class FinderTests: XCTestCase {
    // MARK: lenses

    func testPinchStepsFromLensToLens() {
        let zooms: [CGFloat] = [1, 2, 4, 6]                         // .5×, 1×, 2×, 3×
        func step(_ scale: CGFloat, now: Int = 1) -> Int { LensPinch.step(zooms, from: 1, now: now, scale: scale) }
        XCTAssertEqual(step(1), 1)
        XCTAssertEqual(step(1.35), 1, "not half-way yet")
        XCTAssertEqual(step(1.6), 2)
        XCTAssertEqual(step(1.42, now: 2), 2, "a finger trembling at half-way doesn't go back and forth")
        XCTAssertEqual(step(1.42, now: 1), 1)
        XCTAssertEqual(step(1.25, now: 2), 1)
        XCTAssertEqual(step(9), 3); XCTAssertEqual(step(0.1), 0)
        XCTAssertEqual(LensPinch.step([1], from: 0, now: 0, scale: 3), 0)       // the front camera has one
        XCTAssertEqual(LensPinch.step([], from: 0, now: 0, scale: 3), 0)
        XCTAssertFalse(LensPinch.isPastEnd(zooms, from: 1, scale: 3)); XCTAssertTrue(LensPinch.isPastEnd(zooms, from: 1, scale: 4.2))
        XCTAssertTrue(LensPinch.isPastEnd(zooms, from: 1, scale: 0.3))
    }

    // MARK: level

    func testLevelClicksOncePerArrival() {
        var latch = LevelLatch()
        XCTAssertFalse(latch.update(0.2), "level when the camera is opened: nothing has happened")
        XCTAssertFalse(latch.update(1.5)); XCTAssertEqual(latch.isLevel, true)  // a small movement stays level
        XCTAssertFalse(latch.update(3)); XCTAssertEqual(latch.isLevel, false)
        XCTAssertFalse(latch.update(1.2), "close isn't level")
        XCTAssertTrue(latch.update(-0.5))
        XCTAssertFalse(latch.update(0.4)); XCTAssertFalse(latch.update(-1.7)); XCTAssertFalse(latch.update(0.1))
    }

    // MARK: messages

    func testTheNewestMessageIsSaidAtOnceAndNoneIsLost() {
        var n = Notices()
        n.add("Added Dusk")
        n.add("Back on the roll")                                   // cut short after a moment: it comes back
        XCTAssertEqual(n.now, "Back on the roll"); XCTAssertEqual(n.waiting, ["Added Dusk"])
        n.add("Developing 1 of 3", read: true); n.add("Developing 2 of 3")
        XCTAssertEqual(n.now, "Developing 2 of 3", "a count goes up where it stands")
        XCTAssertEqual(n.waiting, ["Added Dusk"])
        n.add("Saved to Photos", held: true)
        XCTAssertEqual(n.now, "Developing 2 of 3", "a finger is on it"); XCTAssertEqual(n.waiting, ["Added Dusk", "Saved to Photos"])
        n.next(); XCTAssertEqual(n.now, "Added Dusk")
        n.next(); n.next()
        XCTAssertNil(n.now)
        XCTAssertEqual(Notices.seconds(toRead: "Added Dusk"), 3.5)
        XCTAssertGreaterThan(Notices.seconds(toRead: String(repeating: "word ", count: 24)), 9)
    }

    func testAMessageStaysWhileItIsHeldAndTheNextFollows() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("finder-\(UUID().uuidString)/Roll", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let app = AppModel(roll: RollStore(folder: folder))
        app.show("One"); app.holdNotice(true); app.show("Two")
        try await Task.sleep(for: .seconds(3.8))
        XCTAssertEqual(app.notice, "One")
        app.dismissNotice()
        XCTAssertEqual(app.notice, "Two")
        try await Task.sleep(for: .seconds(3.8))
        XCTAssertNil(app.notice)
    }

    // MARK: places

    func testInstrumentsUseTheFilmRoundThePictureWhereTheyFit() {
        let window = CGRect(x: 0, y: 0, width: 408, height: 544)
        func room(_ a: AspectRatio) -> CGRect { Viewfinder.room(in: window, frame: Viewfinder.frameRect(in: window.size, aspect: a)) }
        XCTAssertEqual(room(.r1x1), window); XCTAssertEqual(room(.pano), window)
        XCTAssertEqual(room(.r3x2).width, 544 / 1.5, accuracy: 0.01)
        XCTAssertEqual(room(.r16x9).width, 306, accuracy: 0.01)
    }

    /// Nothing round the photos people take most.
    func testThePhotoFillsTheViewfinder() {
        for shape in [AspectRatio.r3x2, .r4x3] {
            let size = CGSize(width: 400, height: 400 / Viewfinder.window(shape)), frame = Viewfinder.frameRect(in: size, aspect: shape)
            XCTAssertEqual(frame.width, size.width, accuracy: 0.01); XCTAssertEqual(frame.height, size.height, accuracy: 0.01)
        }
    }

    /// Whatever the shape, the frame shows the part of the camera's 3:4 picture that the photo will have.
    func testTheFrameShowsWhatThePhotoWillHave() {
        for shape in AspectRatio.allCases {
            let size = CGSize(width: 422, height: 422 / Viewfinder.window(shape))
            let frame = Viewfinder.frameRect(in: size, aspect: shape), whole = Viewfinder.whole(frame), long = shape.longOverShort
            XCTAssertEqual(whole.width / whole.height, 0.75, accuracy: 0.0001)
            XCTAssertEqual(whole.midX, frame.midX, accuracy: 0.01); XCTAssertEqual(whole.midY, frame.midY, accuracy: 0.01)
            // The largest crop of that shape out of a 3:4 picture.
            XCTAssertEqual(frame.width / whole.width, min(1, 4 / 3 / long), accuracy: 0.0001, "\(shape)")
            XCTAssertEqual(frame.height / whole.height, min(1, long / (4.0 / 3)), accuracy: 0.0001, "\(shape)")
        }
    }

    // MARK: the shutter is free at once

    private struct Plate: UIViewRepresentable {
        let name: String
        func makeUIView(context: Context) -> UIView { let v = UIView(); v.backgroundColor = name == "camera" ? .black : .red; v.accessibilityIdentifier = name; return v }
        func updateUIView(_ v: UIView, context: Context) {}
    }
    @Observable final class Switch { var on = false }
    private struct Host: View {
        let open: Switch
        let kind: String
        var body: some View {
            @Bindable var open = open
            let sheet = Binding(get: { open.on && kind == "sheet" }, set: { open.on = $0 })
            Plate(name: "camera").ignoresSafeArea()
                .overlay { if open.on, kind == "roll" { Plate(name: "roll").ignoresSafeArea().transition(.goingAway) } }
                .sheet(isPresented: sheet) { Plate(name: "sheet") }
        }
    }

    /// Opens something over the camera, closes it, and times how long until a finger where the shutter is reaches the camera again.
    private func secondsUntilFree(_ kind: String) async throws -> Double {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let open = Switch()
        window.rootViewController = UIHostingController(rootView: Host(open: open, kind: kind))
        window.makeKeyAndVisible()
        let shutter = CGPoint(x: window.bounds.midX, y: window.bounds.maxY - 90)
        func under() -> String? {
            var v = window.hitTest(shutter, with: nil)
            while let now = v { if let id = now.accessibilityIdentifier { return id }; v = now.superview }
            return nil
        }
        try await Task.sleep(for: .seconds(0.4))
        XCTAssertEqual(under(), "camera", kind)
        withAnimation(.linear(duration: 0.8)) { open.on = true }
        try await Task.sleep(for: .seconds(1.4))
        XCTAssertNotEqual(under(), "camera", kind)
        let start = Date()
        withAnimation(.linear(duration: 0.8)) { open.on = false }
        while under() != "camera", Date().timeIntervalSince(start) < 3 { try await Task.sleep(for: .milliseconds(8)) }
        return Date().timeIntervalSince(start)
    }

    func testClosingTheRollFreesTheShutterAtOnce() async throws {
        for kind in ["roll", "sheet"] {
            let seconds = try await secondsUntilFree(kind)
            XCTAssertLessThan(seconds, 0.15, "\(kind): still going, but out of the way")      // a plain fade holds it for as long as it lasts
        }
    }
}

/// The page of films comes up with the finger, and goes where it's thrown.
@MainActor
final class FilmsLiftTests: XCTestCase {
    /// On its way up it can be taken hold of: it's where it's seen to be, not where it was going, and it's a page like any other afterwards.
    @MainActor func testThePageIsCaughtWhereItIs() async throws {
        let films = FilmsLift()
        films.travel = 500
        films.drag(to: 200); films.release(at: 200, speed: 900)
        XCTAssertTrue(films.isOpen); XCTAssertEqual(films.lift, 1)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThan(films.seen, 0.4); XCTAssertLessThan(films.seen, 0.99)
        films.drag(to: 300)
        XCTAssertEqual(films.seen, 0.6, accuracy: 0.001); XCTAssertFalse(films.isUp)
        films.release(at: 300, speed: -900)
        XCTAssertFalse(films.isOpen)
        for _ in 0..<200 where films.isOut { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(films.isOut); XCTAssertEqual(films.seen, 0, accuracy: 0.01)
    }

    func testItFollowsTheFingerAndGivesAtTheTop() {
        XCTAssertEqual(FilmsLift.place(0, travel: 500), 0); XCTAssertEqual(FilmsLift.place(-40, travel: 500), 0)
        XCTAssertEqual(FilmsLift.place(250, travel: 500), 0.5, accuracy: 0.001); XCTAssertEqual(FilmsLift.place(500, travel: 500), 1)
        let past = FilmsLift.place(700, travel: 500)
        XCTAssertGreaterThan(past, 1); XCTAssertLessThan(past, 1.05)
    }

    func testItGoesWhereItIsThrown() {
        func opens(_ up: CGFloat, _ speed: CGFloat, _ was: Bool = false) -> Bool { FilmsLift.opens(from: up, speed: speed, travel: 560, wasOpen: was) }
        XCTAssertFalse(opens(30, 0)); XCTAssertTrue(opens(200, 0)); XCTAssertTrue(opens(60, 1200)); XCTAssertFalse(opens(200, -2500))
        XCTAssertTrue(opens(540, 0, true)); XCTAssertFalse(opens(400, 0, true)); XCTAssertFalse(opens(530, -1500, true))
    }

    func testASwipeOpensItOrDropsItBack() async throws {
        let films = FilmsLift()
        films.travel = 560
        films.drag(to: 30)
        XCTAssertTrue(films.isOut); XCTAssertFalse(films.isOpen, "the camera goes on until it's let go of")
        films.release(at: 30, speed: 0)
        for _ in 0..<200 where films.isOut { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(films.isOut); XCTAssertEqual(films.lift, 0)
        films.drag(to: 300); films.release(at: 300, speed: 400)
        XCTAssertTrue(films.isOpen); XCTAssertEqual(films.lift, 1)
        films.drag(to: 300); XCTAssertTrue(films.isGoing)
        films.drop()                                    // the system took the touch away
        XCTAssertTrue(films.isOpen); XCTAssertFalse(films.isGoing); XCTAssertEqual(films.lift, 1)
        films.close(); XCTAssertFalse(films.isOpen)
    }

    // MARK: focus

    /// A tap is for what was there; what was locked or split stays, and nothing changes in the middle of a photo.
    func testFocusLetsGoOnlyOfAPlainTap() {
        XCTAssertTrue(Viewfinder.letsGo(tapped: true, split: false, locked: false, busy: false))
        XCTAssertFalse(Viewfinder.letsGo(tapped: false, split: false, locked: false, busy: false))
        XCTAssertFalse(Viewfinder.letsGo(tapped: true, split: true, locked: false, busy: false))
        XCTAssertFalse(Viewfinder.letsGo(tapped: true, split: false, locked: true, busy: false))
        XCTAssertFalse(Viewfinder.letsGo(tapped: true, split: false, locked: false, busy: true))
    }
}

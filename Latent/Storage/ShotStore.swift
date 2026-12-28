import CoreImage
import CoreLocation
import Foundation
import UIKit

/// Shots not on the roll yet, kept on disk. A shot is written here as soon as the camera hands it over, before it's
/// developed, and removed once its frame is on the roll. One that was interrupted (the app was closed or crashed, or
/// the phone ran out of room) is still here next time and gets developed then.
///
/// Files in Documents/Undeveloped, sharing the frame's base name:
///   <base>.json    how to develop it (`Shot`), written first
///   <base>.shot    the camera's own file (DNG/HEIC), or the scene's pixels when there is none; complete once it exists
///   <base>.tries   how many times it was picked up again without finishing
actor ShotStore {
    struct Shot: Codable {
        enum Kind: String, Codable { case raw, processed, scene }

        let base: String
        let stockID: String
        /// `DevelopOptions` as its own JSON, so a shot kept by an older version still reads.
        let recipe: Data
        let saveToPhotos: Bool
        let keepOriginal: Bool
        fileprivate var kind = Kind.raw
        fileprivate var hint: String?
        fileprivate var metadata: Data?
        fileprivate var location: Data?
        fileprivate var flashFired = false
        fileprivate var singleFrame = false
        fileprivate var sceneReferred = false
        fileprivate var width = 0
        fileprivate var height = 0

        init(base: String, stock: FilmStock, options: DevelopOptions, saveToPhotos: Bool, keepOriginal: Bool) {
            self.base = base
            stockID = stock.id
            recipe = (try? JSONEncoder().encode(options)) ?? Data()
            self.saveToPhotos = saveToPhotos
            self.keepOriginal = keepOriginal
        }

        var date: Date { Date(timeIntervalSince1970: (Double(base) ?? 0) / 1000) }
        var options: DevelopOptions {
            let defaults = DevelopOptions(date: date)
            return (try? DevelopOptions.tolerant(from: recipe, defaults: defaults)) ?? defaults
        }
    }

    /// Picked up again this many times without finishing, a shot waits for the user instead: if developing it is what
    /// crashes the app, the app must still open.
    static let maxTries = 3

    private let folder: URL
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    /// On the CPU: a long exposure cut short by leaving the app is saved in the background, where the GPU is off limits.
    private lazy var context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    init(folder: URL) { self.folder = folder }

    private func url(_ base: String, _ ext: String) -> URL { folder.appendingPathComponent("\(base).\(ext)") }

    /// Writes the shot to disk. Throws if it couldn't be kept (no room), leaving nothing behind.
    func save(_ shot: Shot, frame: CapturedFrame) throws {
        var shot = shot
        shot.metadata = Self.encode(frame.metadata)
        shot.location = frame.location.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        shot.flashFired = frame.flashFired
        shot.singleFrame = frame.singleFrame
        let source: Data
        switch frame.source {
        case .raw(let data, let hint): shot.kind = .raw; shot.hint = hint; source = data
        case .processed(let data): shot.kind = .processed; source = data
        case .image(let image, let sceneReferred):
            let e = FilmPipeline.wholePixels(image.extent)
            shot.kind = .scene; shot.sceneReferred = sceneReferred
            shot.width = Int(e.width); shot.height = Int(e.height)
            source = pixels(of: image, e)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(shot).write(to: url(shot.base, "json"), options: .atomic)
            try source.write(to: url(shot.base, "shot"), options: .atomic)
        } catch {
            remove(shot.base)
            throw error
        }
    }

    /// Every shot waiting, oldest first. Clears away the remains of one the app was closed in the middle of writing.
    func waiting() -> [Shot] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            let base = file.deletingPathExtension().lastPathComponent
            guard has(base) else { remove(base); return nil }
            return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Shot.self, from: $0) }
        }
        .sorted { $0.base < $1.base }
    }

    func has(_ base: String) -> Bool { FileManager.default.fileExists(atPath: url(base, "shot").path) }

    func frame(_ base: String) throws -> CapturedFrame { try frame(of: JSONDecoder().decode(Shot.self, from: Data(contentsOf: url(base, "json")))) }

    /// The shot as the camera handed it over.
    func frame(of shot: Shot) throws -> CapturedFrame {
        let data = try Data(contentsOf: url(shot.base, "shot"), options: shot.kind == .scene ? .mappedIfSafe : [])
        let source: FrameSource
        switch shot.kind {
        case .raw: source = .raw(data, hint: shot.hint)
        case .processed: source = .processed(data)
        case .scene:
            guard shot.width > 0, shot.height > 0, data.count == shot.width * shot.height * 8 else { throw DarkroomError.decode }
            source = .image(CIImage(bitmapData: data, bytesPerRow: shot.width * 8, size: CGSize(width: shot.width, height: shot.height),
                                    format: .RGBAh, colorSpace: linear), sceneReferred: shot.sceneReferred)
        }
        let stored = shot.metadata.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let metadata = stored ?? (shot.kind == .scene ? [:] : JPEGEncoder.metadata(of: data))
        let location = shot.location.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CLLocation.self, from: $0) }
        var frame = CapturedFrame(source: source, metadata: metadata, flashFired: shot.flashFired, location: location)
        frame.singleFrame = shot.singleFrame
        return frame
    }

    /// The frame is on the roll: the kept shot isn't needed any more.
    func remove(_ base: String) {
        for ext in ["shot", "json", "tries"] { try? FileManager.default.removeItem(at: url(base, ext)) }
    }

    func tries(_ base: String) -> Int {
        (try? String(contentsOf: url(base, "tries"), encoding: .utf8)).flatMap(Int.init) ?? 0
    }

    func setTries(_ n: Int, for base: String) {
        try? String(n).write(to: url(base, "tries"), atomically: true, encoding: .utf8)
    }

    /// Scene light as half-floats (values above 1 survive).
    private func pixels(of image: CIImage, _ e: CGRect) -> Data {
        let row = Int(e.width) * 8
        var data = Data(count: row * Int(e.height))
        data.withUnsafeMutableBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            context.render(image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)), toBitmap: start, rowBytes: row,
                           bounds: CGRect(origin: .zero, size: e.size), format: .RGBAh, colorSpace: linear)
        }
        return data
    }

    /// Capture metadata as a property list, leaving out anything one can't hold.
    private static func encode(_ metadata: [String: Any]) -> Data? {
        func clean(_ value: Any) -> Any? {
            switch value {
            case let d as [AnyHashable: Any]:
                return d.reduce(into: [String: Any]()) { out, pair in if let v = clean(pair.value) { out["\(pair.key.base)"] = v } }
            case let a as [Any]: return a.compactMap(clean)
            case is String, is NSNumber, is Date, is Data: return value
            default: return nil
            }
        }
        return clean(metadata).flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
    }
}

/// iOS refuses an app's GPU work once it leaves the screen, and a develop caught by that can come out blank without an
/// error. Work run through here starts only while the app is on screen, and is done again if the app left meanwhile.
@MainActor
final class OnScreen {
    static let shared = OnScreen()

    private(set) var away = UIApplication.shared.applicationState == .background
    private var timesAway = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(observing center: NotificationCenter = .default) {
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.returned() }
        }
    }

    func left() { away = true; timesAway += 1 }

    func returned() {
        away = false
        let ready = waiting
        waiting = []
        ready.forEach { $0.resume() }
    }

    func run<T>(_ work: () async throws -> T) async throws -> T {
        while true {
            while away { await withCheckedContinuation { waiting.append($0) } }
            let before = timesAway
            do {
                let result = try await work()
                if before == timesAway { return result }
            } catch where before != timesAway {
                continue
            }
        }
    }
}

/// Extra time from iOS to finish something after the app leaves the screen. iOS closes an app that doesn't hand the time
/// back when it runs out, so this does; the work itself is then paused along with the app.
@MainActor
final class ExtraTime {
    private(set) var ranOut = false
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.ranOut = true
            self?.end()
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

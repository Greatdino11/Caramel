import SwiftUI

/// Packs the roll into one file and brings one back in, with progress for Settings.
@MainActor @Observable
final class RollBackup {
    enum Stage: Equatable { case idle, packing, ready(URL), importing }
    private(set) var stage = Stage.idle
    /// Bytes, for the progress bar.
    private(set) var done: Int64 = 0
    private(set) var total: Int64 = 0
    private(set) var message: String?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    /// Room on the iPhone; tests put their own here.
    @ObservationIgnored var free: () -> Int64 = { RollArchive.freeRoom() }

    init(app: AppModel) { self.app = app }

    var isBusy: Bool { stage == .packing || stage == .importing }
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    // MARK: out

    func pack() {
        guard !isBusy else { return }
        discard()
        let folder = app.roll.folderURL, free = free()
        let stocks = try? JSONEncoder().encode(app.prefs.customStocks)
        run(.packing) { [app] report in
            let frames = app.roll.items.count
            let about = await app.aboutRoll()
            let url = try await Self.off { try RollArchive.export(from: folder, stocks: stocks, about: about, free: free, progress: report) }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return (.ready(url), "\(frames) photo\(frames == 1 ? "" : "s"), \(Self.bytes(Int64(size))). Keep it somewhere other than this iPhone: iCloud Drive, a computer or a drive. Leave Settings open until it's there.")
        }
    }

    /// The file went to Files (it's moved there, not copied, so it doesn't take the room twice).
    func saved() {
        stage = .idle
        message = "Backup saved. In iCloud Drive it still has to upload, which can take a while."
    }

    /// Lets go of a packed file that's still here.
    func discard() {
        if case .ready(let url) = stage { try? FileManager.default.removeItem(at: url); stage = .idle }
        message = nil
    }

    func cancel() { work?.cancel() }

    /// Settings closed: a packed roll is gigabytes, so it isn't kept. An import carries on.
    func leave() {
        if stage == .packing { cancel(); app.show("Stopped packing the roll.") }
        if stage != .importing { discard() }
    }

    // MARK: in

    func bringIn(_ url: URL) {
        guard !isBusy else { return }
        discard()
        let folder = app.roll.folderURL, free = free()
        run(.importing) { [app] report in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let new = try await Self.off {
                // Waits for a file that has to come down from iCloud Drive first.
                var new: Result<RollArchive.Imported, Error>?, trouble: NSError?
                NSFileCoordinator().coordinate(readingItemAt: url, error: &trouble) { place in
                    new = Result { try RollArchive.importArchive(place, into: folder, free: free, progress: report) }
                }
                guard let new else { throw trouble ?? RollArchive.Failure.notAnArchive as Error }
                return try new.get()
            }
            var text = await app.tookIn(new)
            if let problem = new.problem {
                if problem is CancellationError { text += " Stopped before the end; import it again to carry on." }
                else if problem as? RollArchive.Failure == .truncated { text += " The file is cut short, so the rest is missing." }
                else { text += " Then it stopped: \(problem.localizedDescription)" }
            }
            app.show(text)
            return (.idle, text)
        }
    }

    // MARK: pieces

    private func run(_ stage: Stage, _ job: @escaping (@escaping (Int64, Int64) -> Void) async throws -> (Stage, String)) {
        self.stage = stage
        (done, total, message) = (0, 0, nil)
        work = Task {
            UIApplication.shared.isIdleTimerDisabled = true         // a locked screen would pause it
            let time = ExtraTime("Roll backup")
            defer { UIApplication.shared.isIdleTimerDisabled = false; time.end() }
            do {
                let meter = Meter { [weak self] d, t in Task { @MainActor in self?.moved(d, t) } }
                let (next, text) = try await job { meter.report($0, $1) }
                (self.stage, message) = (next, text)
            } catch {
                (self.stage, message) = (.idle, error is CancellationError ? nil : error.localizedDescription)
            }
        }
    }

    private func moved(_ d: Int64, _ t: Int64) { if isBusy, d >= done { (done, total) = (d, t) } }

    /// Off the main thread, and cancelled along with the caller.
    private static func off<T>(_ job: @escaping () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated) { try job() }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// Passes progress on a few times a second, not for each of thousands of files.
    private final class Meter {
        private var last = Date.distantPast
        private let tell: (Int64, Int64) -> Void
        init(_ tell: @escaping (Int64, Int64) -> Void) { self.tell = tell }
        func report(_ d: Int64, _ t: Int64) {
            guard d >= t || Date().timeIntervalSince(last) > 0.15 else { return }
            last = Date()
            tell(d, t)
        }
    }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

/// Imported frames whose photo in Photos hasn't been found yet: access may be off, or iCloud still bringing them down.
struct ImportedPhotos: Codable {
    var refs: [String: PhotoRef] = [:]
    var since = Date()
    /// How long to keep looking.
    static let patience: TimeInterval = 30 * 86_400

    private static func url(_ documents: URL) -> URL { documents.appendingPathComponent("ImportedPhotos.json") }

    static func load(from documents: URL) -> ImportedPhotos? {
        guard let data = try? Data(contentsOf: url(documents)), let all = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return all
    }

    func save(to documents: URL) {
        let url = Self.url(documents)
        if refs.isEmpty { try? FileManager.default.removeItem(at: url) }
        else { try? JSONEncoder().encode(self).write(to: url, options: .atomic) }
    }
}

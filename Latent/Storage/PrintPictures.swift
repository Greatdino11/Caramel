import ImageIO
import UIKit
import UniformTypeIdentifiers

/// The prints as pictures, at the sizes the screens need. Kept in memory while there's room; the roll's small ones also on disk (iOS may clear them),
/// because reading a whole print to show it an inch wide is what makes a long roll stutter.
final class PrintPictures: @unchecked Sendable {
    /// What the grid shows: this wide at two, three and five photos across, on the sharpest iPhone.
    static let grid = 660

    private struct Job {
        let url: URL, maxPixel: Int, key: String
        var waiting: [UUID: CheckedContinuation<UIImage?, Never>]
    }

    private let memory = NSCache<NSString, UIImage>()
    private let folder: URL
    private let lock = NSLock()
    private var jobs: [Job] = []                // the newest last: what's just come into sight goes first
    private var running: [String: Job] = [:]
    private var gaveUp: Set<UUID> = []
    private let atOnce = 4

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Prints", isDirectory: true)
        memory.totalCostLimit = 160 << 20
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    private func key(_ item: RollItem, _ maxPixel: Int) -> String { "\(item.url.lastPathComponent)-\(item.stamp)-\(maxPixel)" }

    /// The picture if it's at hand, so that a photo scrolled back to is there at once.
    func now(_ item: RollItem, _ maxPixel: Int) -> UIImage? { memory.object(forKey: key(item, maxPixel) as NSString) }

    func picture(_ item: RollItem, _ maxPixel: Int) async -> UIImage? {
        if let hit = now(item, maxPixel) { return hit }
        let me = UUID(), key = key(item, maxPixel), url = item.url
        return await withTaskCancellationHandler {
            await withCheckedContinuation { asked in
                lock.lock()
                if gaveUp.remove(me) != nil { lock.unlock(); asked.resume(returning: nil); return }
                if running[key] != nil { running[key]?.waiting[me] = asked }
                else if let i = jobs.firstIndex(where: { $0.key == key }) {
                    var job = jobs.remove(at: i)
                    job.waiting[me] = asked
                    jobs.append(job)
                } else { jobs.append(Job(url: url, maxPixel: maxPixel, key: key, waiting: [me: asked])) }
                lock.unlock()
                start()
            }
        } onCancel: { drop(me) }
    }

    /// Scrolled past before its turn came: nobody needs it.
    private func drop(_ me: UUID) {
        lock.lock()
        var asked: CheckedContinuation<UIImage?, Never>?
        if let i = jobs.firstIndex(where: { $0.waiting[me] != nil }) {
            asked = jobs[i].waiting.removeValue(forKey: me)
            if jobs[i].waiting.isEmpty { jobs.remove(at: i) }
        } else if let key = running.first(where: { $0.value.waiting[me] != nil })?.key {
            asked = running[key]?.waiting.removeValue(forKey: me)
        } else { gaveUp.insert(me) }                    // it hasn't got as far as asking
        lock.unlock()
        asked?.resume(returning: nil)
    }

    private func start() {
        lock.lock()
        guard running.count < atOnce, let job = jobs.popLast() else { lock.unlock(); return }
        running[job.key] = job
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let image = autoreleasepool { make(job.url, job.maxPixel) }
            if let image { memory.setObject(image, forKey: job.key as NSString, cost: Int(image.size.width * image.size.height) * 4) }
            lock.lock()
            let asked = running.removeValue(forKey: job.key)?.waiting ?? [:]
            lock.unlock()
            asked.values.forEach { $0.resume(returning: image) }
            start()
        }
        start()
    }

    private func make(_ url: URL, _ maxPixel: Int) -> UIImage? {
        guard maxPixel <= Self.grid, let small = file(for: url) else { return RollStore.downsample(url, maxPixel: maxPixel) }
        if FileManager.default.fileExists(atPath: small.path), let image = RollStore.downsample(small, maxPixel: maxPixel) { return image }
        guard let image = RollStore.downsample(url, maxPixel: Self.grid), let cg = image.cgImage else { return nil }
        Self.write(cg, to: small)
        return maxPixel == Self.grid ? image : RollStore.downsample(small, maxPixel: maxPixel) ?? image
    }

    /// Named after the print and when it was made, so one developed again gets a new picture.
    private func file(for url: URL) -> URL? {
        guard let made = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        return folder.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(Int(made.timeIntervalSince1970 * 1000)).jpg")
    }

    private static func write(_ image: CGImage, to url: URL) {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        if CGImageDestinationFinalize(out) { try? data.write(to: url, options: .atomic) }
    }

    func forget(_ item: RollItem) {
        for px in [200, 400, Self.grid, 900, 1000, 2000, 2400] { memory.removeObject(forKey: key(item, px) as NSString) }
    }

    /// Makes the small pictures that aren't there yet, one at a time and out of the way, and clears those of prints that are gone.
    func prepare(_ items: [RollItem]) async {
        let work = Task.detached(priority: .background) { [self] in
            var wanted = Set<String>()
            for item in items {
                guard !Task.isCancelled else { return }
                guard let small = file(for: item.url) else { continue }
                wanted.insert(small.lastPathComponent)
                guard !FileManager.default.fileExists(atPath: small.path) else { continue }
                autoreleasepool { if let cg = RollStore.downsample(item.url, maxPixel: Self.grid)?.cgImage { Self.write(cg, to: small) } }
                try? await Task.sleep(for: .milliseconds(30))
            }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}

import SwiftUI

/// A small print of one of the user's photos with the settings as they are, made again as they change. One at a time, and only the newest that's
/// asked for: what was asked for in between is skipped.
@MainActor @Observable
final class LookPrint {
    struct Job {
        /// The photo (nil: the test picture) and the film it goes on.
        var photo: RollItem?
        var film: FilmStock
        var options: DevelopOptions
    }

    private(set) var image: UIImage?
    /// The same photo without the film, for holding the print. Made once the settings rest.
    private(set) var plain: UIImage?
    /// The photo couldn't be printed, so that there's something to say.
    private(set) var failed = false
    /// This one is taking a while (Physical Gold works a film out grain by grain).
    private(set) var slow = false

    @ObservationIgnored private var next: Job?
    @ObservationIgnored private var working: Task<Void, Never>?
    @ObservationIgnored private let develop: (Job, _ plain: Bool) async throws -> UIImage
    @ObservationIgnored private var plainOf = ""

    init(develop: ((Job, Bool) async throws -> UIImage)? = nil) {
        if let develop { self.develop = develop } else {
            let tray = Tray()
            self.develop = { try await tray.print($0, plain: $1) }
        }
    }

    func show(_ job: Job) {
        next = job
        guard working == nil else { return }
        working = Task {
            while let job = next, !Task.isCancelled {
                next = nil
                let clock = Task { try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { slow = true } }
                defer { clock.cancel() }
                do { image = try await develop(job, false); failed = false } catch { if next == nil { failed = image == nil } }
                clock.cancel()
                guard next == nil else { continue }
                slow = false
                let key = Self.plainKey(job)
                if key != plainOf, let made = try? await develop(job, true) { plain = made; plainOf = key }
            }
            working = nil
        }
    }

    func stop() { next = nil; working?.cancel(); working = nil }

    /// The plain print stays the same until the photo, its shape or its border changes.
    private static func plainKey(_ job: Job) -> String {
        "\(job.photo?.id ?? "")|\(job.options.aspect?.rawValue ?? "")|\(job.options.frame.rawValue)|\(job.options.frame == .none ? "" : job.film.id)"
    }

    /// How the newest photo would come out if it were taken again now: the camera's settings, with what's the photo's own (its light, its crop).
    static func options(_ now: DevelopOptions, for recipe: DevelopOptions?, film: FilmStock) -> DevelopOptions {
        var o = now
        o.fullResolution = nil; o.customStock = nil
        if let recipe {
            o.date = recipe.date; o.exposure = recipe.exposure; o.dial = recipe.dial; o.pushPull = recipe.pushPull
            o.sceneReferred = recipe.sceneReferred; o.negativeFormat = recipe.negativeFormat; o.lightCast = recipe.lightCast
            o.flashFired = recipe.flashFired; o.processZero = recipe.processZero; o.focusDepth = recipe.focusDepth
            o.iso = recipe.iso; o.sceneEV = recipe.sceneEV; o.shutter = recipe.shutter
            if recipe.aspect == nil { o.aspect = nil }                             // a panorama, or brought in from Photos
            if recipe.aspect == o.aspect { o.cropShift = recipe.cropShift; o.crop = recipe.crop }
        } else {
            o.date = Calendar.current.startOfDay(for: .now); o.exposure = 0; o.dial = nil
        }
        // See `Darkroom.sampleOptions`: grain comes out coarser on a small print.
        if film.physical == nil { o.grainAmount *= 0.7 }
        return o
    }

    /// Does the work, and keeps the photo that's being printed.
    private actor Tray {
        private var kept: (id: String, scene: CIImage, depth: CIImage?)?

        func print(_ job: Job, plain: Bool) async throws -> UIImage {
            let id = job.photo?.id ?? "test"
            if kept?.id != id {
                let photo = job.photo, format = job.options.negativeFormat
                let scene = try await OnScreen.shared.run { try await Darkroom.shared.sampleScene(negative: photo?.negativeURL, format: format) }
                kept = (id, scene, photo.flatMap { CIImage(contentsOf: $0.depthURL, options: [.colorSpace: NSNull()]) })
            }
            guard let kept else { throw DarkroomError.decode }
            var options = job.options
            if plain {
                options.grainAmount = 0; options.halation = false; options.flareAmount = 0; options.strength = nil; options.crisp = nil
                options.expired = nil; options.scanner = nil; options.lightLeak = nil; options.portraitLens = nil
                options.dust = nil; options.dateStamp = false; options.frame = .none
            }
            let film = plain ? FilmStock.neutral : job.film
            let ready = options
            let print = try await OnScreen.shared.run { try await Darkroom.shared.quickPrint(kept.scene, stock: film, options: ready, depth: kept.depth) }
            guard plain, job.options.frame != .none else { return UIImage(cgImage: print) }
            // In the same border, so that the photo stays where it is.
            var border = job.options
            border.dust = nil; border.dateStamp = false
            return UIImage(cgImage: Finisher.finish(print, stock: job.film, options: border))
        }
    }
}

import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@Observable
@MainActor
final class AppModel {
    let camera = CameraController()
    let roll: RollStore

    /// Shots taken but not on the roll yet, so closing the app can't lose one.
    let shots: ShotStore

    /// Frames that still have to reach Photos, so a save that fails isn't forgotten.
    let owed: PhotosQueue
    @ObservationIgnored private let photos: PhotosDoor
    @ObservationIgnored private let bench: Bench

    init(roll: RollStore = RollStore(), photos: PhotosDoor = .library, bench: Bench = .real) {
        self.roll = roll
        self.photos = photos
        self.bench = bench
        let documents = roll.folderURL.deletingLastPathComponent()
        shots = ShotStore(folder: documents.appendingPathComponent("Undeveloped", isDirectory: true))
        owed = PhotosQueue(folder: documents.appendingPathComponent("ForPhotos", isDirectory: true))
        leftovers = Self.temporaryFiles()
    }
    @ObservationIgnored private(set) lazy var backup = RollBackup(app: self)
    let prefs = Preferences()
    @ObservationIgnored let stage = PhotoStage()
    let sheets = SheetPrinter()
    let level = LevelMonitor()
    let location = LocationProvider()
    let orientation = DeviceOrientation()
    /// Mirrors deletions made in the Photos app back onto the roll.
    @ObservationIgnored private(set) lazy var photosSync = PhotosSync(roll: roll)

    var exposure: Double = 0 {
        didSet { if !camera.isSimulated { camera.setExposureBias(Float(exposure)) } }
    }
    var flash: FlashSetting = .off
    /// Portrait mode: capture depth so the background can be blurred (now and when re-developing).
    private(set) var portrait = false

    /// A panorama or long exposure is under way: the camera mustn't change underneath it.
    var captureBusy: Bool { pano != nil || exposing != nil }

    func togglePortrait() {
        guard !captureBusy else { return }
        let want = !portrait
        if want, prefs.zeroProcess || prefs.highResolution || prefs.shutter > 0 {
            show("Portrait uses normal capture: Zero, 48MP and slow shutter pause until it's off")
        }
        portrait = want
        Task {
            let ok = await camera.setPortrait(want)
            if want && !ok {
                portrait = false
                show("Portrait isn't available on this camera")
            }
        }
    }
    /// Photos on their way to the roll: at the camera, waiting on disk for their turn, or being developed.
    private(set) var developingCount = 0
    /// A shot left over from before is being developed. New shots go first.
    private(set) var developingKept = false
    /// How many shots from before are still to be developed now.
    private(set) var keptLeft = 0
    var isDeveloping: Bool { developingCount > 0 || developingKept }
    /// Every photo that's still to come up.
    var stillToCome: Int { developingCount + keptLeft }
    private(set) var shutterTick = 0
    /// Counts the frames that have been exposed: up at the press, or at the end of a long exposure.
    private(set) var exposed = 0
    /// The most recently developed frame, used to play the reveal on the roll thumbnail.
    private(set) var lastDeveloped: RollItem?
    /// A freshly developed frame waiting for its full-screen reveal.
    var reveal: RollItem?
    /// The newest photo, once it's been seen in the roll: coming up there was its reveal.
    @ObservationIgnored private var seenInRoll: String?

    /// The roll has shown this photo. If it's the newest, it doesn't come up a second time over the camera.
    func sawInRoll(_ id: String) {
        guard id == lastDeveloped?.id else { return }
        seenInRoll = id
        if reveal?.id == id { reveal = nil }
    }
    var errorMessage: String?
    /// Photos being brought in from the library: how many are developed, of how many.
    struct Importing: Equatable { var done = 0; var of: Int }
    private(set) var importing: Importing?
    @ObservationIgnored private var importWork: Task<Void, Never>?
    /// What the camera is saying (e.g. a Photos save that failed). See `show`.
    private(set) var notice: String?
    /// How long the most recent frame took to develop.
    private(set) var lastDevelopSeconds: Double?
    /// Frames held in memory at once (about 25 MB each in ProRAW): the one being developed, and the others on their way from the camera to
    /// disk. Any number more can wait there.
    static let maxPending = 3
    /// At 48MP a frame is about 75 MB: one being developed, one coming from the camera.
    var maxPending: Int { prefs.highResolution ? 2 : Self.maxPending }

    /// The roll or settings is covering the viewfinder: the sensor and sensors-for-UI can rest.
    var viewfinderCovered = false { didSet { updateSensors() } }
    var isActive = true {
        didSet {
            updateSensors()
            if isActive && !oldValue { photosSync.refresh(); checkExpiry() }   // catch deletions made while we were away
            flushPhotos()       // leaving: bring edited frames up to date in Photos; returning: retry any left behind
            let back = isActive && !oldValue
            Task {
                if back { await developKeptShots() }
                await sendOwedToPhotos()
                if back { await findImportedPhotos() }       // access may have just been given
            }
        }
    }

    func launch() async {
        clearLeftovers()
        resumeEdits()               // first, before a frame can be changed again
        checkExpiry()
        let remind = prefs.remindExpiry
        Task { if remind { _ = await AppExpiry.setReminder(true, ask: false) } }
        Feedback.start()
        camera.setHighResolution(prefs.highResolution)
        camera.setLensLock(prefs.lockLens)
        camera.setZero(prefs.zeroProcess)
        camera.setSlowShutter(prefs.shutter)
        await camera.start()
        camera.startMetering()
        RemoteShutter.shared.start(self)
        photosSync.onRemoved = { [weak self] n in
            self?.show("\(n) photo\(n == 1 ? "" : "s") left the roll because \(n == 1 ? "it was" : "they were") deleted in Photos. Put \(n == 1 ? "it" : "them") back in Settings ▸ Deleted photos.")
        }
        updateSensors()
        photosSync.refresh()
        Task {
            await developKeptShots()            // shots the app was closed on
            await sendOwedToPhotos()            // saves to Photos that didn't happen
            await recoverLostPrints()           // then updates Photos too
            await findImportedPhotos()
        }
        #if DEBUG || DEVTOOLS
        Task { await importDebugFiles() }
        Task { await redevelopFromMac() }
        #endif
        let styles = prefs.stylesInPhotos
        Task { await Darkroom.shared.setStylesInPhotos(styles) }
        orientation.start()
        // Build the look tables in the background so the first frame on each stock develops quickly.
        let stocks = FilmStock.camera
        let expandSDR = camera.isSimulated
        Task.detached(priority: .background) { await Darkroom.shared.prewarm(stocks, expandSDR: expandSDR) }
    }

    func updateSensors() {
        let live = isActive && !viewfinderCovered
        if !live {
            // A self-timer shouldn't fire into a covered or backgrounded camera, and a long exposure keeps what it
            // has rather than failing when the app leaves the screen.
            if countdownTask != nil { countdownTask?.cancel(); countdownTask = nil; countdown = nil }
            if exposing != nil { camera.finishExposureEarly() }
        }
        // The roll was opened before the camera got to every press; or it's a quick look at the roll and back: it's still running.
        camera.setRunning(live || (isActive && toTake > 0), stopAfter: isActive ? 3 : 0)
        location.setActive(live && prefs.saveLocation)
        // The level, and the light on the caramel: that's left out when the battery is being saved.
        if live, prefs.showLevel || (!Motion.isReduced && !ProcessInfo.processInfo.isLowPowerModeEnabled) { level.start() } else { level.stop() }
    }

    // MARK: capture

    /// A long exposure in progress: how far through it is (0…1), and how long it is.
    private(set) var exposing: Double?
    private(set) var exposingSeconds: Double = 0

    /// Self-timer: 0 (off), 3 or 10 seconds.
    var timerSeconds = 0
    /// Seconds left on a running self-timer.
    private(set) var countdown: Int?
    /// What the running self-timer started from (the watch sets its own).
    private(set) var countdownTotal = 0
    @ObservationIgnored private var countdownTask: Task<Void, Never>?

    /// The shutter: starts the self-timer when one is set (pressing again cancels it), otherwise shoots.
    /// `timer` overrides the self-timer for this press (the watch remote sends its own).
    func capture(timer: Int? = nil) {
        // During a long exposure the shutter is STOP: finish now, keeping what's exposed.
        if exposing != nil {
            camera.finishExposureEarly()
            Feedback.selection()
            return
        }
        let seconds = timer ?? timerSeconds
        if countdownTask != nil {
            countdownTask?.cancel(); countdownTask = nil; countdown = nil
            Feedback.selection()
            return
        }
        guard seconds > 0 else { fire(); return }
        countdownTotal = seconds
        countdownTask = Task {
            for left in stride(from: seconds, through: 1, by: -1) {
                countdown = left
                Feedback.selection()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            countdownTask = nil
            fire()
        }
    }

    private func fire() {
        guard exposing == nil else { return }
        guard camera.isReady else { fireOnceAwake(); return }
        if prefs.panoMode {
            guard pano?.capturing != true else { refuse(); return }
            shutterTick += 1
            Feedback.shutter()
            panoShot()
            return
        }
        guard unsaved < hands.width else {
            refuse("This iPhone is full. Make some room, and Caramel can take more photos.")
            return
        }
        shutterTick += 1
        Feedback.shutter(slow: max(portrait ? 0 : prefs.shutter, camera.meter.shutter) > 1.0 / 60)
        shoot(stock: prefs.film, saveToPhotos: prefs.saveToPhotos)
    }

    /// The camera takes a moment to wake (the app just opened, or the roll just closed). A press in that moment counts.
    private func fireOnceAwake() {
        guard camera.status == .idle || camera.status == .running, isActive, !viewfinderCovered else { refuse(); return }
        Task {
            for _ in 0..<40 where !camera.isReady { try? await Task.sleep(for: .milliseconds(50)) }
            if camera.isReady { fire() } else { refuse("The camera isn't ready yet. Try again in a moment.") }
        }
    }

    /// Counts the times the shutter was pressed and couldn't do anything, so that it can show it.
    private(set) var refusals = 0

    private func refuse(_ why: String? = nil) {
        refusals += 1
        Feedback.refused()
        if let why { show(why) }
    }

    func currentOptions(for stock: FilmStock) -> DevelopOptions {
        var o = DevelopOptions(
            aspect: prefs.aspect,
            grainAmount: prefs.grainAmount,
            halation: prefs.halation,
            flareAmount: prefs.flareAmount,
            dateStamp: prefs.dateStamp,
            frame: prefs.frameStyle,
            date: Date()
        )
        o.setDial(exposure, bySensor: !camera.isSimulated)
        o.strength = 1
        o.customStock = snapshot(of: stock)
        if prefs.highResolution && !prefs.zeroProcess { o.fullResolution = true }
        if prefs.lightLeak > 0 { o.lightLeak = prefs.lightLeak }
        if portrait { o.portraitLens = prefs.portraitLens; o.blurAmount = prefs.blurAmount }
        if prefs.dust { o.dust = true }
        if prefs.expired > 0.01 { o.expired = prefs.expired }
        o.scanner = prefs.scanner
        return o
    }

    /// The camera and the darkroom, as the shutter uses them. Tests put their own in their place.
    struct Bench {
        var expose: @MainActor (CameraController, FlashSetting, CLLocation?, _ shutter: Double) async throws -> CapturedFrame
        var develop: @MainActor (CapturedFrame, FilmStock, DevelopOptions) async throws -> DevelopResult

        static let real = Bench(expose: { try await $0.capture(flash: $1, location: $2, shutter: $3) },
                                develop: { try await Darkroom.shared.develop($0, stock: $1, options: $2) })
    }

    /// Shots waiting for the darkroom, in the order they were taken.
    @ObservationIgnored private let line = WaitingLine()
    /// New frames waiting to go to Photos.
    @ObservationIgnored private let toPhotos = WaitingLine()
    /// Room in memory for frames on their way from the camera to disk. The one being developed has its own.
    @ObservationIgnored private let hands = WaitingLine(width: maxPending - 1)
    /// Shots that couldn't be put on disk (no room): they stay in memory until they're developed.
    @ObservationIgnored private var unsaved = 0
    /// Presses the camera hasn't answered yet.
    @ObservationIgnored private var toTake = 0

    /// Takes a photo with everything set as it is now, and develops it after the ones taken before it.
    @discardableResult
    private func shoot(stock: FilmStock, saveToPhotos: Bool) -> Task<Void, Never> {
        let options = currentOptions(for: stock)
        let shot = newShot(stock: stock, options: options, saveToPhotos: saveToPhotos, keepOriginal: prefs.saveOriginal)
        let fix = prefs.saveLocation ? location.current : nil
        let flash = flash, trails = prefs.trails
        let shutter = portrait ? 0 : prefs.shutter      // portrait captures normally (as its notice says)
        // Longer than one frame can expose: stack frames for the whole time.
        let long = shutter > camera.maxSingleExposure + 0.001
        if long { exposingSeconds = shutter; exposing = 0 } else { exposed += 1 }
        hands.width = maxPending - 1
        hands.join(shot.base); line.join(shot.base)
        developingCount += 1; toTake += 1

        return Task {
            await hands.turn(shot.base)
            var frame: CapturedFrame?
            do {
                frame = long
                    ? try await camera.captureStack(seconds: shutter, trails: trails, location: fix) { p in
                        Task { @MainActor in if self.exposing != nil { self.exposing = p } }
                    }
                    : try await bench.expose(camera, flash, fix, shutter)
            } catch {
                errorMessage = isActive ? error.localizedDescription : "Caramel left the screen before the camera got to your last photo, so it wasn't taken."
            }
            Feedback.shutterClosed()
            if long { exposing = nil; if frame != nil { exposed += 1 } }
            toTake -= 1
            if toTake == 0, viewfinderCovered { updateSensors() }

            var new: OwedFrame?
            if frame != nil {
                // On disk before anything else: from here on, closing the app can't lose it.
                let time = ExtraTime("Keep a shot")
                let kept = await store(shot, frame)
                time.end()
                if kept, !line.isServed(shot.base) {
                    frame = nil                         // it waits on disk
                    hands.leave(shot.base)
                    await line.turn(shot.base)
                } else {
                    if !kept { unsaved += 1 }
                    await line.turn(shot.base)
                    if !kept { unsaved -= 1 }
                    hands.leave(shot.base)
                }
                do { new = try await finish(shot, frame, stock: stock, options: options) } catch {
                    errorMessage = kept
                        ? "This photo couldn't be developed: \(error.localizedDescription)\n\nIt's kept safe, and Caramel will try again."
                        : "This photo is lost. This iPhone is full, so it couldn't be kept, and it couldn't be developed: \(error.localizedDescription)"
                }
                frame = nil
            } else { hands.leave(shot.base) }
            atWork.remove(shot.base)
            developingCount -= 1
            line.leave(shot.base)
            await sendInTurn(new)
        }
    }

    // MARK: kept shots

    /// Shots being developed right now, by the name they're kept under.
    @ObservationIgnored private var atWork: Set<String> = []

    private func newShot(stock: FilmStock, options: DevelopOptions, saveToPhotos: Bool, keepOriginal: Bool) -> ShotStore.Shot {
        let base = roll.newBase(for: options.date, taken: atWork)
        atWork.insert(base)
        return ShotStore.Shot(base: base, stock: stock, options: options, saveToPhotos: saveToPhotos, keepOriginal: keepOriginal)
    }

    /// Whether the shot is safely on disk. If not (no room), it's still developed from memory.
    private func store(_ shot: ShotStore.Shot, _ frame: CapturedFrame?) async -> Bool {
        guard let frame else { return false }
        do { try await shots.save(shot, frame: frame); return true } catch { return false }
    }

    /// Develops a shot, puts it on the roll, and lets go of the kept copy. No `frame`: it's read back from disk. `late`: a shot
    /// from before, which arrives quietly. Only the last one taken gets the reveal and the film-advance feel. Returns what
    /// Photos should get, if saving there was on when the shot was taken.
    private func finish(_ shot: ShotStore.Shot, _ held: CapturedFrame?, stock: FilmStock, options: DevelopOptions,
                        late: Bool = false) async throws -> OwedFrame? {
        let frame: CapturedFrame
        if let held { frame = held } else { frame = try await shots.frame(shot.base) }
        var seconds = 0.0
        let result = try await OnScreen.shared.run {
            let started = Date()
            defer { seconds = Date().timeIntervalSince(started) }
            return try await bench.develop(frame, stock, options)
        }
        lastDevelopSeconds = seconds
        let item: RollItem
        do { item = try roll.add(result, stock: stock, base: shot.base) } catch {
            await shots.setTries(0, for: shot.base)     // it developed; there was no room. Keep trying.
            throw error
        }
        if !late { lastDeveloped = item }
        // Noted before the kept shot goes, so there's no moment at which closing the app forgets Photos.
        var new: OwedFrame?
        if shot.saveToPhotos {
            new = await owe(item, copy: result.photosCopy, original: shot.keepOriginal ? frame.originalData : nil,
                            location: frame.location, date: result.options.date)
        }
        await shots.remove(shot.base)
        if !late, !line.hasAnyone(after: shot.base) {
            Feedback.advance()
            if prefs.reveals(first: FirstPhoto.isIt(item, on: roll)), seenInRoll != item.id { reveal = item }
        }
        return new
    }

    // MARK: frames owed to Photos

    /// A frame on its way to Photos, with its copies still in memory.
    private struct OwedFrame {
        let entry: PhotosQueue.Entry
        var copy: Data?, original: Data?
        let noted: Bool                              // on disk too, so it can be tried again
    }

    /// How many frames are waiting to reach Photos (for Settings).
    private(set) var owedToPhotos = 0
    /// Access to Photos is off and the user hasn't been told: the camera screen offers to open Settings.
    var tellPhotosIsOff = false
    @ObservationIgnored private var remindedPhotosIsOff = false
    static let toldPhotosIsOffKey = "toldPhotosIsOff"

    /// Frames being handed to Photos right now, by base name: never the same one twice at once.
    @ObservationIgnored private var handingOver: Set<String> = []
    @ObservationIgnored private var sendingOwed = false

    var photosIsOff: Bool { photos.isRefused() }

    /// iOS is about to ask about Photos for the first time, for a photo that goes there by itself: the camera says why, and iOS asks after that.
    private(set) var explainPhotos = false
    @ObservationIgnored private var untilExplained: [CheckedContinuation<Void, Never>] = []

    private func explainPhotosFirst() async {
        explainPhotos = true
        await withCheckedContinuation { untilExplained.append($0) }
    }

    func photosExplained() {
        explainPhotos = false
        let waiting = untilExplained
        untilExplained = []
        for one in waiting { one.resume() }
    }

    /// Notes on disk that a frame has to reach Photos. `copy` is the one made for Photos (Styles can be changed there; a
    /// portrait can be re-focused); it isn't used when the original goes underneath the print.
    private func owe(_ item: RollItem, copy: Data?, original: Data?, location: CLLocation?, date: Date) async -> OwedFrame {
        let entry = PhotosQueue.Entry(base: item.base, date: date, printMade: roll.printMade(item), location: location)
        let copy = original == nil ? copy : nil
        let noted: Bool
        do { try await owed.add(entry, print: copy, original: original); noted = true } catch { noted = false }
        return OwedFrame(entry: entry, copy: copy, original: original, noted: noted)
    }

    /// Hands one frame to Photos and links the two. False if there was nothing to do (already there, or being handed
    /// over). Throws if Photos didn't take it; then it's still owed.
    @discardableResult
    private func handOver(_ entry: PhotosQueue.Entry, copy: Data? = nil, original: Data? = nil) async throws -> Bool {
        let base = entry.base
        guard handingOver.insert(base).inserted else { return false }
        defer { handingOver.remove(base) }
        let time = ExtraTime("Save to Photos")
        defer { time.end() }

        if photos.isUndecided() { await explainPhotosFirst() }
        try await photos.authorize()
        guard let item = roll.item(id: base), roll.photosID(for: item) == nil else { await owed.remove(base); return false }
        let made = roll.printMade(item)
        var original = original
        if original == nil { original = await owed.original(base) }
        let added: PhotoLibrary.Added
        if let id = await owed.expected(base), photos.exists(id) {
            // Photos made it last time, but the app was closed before linking it. The print may not be on top yet.
            added = .init(id: id, finished: original == nil)
        } else {
            var print: Data?
            if original == nil, Self.same(made, entry.printMade) {
                print = copy
                if print == nil { print = await owed.print(base) }
            }
            let recipe = (try? JSONEncoder().encode(roll.recipe(for: item))) ?? Data()
            let queue = owed
            added = try await photos.add(print ?? Data(contentsOf: item.url), original, recipe, entry.location, entry.date) {
                queue.expect($0, for: base)
            }
        }
        // As the frame is by now: it may have been deleted, or re-developed, while Photos was busy.
        if let now = roll.item(id: base) {
            roll.setPhotosID(added.id, for: now)
            if !added.finished || !Self.same(roll.printMade(now), made) { roll.markPhotosStale(now) }
        } else { roll.setPhotosID(added.id, forTrashed: base) }
        await owed.remove(base)
        UserDefaults.standard.removeObject(forKey: Self.toldPhotosIsOffKey)
        flushPhotos([base])
        return true
    }

    private static func same(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.timeIntervalSince(b)) < 0.001
    }

    /// Saves a new frame to Photos after the ones before it. The copies of one that has to wait are on disk, so they needn't be in memory.
    private func sendInTurn(_ new: OwedFrame?) async {
        guard var new else { return }
        let base = new.entry.base
        toPhotos.join(base)
        defer { toPhotos.leave(base) }
        if !toPhotos.isServed(base) {
            if new.noted { new.copy = nil; new.original = nil }
            await toPhotos.turn(base)
        }
        await sendToPhotos(new)
    }

    /// Saves a new frame to Photos (nil: that was off when it was taken).
    private func sendToPhotos(_ new: OwedFrame?) async {
        guard let new else { return }
        do { try await handOver(new.entry, copy: new.copy, original: new.original) } catch {
            await countOwed()
            if !new.noted {
                show("Saved on the roll, but not to Photos: \(error.localizedDescription)")
            } else if photosIsOff {
                sayPhotosIsOff()
            } else {
                show("On the roll. Photos didn't take it yet, so Caramel will try again.")
            }
        }
    }

    /// The first time, an alert with a way to turn it on; after that, a reminder once each time the app is opened.
    private func sayPhotosIsOff() {
        let d = UserDefaults.standard
        if !d.bool(forKey: Self.toldPhotosIsOffKey) {
            d.set(true, forKey: Self.toldPhotosIsOffKey)
            tellPhotosIsOff = true
        } else if !remindedPhotosIsOff {
            show("On the roll, but not in Photos: access is off. See Settings.")
        }
        remindedPhotosIsOff = true
    }

    /// The frames owed, oldest first. One no longer on the roll isn't owed any more.
    @discardableResult
    private func countOwed() async -> [PhotosQueue.Entry] {
        var due: [PhotosQueue.Entry] = []
        for entry in await owed.waiting() where !handingOver.contains(entry.base) {
            if let item = roll.item(id: entry.base) {
                if roll.photosID(for: item) == nil { due.append(entry) } else { await owed.remove(entry.base) }   // just saved
            } else if !roll.items.isEmpty { await owed.remove(entry.base) }   // an empty roll may just not have loaded
        }
        owedToPhotos = due.count
        return due
    }

    /// For Settings: brings `owedToPhotos` and `behindInPhotos` up to date, and returns the room the waiting copies take.
    func owedSize() async -> Int64 {
        behindInPhotos = roll.photosStaleItems().count
        await countOwed()
        return await owed.size()
    }

    /// Tries again to save the frames that didn't reach Photos. Returns what went wrong, if anything did.
    @discardableResult
    func sendOwedToPhotos() async -> String? {
        guard !sendingOwed else { return nil }
        sendingOwed = true
        defer { sendingOwed = false }
        let due = await countOwed()
        guard !due.isEmpty, !photosIsOff else { return nil }
        var done = 0
        var problem: String?
        for entry in due {                                  // one at a time, to bound memory
            guard await owed.has(entry.base) else { continue }
            do { if try await handOver(entry) { done += 1 } } catch { problem = error.localizedDescription }
            if photosIsOff { break }
        }
        await countOwed()
        if done > 0 { show("Added \(done) waiting photo\(done == 1 ? "" : "s") to Photos") }
        return problem
    }

    /// The user doesn't want the waiting frames in Photos after all. They stay on the roll.
    func forgetOwed() async {
        for entry in await countOwed() { await owed.remove(entry.base) }
        await countOwed()
    }

    // MARK: expiry

    /// This copy of the app stops opening soon: the camera screen says so, once a day.
    var tellExpiry: Date?

    private func checkExpiry() {
        let d = UserDefaults.standard, key = "toldExpiry"
        guard AppExpiry.shouldTell(AppExpiry.date, told: d.object(forKey: key) as? Date) else { return }
        d.set(Date(), forKey: key)
        tellExpiry = AppExpiry.date
    }

    // MARK: backups

    /// Copies handed to Photos, packed rolls and sheets made to share, left in temporary storage by an earlier run that
    /// was closed in the middle. Listed before this run makes any of its own.
    @ObservationIgnored private let leftovers: [URL]

    private static func temporaryFiles() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("render.") || $0.lastPathComponent.hasPrefix("Caramel ") || $0.lastPathComponent.hasPrefix("Latent ") }
    }

    private func clearLeftovers() {
        let old = leftovers
        Task.detached(priority: .background) { for f in old { try? FileManager.default.removeItem(at: f) } }
    }

    /// What a roll file carries besides the frames' files.
    func aboutRoll() async -> RollArchive.About {
        var links: [String: String] = [:]
        for item in roll.items { if let id = roll.photosID(for: item), !id.isEmpty { links[item.base] = id } }
        let names = await photos.cloudNames(Array(links.values)), behind = Set(roll.photosStaleItems().map(\.base))
        let refs = links.map { ($0, PhotoRef(id: $1, cloud: names[$1], behind: behind.contains($0))) }
        return RollArchive.About(photos: Dictionary(uniqueKeysWithValues: refs), dayNames: prefs.dayNames)
    }

    /// After a roll file's frames are in: its stocks, day names and links to Photos. Returns what happened, to show.
    func tookIn(_ new: RollArchive.Imported) async -> String {
        roll.reload()
        // Stocks the roll was shot on that this phone doesn't have yet.
        if let stocks = new.stocks, let customs = try? CustomStock.tolerantList(from: stocks) {
            for c in customs where !prefs.customStocks.contains(where: { $0.id == c.id }) { prefs.save(c) }
        }
        prefs.dayNames.merge(new.about?.dayNames ?? [:]) { mine, _ in mine }
        let text = new.frames > 0 ? "Added \(new.frames) photo\(new.frames == 1 ? "" : "s")."
            : new.added > 0 ? "Added \(new.added) missing file\(new.added == 1 ? "" : "s")." : "Nothing new to add."

        let refs = (new.about?.photos ?? [:]).filter { base, _ in roll.item(id: base).map { roll.photosID(for: $0) == nil } ?? false }
        guard !refs.isEmpty else { return text }
        let documents = roll.folderURL.deletingLastPathComponent()
        var waiting = ImportedPhotos.load(from: documents) ?? ImportedPhotos()
        waiting.refs.merge(refs) { _, new in new }
        waiting.since = Date()
        waiting.save(to: documents)
        try? await photos.authorize()
        guard await findImportedPhotos() != nil else {
            return text + " \(refs.count) \(refs.count == 1 ? "was" : "were") in Photos too. Allow Caramel full access to Photos in iOS Settings, or saving them again makes copies."
        }
        let found = refs.keys.filter { roll.item(id: $0).map { roll.photosID(for: $0) != nil } ?? false }.count
        return found == refs.count ? text + " Linked to \(found == 1 ? "its copy" : "their copies") in Photos."
            : text + " Found \(found) of their \(refs.count) copies in Photos."
    }

    /// Links imported frames to the photos they had, so saving or re-developing updates those instead of adding copies.
    /// Returns how many it found, or nil if Latent can't see all of Photos to tell.
    @discardableResult
    func findImportedPhotos() async -> Int? {
        let documents = roll.folderURL.deletingLastPathComponent()
        guard let asked = ImportedPhotos.load(from: documents), !roll.items.isEmpty else { return 0 }
        guard let found = await photos.find(asked.refs) else { return nil }
        // As it is by now: an import may have added to it while Photos was looking.
        guard var waiting = ImportedPhotos.load(from: documents) else { return 0 }
        var linked = 0
        var taken = Set(roll.items.compactMap { roll.photosID(for: $0) })       // never two frames on one photo
        for (base, ref) in waiting.refs {
            guard let item = roll.item(id: base) else { continue }          // deleted: it may be put back
            if roll.photosID(for: item) == nil, !handingOver.contains(base) {
                guard let id = found[base] else { continue }
                if taken.insert(id).inserted {
                    roll.setPhotosID(id, for: item)
                    if ref.behind { roll.markPhotosStale(item) }
                    linked += 1
                }
            }
            waiting.refs[base] = nil
        }
        if Date().timeIntervalSince(waiting.since) > ImportedPhotos.patience { waiting.refs = [:] }
        waiting.save(to: documents)
        return linked
    }

    // MARK: finishing kept shots

    /// Shots waiting to be developed, not counting any in progress.
    func waitingShots() async -> Int { await shots.waiting().filter { !atWork.contains($0.base) }.count }

    /// Develops shots an earlier run of the app didn't finish. `again`: also the ones it has given up on.
    func developKeptShots(again: Bool = false) async {
        guard !lookingForKept else { return }
        lookingForKept = true
        defer { lookingForKept = false }
        var due: [(shot: ShotStore.Shot, tries: Int)] = []
        for shot in await shots.waiting() where !atWork.contains(shot.base) {
            // Closed between putting the frame on the roll and letting go of the shot: only Photos may still need it.
            if let item = roll.item(id: shot.base) {
                if shot.saveToPhotos, roll.photosID(for: item) == nil, await !owed.has(shot.base) {
                    let frame = try? await shots.frame(of: shot)
                    _ = await owe(item, copy: nil, original: shot.keepOriginal ? frame?.originalData : nil,
                                  location: frame?.location, date: shot.options.date)
                }
                await shots.remove(shot.base)
                continue
            }
            let tries = again ? 0 : await shots.tries(shot.base)
            if tries < ShotStore.maxTries { due.append((shot, tries)) }     // the others are in Settings until the user tries again
        }
        var done = 0, stuck = 0
        defer { keptLeft = 0 }
        for (i, (shot, tries)) in due.enumerated() {
            keptLeft = due.count - i
            while developingCount > 0 { try? await Task.sleep(for: .milliseconds(300)) }
            guard !atWork.contains(shot.base), await shots.has(shot.base) else { continue }  // finished while this waited its turn
            do {
                let new = try await developKept(shot, tries: tries)
                done += 1
                await sendInTurn(new)
            } catch { stuck += 1 }
        }
        if stuck > 0 {
            show("\(stuck) photo\(stuck == 1 ? "" : "s") couldn't be developed yet. \(stuck == 1 ? "It's" : "They're") safe: see the top of Settings.")
        } else if done > 0 {
            show(done == 1 ? "Developed a photo that was waiting" : "Developed \(done) photos that were waiting")
        }
    }

    private func developKept(_ shot: ShotStore.Shot, tries: Int) async throws -> OwedFrame? {
        atWork.insert(shot.base)
        line.join(shot.base)
        defer { atWork.remove(shot.base); line.leave(shot.base); developingKept = false }
        await line.turn(shot.base)
        developingKept = true
        await shots.setTries(tries + 1, for: shot.base)     // before trying: if this crashes the app, it still counts
        let options = shot.options
        guard let stock = DevelopOptions.resolveStock(stockID: shot.stockID, recipe: options) else { throw DarkroomError.missingStock }
        return try await finish(shot, nil, stock: stock, options: options, late: true)
    }
    @ObservationIgnored private var lookingForKept = false

    // MARK: panorama

    /// Shots of a panorama in progress.
    struct PanoShots {
        var scenes: [CIImage] = []
        var ghost: UIImage?
        var sceneReferred = true
        var focal35: Double?
        var metadata: [String: Any] = [:]
        var location: CLLocation?
        var lightCast: [Double]?                    // the light's own colour (RAW), which a stitched image no longer tells
        var capturing = false
    }
    private(set) var pano: PanoShots?

    func panoShot() {
        if pano == nil { pano = PanoShots() }
        guard pano?.capturing == false, (pano?.scenes.count ?? 0) < Panorama.maxFrames else { return }
        pano?.capturing = true
        let fix = prefs.saveLocation ? location.current : nil
        // Lock exposure, white balance and focus on what the first shot sees, before it's taken (the lock and the
        // capture run in order on the camera's queue), so every frame matches.
        let first = pano?.scenes.isEmpty == true
        if first { camera.lockForPanorama(true) }
        Task {
            do {
                let frame = try await camera.capture(flash: .off, location: fix)
                if first {
                    pano?.metadata = frame.metadata; pano?.location = fix
                    let exif = frame.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
                    pano?.focal35 = (exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber)?.doubleValue
                        ?? (camera.isSimulated ? nil : 26)
                }
                let (scene, referred, cast) = try await OnScreen.shared.run { try await Darkroom.shared.panoScene(of: frame, light: first) }
                let ghost = await Darkroom.shared.panoGhost(scene).map { UIImage(cgImage: $0) }
                guard pano != nil else { return }          // cancelled meanwhile
                pano?.scenes.append(scene); pano?.sceneReferred = referred; pano?.ghost = ghost
                if first { pano?.lightCast = cast }
                pano?.capturing = false
                Feedback.advance()
                if (pano?.scenes.count ?? 0) >= Panorama.maxFrames { finishPanorama() }
            } catch {
                if pano?.scenes.isEmpty == true {
                    // Nothing taken yet: leave panorama-in-progress (and its locks) rather than strand the camera.
                    pano = nil
                    camera.lockForPanorama(false)
                } else {
                    pano?.capturing = false
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Stitches and develops the panorama.
    func finishPanorama() {
        guard let taken = pano, taken.scenes.count >= 2, !taken.capturing else { return }
        pano?.capturing = true                     // stitching: shots stay until it works
        let stock = prefs.film
        var options = currentOptions(for: stock)
        options.aspect = nil; options.cropShift = nil; options.crop = nil; options.portraitLens = nil
        options.lightCast = taken.lightCast
        let shot = newShot(stock: stock, options: options, saveToPhotos: prefs.saveToPhotos, keepOriginal: false)
        developingCount += 1
        line.join(shot.base)
        Task {
            defer { developingCount -= 1; atWork.remove(shot.base); line.leave(shot.base) }
            await line.turn(shot.base)
            do {
                let frame = try await OnScreen.shared.run {
                    try await Darkroom.shared.stitch(taken.scenes, sceneReferred: taken.sceneReferred, focal35: taken.focal35,
                                                     metadata: taken.metadata, location: taken.location)
                }
                _ = await store(shot, frame)
                let new = try await finish(shot, frame, stock: stock, options: options)
                pano = nil                         // releases the shots
                camera.lockForPanorama(false)
                line.leave(shot.base)
                await sendInTurn(new)
            } catch {
                // Keep every shot: take another (overlapping more) and tap DONE again, or CANCEL.
                await shots.remove(shot.base)      // they're still here, so this attempt isn't needed
                pano?.capturing = false
                errorMessage = error.localizedDescription + "\n\nYour shots are kept: add another overlapping shot and tap Done, or Cancel."
            }
        }
    }

    func cancelPanorama() {
        pano = nil
        camera.lockForPanorama(false)
    }

    /// What the camera adds to its photos that one brought in only gets if it's asked for.
    struct ImportExtras: OptionSet {
        let rawValue: Int
        static let border = ImportExtras(rawValue: 1), leak = ImportExtras(rawValue: 2), dust = ImportExtras(rawValue: 4), date = ImportExtras(rawValue: 8)
    }

    /// The ones that are on in the camera.
    var cameraExtras: ImportExtras {
        var on: ImportExtras = []
        if prefs.frameStyle != .none { on.insert(.border) }
        if prefs.lightLeak > 0 { on.insert(.leak) }
        if prefs.dust { on.insert(.dust) }
        if prefs.dateStamp { on.insert(.date) }
        return on
    }

    /// How a photo from the library is developed: as the camera would, but at its own exposure, and without what's added to the camera's own photos.
    func importOptions(for stock: FilmStock, with extras: ImportExtras, size: CGSize, date: Date?) -> DevelopOptions {
        var options = currentOptions(for: stock)
        if !extras.contains(.border) { options.frame = .none }
        if !extras.contains(.leak) { options.lightLeak = nil }
        if !extras.contains(.dust) { options.dust = nil }
        if !extras.contains(.date) { options.dateStamp = false }
        // Phone-shaped (4:3) photos go into a 35 mm 3:2 frame; squares, wides and panoramas keep theirs.
        // The negative keeps the whole picture, so re-developing can still change the frame.
        let ratio = max(size.width, size.height) / max(1, min(size.width, size.height))
        options.aspect = ratio > 1.25 && ratio < 1.45 ? .r3x2 : nil
        options.setDial(0, bySensor: true)          // the dial is for the camera
        options.date = date ?? Date()               // date stamp shows when it was taken
        return options
    }

    /// Brings photos in; it goes on if the roll is closed. `film`: its id.
    func startImport(_ picks: [PhotosPickerItem], on film: String, with extras: ImportExtras) {
        guard importWork == nil, !picks.isEmpty else { return }
        importWork = Task {
            await importPhotos(picks, on: film, with: extras)
            importWork = nil
        }
    }

    /// The photo in hand is finished; the rest stay in the library.
    func stopImport() { importWork?.cancel() }

    /// Develops photos picked from the library (RAW or regular), keeping their full frame.
    func importPhotos(_ picks: [PhotosPickerItem], on film: String, with extras: ImportExtras) async {
        var done = 0, failed = 0, printsOnly = 0
        // Load the next photo from the library while the current one develops (one ahead, to bound memory).
        func load(_ i: Int) -> Task<ImportedPhoto?, Error>? {
            i < picks.count ? Task { try await picks[i].loadTransferable(type: ImportedPhoto.self) } : nil
        }
        var next = load(0)
        importing = Importing(of: picks.count)
        defer { next?.cancel(); importing = nil }
        for (i, pick) in picks.enumerated() where !Task.isCancelled {
            importing?.done = i
            developingCount += 1
            defer { developingCount -= 1 }
            let current = next
            next = load(i + 1)
            do {
                // A photo Latent saved with its original underneath: Photos hands over the print on top, so develop
                // the original instead of putting film on film.
                var photo = try await current?.value
                var rawType = pick.supportedContentTypes.first { $0.conforms(to: .rawImage) }?.identifier
                var recovered = false
                if let id = pick.itemIdentifier, let original = await PhotoLibrary.latentOriginal(id: id) {
                    photo = ImportedPhoto(data: original.data, isRAW: original.isRAW)
                    rawType = original.isRAW ? original.type : nil
                    recovered = true
                }
                guard let photo else { failed += 1; continue }
                let stock = FilmStock.with(id: film) ?? prefs.film
                let metadata = JPEGEncoder.metadata(of: photo.data)
                let software = (metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any])?[kCGImagePropertyTIFFSoftware as String] as? String
                if !recovered, JPEGEncoder.wrote(software) { printsOnly += 1 }
                let w = (metadata[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue ?? 0
                let h = (metadata[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue ?? 0
                let options = importOptions(for: stock, with: extras, size: CGSize(width: w, height: h), date: Self.captureDate(metadata))
                let frame = CapturedFrame(source: photo.isRAW ? .raw(photo.data, hint: rawType) : .processed(photo.data), metadata: metadata)
                let result = try await OnScreen.shared.run { try await Darkroom.shared.develop(frame, stock: stock, options: options) }
                lastDeveloped = try roll.add(result, stock: stock, filedAt: Date())   // newest on the roll
                done += 1
            } catch {
                failed += 1
            }
        }
        let left = picks.count - done - failed
        var said = failed == 0 && left == 0 ? "Imported \(RollWords.photos(done))" : "Imported \(done) of \(picks.count)"
        if failed > 0 { said += ". \(failed) couldn't be read" }
        // A Latent print saved without its original has no negative left to develop: say why it has film twice.
        if printsOnly > 0 { said += ". \(printsOnly == 1 ? "One was" : "\(printsOnly) were") already on film, so the film shows twice" }
        if done > 0 { Feedback.success() }
        show(said)
    }

    /// When a photo was taken, from its EXIF (DateTimeOriginal + offset).
    static func captureDate(_ metadata: [String: Any]) -> Date? {
        guard let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String {
            f.dateFormat = "yyyy:MM:dd HH:mm:ssXXX"
            if let d = f.date(from: text + offset) { return d }
        }
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }

    /// Says something over whatever is on screen (`Toast`): one thing at a time, each for as long as it takes to read.
    func show(_ message: String) {
        notices.add(message, read: Date().timeIntervalSince(noticeSince) > 2, held: noticeHeld)
        sayNext()
    }

    /// Read, or flicked away: the next one, if there is one.
    func dismissNotice() {
        noticeHeld = false
        notices.next()
        sayNext()
    }

    /// A finger is on it: it doesn't go from under it.
    func holdNotice(_ held: Bool) {
        guard held != noticeHeld else { return }
        noticeHeld = held
        sayNext()
    }

    @ObservationIgnored private var notices = Notices()
    @ObservationIgnored private var noticeHeld = false
    @ObservationIgnored private var noticeSince = Date.distantPast
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?

    private func sayNext() {
        let now = notices.now
        if notice != now { notice = now; noticeSince = Date() }
        noticeTimer?.cancel()
        guard let now, !noticeHeld else { return }
        noticeTimer = Task {
            try? await Task.sleep(for: .seconds(Notices.seconds(toRead: now)))
            if !Task.isCancelled { dismissNotice() }
        }
    }

    // MARK: re-developing

    /// Frames updated in one library change. Each takes about twice its print's size in memory until the change is made.
    static let photosBatch = 10
    /// Frames whose Photos copy is behind (for Settings).
    private(set) var behindInPhotos = 0
    /// Frames the run under way has still to do, by base name.
    @ObservationIgnored private var toUpdate: Set<String> = []
    /// The ones being sent right now: still marked, but not to be sent again.
    @ObservationIgnored private var beingUpdated: Set<String> = []
    @ObservationIgnored private var updatingPhotos = false
    @ObservationIgnored private var saidBehind = false

    /// Brings the Photos copies of edited frames up to date, a few at a time. `ids` nil: every frame marked as behind.
    /// The marks live on disk and each is cleared only once Photos has the new print, so nothing is lost if the app
    /// closes or an update fails: the rest is done at launch or when the app comes back.
    func flushPhotos(_ ids: Set<String>? = nil) {
        let behind = roll.photosStaleItems()
        behindInPhotos = behind.count
        let due = behind.filter { ids?.contains($0.id) ?? true }
        guard !due.isEmpty else { return }
        guard !photosIsOff else { sayPhotosIsOff(); return }      // the marks stay
        toUpdate.formUnion(Set(due.map(\.id)).subtracting(beingUpdated))
        guard !updatingPhotos else { return }                     // the run under way takes these too
        updatingPhotos = true
        Task {
            await updatePhotos()
            updatingPhotos = false
        }
    }

    private func updatePhotos() async {
        var time = ExtraTime("Update Photos")
        defer { time.end(); toUpdate = []; beingUpdated = [] }
        var updated = 0, failed = 0, failedInARow = 0
        var alone: Set<String> = []                 // from a batch that failed: one at a time, so one bad photo can't hold up the rest
        var problem: String?
        while !toUpdate.isEmpty, failedInARow < 3 {
            if time.ranOut {
                guard !OnScreen.shared.away else { return }       // picked up again when the app comes back
                time = ExtraTime("Update Photos")
            }
            let next = roll.items.filter { toUpdate.contains($0.id) }
            let single = next.first { alone.contains($0.id) }
            let batch = single.map { [$0] } ?? Array(next.prefix(Self.photosBatch))
            guard !batch.isEmpty else { return }                  // the rest were deleted
            toUpdate.subtract(batch.map(\.id))
            alone.subtract(batch.map(\.id))

            var sent: [String: (id: String, made: Date)] = [:]
            var edits: [PhotoLibrary.Edit] = []
            for item in batch {
                guard let pid = roll.photosID(for: item), let made = roll.printMade(item) else { roll.clearPhotosStale(item); continue }
                sent[pid] = (item.id, made)
                edits.append(.init(assetID: pid, print: item.url, recipe: (try? JSONEncoder().encode(roll.recipe(for: item))) ?? Data()))
            }
            guard !edits.isEmpty else { continue }
            beingUpdated = Set(sent.values.map(\.id))
            do {
                let result = try await photos.update(edits)
                for (pid, frame) in sent {
                    guard let item = roll.item(id: frame.id) else { continue }       // deleted meanwhile
                    if result.missing.contains(pid) {
                        roll.clearPhotosStale(item); roll.setPhotosID(nil, for: item)
                    } else if result.done.contains(pid) {
                        updated += 1
                        // Re-developed again meanwhile: Photos has the one before.
                        if Self.same(roll.printMade(item), frame.made) { roll.clearPhotosStale(item) } else { toUpdate.insert(item.id) }
                    } else { failed += 1 }
                }
                failedInARow = 0
            } catch {
                if edits.count > 1 {
                    let ids = sent.values.map(\.id)
                    toUpdate.formUnion(ids); alone.formUnion(ids)
                } else { failed += 1; failedInARow += 1; problem = error.localizedDescription }
            }
            beingUpdated = []
            behindInPhotos = roll.photosStaleItems().count
        }
        if failedInARow > 0, updated == 0, let problem {
            show("Re-developed on the roll; Photos will be updated later (\(problem)).")
        } else if failed > 0 {
            if !saidBehind { show("\(failed) photo\(failed == 1 ? "" : "s") couldn't be updated in Photos yet. Caramel will try again.") }
            saidBehind = true
        } else if updated > Self.photosBatch {
            show("Updated \(updated) photos in Photos")
        }
    }

    /// The stock a frame was printed on (its saved copy for the user's own stocks); nil if that stock is gone.
    func stock(for item: RollItem) -> FilmStock? {
        DevelopOptions.resolveStock(stockID: item.stockID, recipe: roll.recipe(for: item))
    }

    /// A copy of `stock` to keep in a recipe, when it's one of the user's own.
    func snapshot(of stock: FilmStock) -> CustomStock? { prefs.customStocks.first { $0.id == stock.id } }

    /// Changes to each frame, run one after another.
    @ObservationIgnored private var frameWork: [String: Task<Void, Never>] = [:]

    private func inTurn(_ id: String, _ change: @escaping @MainActor () async throws -> String) async throws -> String {
        let work = lineUp(id, change)
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// Puts a change at the end of its frame's line, right now.
    private func lineUp(_ id: String, _ change: @escaping @MainActor () async throws -> String) -> Task<String, Error> {
        let prior = frameWork[id]
        let work = Task { @MainActor () async throws -> String in
            _ = await prior?.value
            return try await change()
        }
        let link = Task<Void, Never> { _ = await work.result }
        frameWork[id] = link
        Task { await link.value; if frameWork[id] == link { frameWork[id] = nil } }
        return work
    }

    // MARK: changes made with the tools

    /// The changes not on their prints yet, oldest first: at most one developing and one waiting for it, per frame. They belong to the
    /// frame, not to the screen, so swiping on or closing the roll leaves them in line.
    private(set) var pendingEdits: [String: [PendingEdit]] = [:]
    @ObservationIgnored private lazy var keptEdits = KeptEdits(url: roll.folderURL.deletingLastPathComponent().appendingPathComponent("Edits.json"))
    /// The frame open in the viewer. Its Photos copy is updated once, when it's left; any other's as soon as its change is done.
    @ObservationIgnored var frameOpen: String?
    /// The photo tapped on the widget, until the roll has opened it.
    var photoToOpen: String?

    func isDeveloping(_ id: String) -> Bool { pendingEdits[id] != nil }

    /// How a frame will be printed once everything asked for is done.
    func latestEdit(for item: RollItem) -> FrameEdit {
        pendingEdits[item.id]?.last?.edit ?? FrameEdit(stockID: item.stockID, recipe: roll.recipe(for: item), blur: prefs.blurAmount)
    }

    /// Develops a frame again as `edit` says, after what's already in line for it.
    @discardableResult
    func edit(_ id: String, to edit: FrameEdit, tries: Int = 0) -> PendingEdit {
        dropWaiting(id)                         // this one carries its settings too
        let change = PendingEdit(edit, tries: tries)
        pendingEdits[id, default: []].append(change)
        keepEdits()
        let turn = lineUp(id) {
            try Task.checkCancellation()
            change.started = true
            guard let item = self.roll.item(id: id) else { throw RollStore.Failure.gone }
            let stock = FilmStock.with(id: edit.stockID)          // on the film it has, the frame's own copy of it is used
            guard stock != nil || edit.stockID == item.stockID else { throw DarkroomError.missingStock }
            return try await self.reprintNow(id: id, stock: stock, syncPhotos: false, undoable: true, edit: edit.write)
        }
        change.task = Task {
            var changed = false, problem: String?
            do {
                change.said = try await withTaskCancellationHandler { try await turn.value } onCancel: { turn.cancel() }
                changed = true
            } catch is CancellationError {} catch {
                change.said = error.localizedDescription
                if case RollStore.Failure.gone = error {} else { problem = error.localizedDescription }
            }
            finished(change, id)
            if frameOpen != id, !Task.isCancelled {               // nobody's looking at it any more
                if let problem { show("A change to a photo couldn't be developed: \(problem)") }
                if !isDeveloping(id) { flushPhotos([id]) }        // one that failed may have come after one that didn't
            }
            return changed
        }
        return change
    }

    private func finished(_ change: PendingEdit, _ id: String) {
        pendingEdits[id]?.removeAll { $0 === change }
        if pendingEdits[id]?.isEmpty == true { pendingEdits[id] = nil }
        keepEdits()
    }

    private func keepEdits() {
        keptEdits.write(pendingEdits.compactMapValues { $0.last.map { .init(edit: $0.edit, tries: $0.tries) } })
    }

    /// Drops a change that's still waiting for the one before it.
    func dropWaiting(_ id: String) {
        for change in pendingEdits[id] ?? [] where !change.started { change.task.cancel(); finished(change, id) }
    }

    /// Takes back the newest change to a frame. One that isn't on the print yet is dropped at once, and there's nothing to wait for.
    func takeBack(_ id: String) -> Task<String, Error> {
        guard let change = pendingEdits[id]?.last else { return Task { try await undoEdit(id) } }
        change.task.cancel()
        finished(change, id)
        return Task { await change.task.value ? try await undoEdit(id) : "Undone" }      // true: it had just got through
    }

    /// Keeps a film that was tried on a photo. If the photo has had that very print before, it gets it back; otherwise it's developed.
    /// Its value: what went wrong, if anything did.
    @discardableResult
    func keepFilm(_ edit: FrameEdit, on id: String) -> Task<String?, Never> {
        guard let item = roll.item(id: id), !edit.prints(like: latestEdit(for: item)) else { return Task { nil } }
        func settings(_ stock: String, _ recipe: DevelopOptions) -> FrameEdit { FrameEdit(stockID: stock, recipe: recipe, blur: prefs.blurAmount) }
        let back: (() async throws -> Void)?
        if isDeveloping(id) {
            // The print on the roll is still the one that's wanted: stop what was on its way.
            back = edit.prints(like: settings(item.stockID, roll.recipe(for: item))) ? {
                self.dropWaiting(id)
                if self.isDeveloping(id) { _ = try await self.takeBack(id).value }
            } : nil
        } else {
            back = roll.original(of: item).map { edit.prints(like: settings($0.stockID, $0.recipe)) } == true ? { try await self.backToOriginal(id) } : nil
        }
        guard let back else {
            let change = self.edit(id, to: edit)
            return Task { await change.task.value ? nil : change.said }
        }
        return Task {
            do { try await back() } catch { return error.localizedDescription }
            if frameOpen != id { flushPhotos([id]) }
            return nil
        }
    }

    /// Changes the app was closed on. Each is tried once more only, in case it's what closed it.
    func resumeEdits() {
        let left = keptEdits.read()
        guard !left.isEmpty else { return }
        keptEdits.write([:])
        var givenUp = 0
        for (id, kept) in left {
            guard let item = roll.item(id: id), item.hasNegative, latestEdit(for: item) != kept.edit else { continue }
            if kept.tries == 0 { edit(id, to: kept.edit, tries: 1) } else { givenUp += 1 }
        }
        if givenUp > 0 { show("\(givenUp == 1 ? "A change to a photo" : "Changes to \(givenUp) photos") couldn't be finished. Please make \(givenUp == 1 ? "it" : "them") again.") }
    }

    // MARK: going back

    /// How each frame looked before its latest changes, newest last. These last until the app closes; the original print
    /// stays with the frame.
    private(set) var edits: [String: [RollStore.Version]] = [:]
    static let undoSteps = 20

    func canUndo(_ id: String) -> Bool { edits[id]?.isEmpty == false }
    func lastStep(_ id: String) -> String? { edits[id]?.last?.name }

    private func remember(_ version: RollStore.Version, for id: String) {
        edits[id, default: []].append(version)
        if edits[id]!.count > Self.undoSteps { roll.forget(edits[id]!.removeFirst()) }
    }

    /// Takes back the latest change to a frame (one still developing is waited for, then taken back; cancel its task to
    /// drop it instead).
    @discardableResult
    func undoEdit(_ id: String) async throws -> String {
        try await inTurn(id) {
            guard let item = self.roll.item(id: id) else { throw RollStore.Failure.gone }
            guard let before = self.edits[id]?.last else { return "Nothing to undo." }
            let now = try self.roll.goBack(item, to: before)
            self.edits[id]?.removeLast()
            self.roll.forget(before)
            if self.roll.photosID(for: now) != nil { self.roll.markPhotosStale(now) }
            return "Undone"
        }
    }

    /// Puts a frame's original print back. That's a change like any other, so it can be undone.
    @discardableResult
    func backToOriginal(_ id: String) async throws -> String {
        try await inTurn(id) {
            guard let item = self.roll.item(id: id) else { throw RollStore.Failure.gone }
            let before = try self.roll.version(of: item)
            do {
                let now = try self.roll.goBackToOriginal(item)
                self.remember(before, for: id)
                if self.roll.photosID(for: now) != nil { self.roll.markPhotosStale(now) }
                return "Back to the original."
            } catch { self.roll.forget(before); throw error }
        }
    }

    /// The name of the film a changed frame was first printed on; nil if it hasn't been changed.
    func originalFilm(of item: RollItem) -> String? {
        guard let first = roll.original(of: item) else { return nil }
        return DevelopOptions.resolveStock(stockID: first.stockID, recipe: first.recipe)?.displayName ?? "a deleted film"
    }

    /// Lets go of every original print, and of the undo steps that would lead back to them.
    func discardOriginals() {
        roll.discardOriginals()
        edits.values.joined().forEach(roll.forget)
        edits = [:]
    }

    /// Frames changed together a moment ago, for the Undo that's offered: each one's step, so that only that change is
    /// taken back, from frames that did change and haven't been changed again since.
    struct Changed: Equatable { let steps: [String: String]; let what: String }
    private(set) var justChanged: Changed?

    func offerUndo(_ changed: Changed) {
        guard !changed.steps.isEmpty else { return }
        justDeleted = nil
        justChanged = changed
        Task {
            try? await Task.sleep(for: .seconds(8))
            if justChanged == changed { justChanged = nil }
        }
    }

    /// The same for one photo's latest change.
    func offerUndo(_ id: String, what: String) {
        if let step = lastStep(id) { offerUndo(.init(steps: [id: step], what: what)) }
    }

    /// The photo has been opened: it has an Undo of its own.
    func withdrawOffer(_ id: String) { if justChanged?.steps[id] != nil { justChanged = nil } }

    func undoChanged() async {
        guard let changed = justChanged else { return }
        justChanged = nil
        for (id, step) in changed.steps where lastStep(id) == step { try? await undoEdit(id) }
        flushPhotos(Set(changed.steps.keys))
    }

    /// Prints a frame's negative again: on another stock (`stock`), or on its own with an edit (push/pull,
    /// strength, framing, texture). The frame keeps its own settings unless the edit changes them.
    /// `syncPhotos: false` (editing): the Photos copy is marked as behind and updated later by `flushPhotos`.
    /// Re-developments of the same frame run one at a time, each starting from the frame as it is by then. If the task is
    /// cancelled before the print is made, the frame stays as it was.
    /// `undoable`: false for long runs from the Mac, which would keep hundreds of prints for Undo (each frame's original
    /// is kept either way).
    @discardableResult
    func reprint(_ item: RollItem, stock newStock: FilmStock? = nil, syncPhotos: Bool = true, undoable: Bool = true,
                 edit: @escaping (inout DevelopOptions) -> Void = { _ in }) async throws -> String {
        try await inTurn(item.id) {
            try await self.reprintNow(id: item.id, stock: newStock, syncPhotos: syncPhotos, undoable: undoable, edit: edit)
        }
    }

    private func reprintNow(id: String, stock newStock: FilmStock?, syncPhotos: Bool, undoable: Bool,
                            edit: (inout DevelopOptions) -> Void) async throws -> String {
        try Task.checkCancellation()
        // The frame as it is now (an earlier re-develop may have changed its stock), and still on the roll.
        guard let item = roll.item(id: id) else { throw RollStore.Failure.gone }
        var options = try roll.readRecipe(for: item)
        let changing = newStock.map { $0.id != item.stockID } ?? false
        guard let stock = changing ? newStock : DevelopOptions.resolveStock(stockID: item.stockID, recipe: options) else {
            throw DarkroomError.missingStock
        }
        let negative = try Data(contentsOf: item.negativeURL)
        if changing { options.strength = 1 }
        // Keep a copy of the user's own stock with the frame (also fills it in for frames from before copies).
        if changing || options.customStock == nil { options.customStock = snapshot(of: stock) }
        edit(&options)
        let film = options.customStock.flatMap { $0.id == stock.id ? $0.stock : nil } ?? stock
        let metadata = JPEGEncoder.metadata(of: item.url)
        let depth = try? Data(contentsOf: item.depthURL)
        let jpeg = try await OnScreen.shared.run {
            try await Darkroom.shared.redevelop(negative: negative, depth: depth, metadata: metadata, stock: film, options: options)
        }
        try Task.checkCancellation()
        let before = undoable ? try? roll.version(of: item) : nil
        let updated: RollItem
        do { updated = try roll.replace(item, stock: film, jpeg: jpeg, options: options) } catch {
            if let before { roll.forget(before) }
            throw error
        }
        if let before {
            if roll.holds(before, jpeg) { roll.forget(before) } else { remember(before, for: id) }     // nothing changed
        }
        guard roll.photosID(for: updated) != nil else { return "Re-developed." }
        roll.markPhotosStale(updated)
        guard syncPhotos else { return "Re-developed." }
        flushPhotos([updated.id])
        return "Re-developed. Updating Photos."
    }

    /// Double exposure of two roll frames, printed as a new frame on the first one's stock and settings.
    /// The print settings for a double exposure: the base frame's, freshly dated, with today's texture.
    func doubleExposureOptions(base: RollItem) -> DevelopOptions {
        var options = roll.recipe(for: base)
        options.date = Date()
        options.cropShift = nil; options.crop = nil; options.portraitLens = nil; options.pushPull = nil
        options.grainAmount = prefs.grainAmount; options.halation = prefs.halation; options.flareAmount = prefs.flareAmount
        return options
    }

    /// `a` is the base (its frame, stock and settings); `balance` 0…1 is how much of the light comes from `b`.
    func doubleExposure(_ a: RollItem, _ b: RollItem, balance: Double = 0.5) async throws -> RollItem {
        let na = try Data(contentsOf: a.negativeURL), nb = try Data(contentsOf: b.negativeURL)
        let ra = roll.recipe(for: a), rb = roll.recipe(for: b)
        guard let stock = stock(for: a) else { throw DarkroomError.missingStock }
        let options = doubleExposureOptions(base: a)
        let result = try await OnScreen.shared.run {
            try await Darkroom.shared.doubleExposure(na, ra, nb, rb, balance: balance, stock: stock, options: options,
                                                     metadata: JPEGEncoder.metadata(of: a.url))
        }
        let item = try roll.add(result, stock: stock)
        lastDeveloped = item
        if prefs.saveToPhotos {
            await sendToPhotos(await owe(item, copy: nil, original: nil, location: nil, date: options.date))
        }
        return item
    }

    /// A contact sheet of frames in shooting order (up to 36), written to a temporary JPEG.
    func contactSheet(_ items: [RollItem], name: String? = nil, progress: (Int, Int) -> Void) async throws -> URL {
        let ordered = Array(items.sorted { $0.date < $1.date }.prefix(ContactSheet.maxFrames))
        var frames: [ContactSheet.Frame] = []
        for (i, item) in ordered.enumerated() {
            try Task.checkCancellation()
            progress(i + 1, ordered.count)
            // A frame whose stock is gone shows its existing print rather than being re-printed on another stock.
            let stock = self.stock(for: item)
            var image: CGImage?, mark: CGRect?
            if let stock, item.hasNegative, let neg = try? Data(contentsOf: item.negativeURL),
               let made = try? await Darkroom.shared.contactFrame(negative: neg, recipe: roll.recipe(for: item), stock: stock, maxPixel: 900) {
                (image, mark) = made
            }
            if image == nil { image = await roll.thumbnail(for: item, maxPixel: 900)?.cgImage }
            if let image { frames.append(.init(image: image, number: i + 1, stock: stock?.displayName ?? "", mark: mark)) }
        }
        guard let first = ordered.first, let last = ordered.last, !frames.isEmpty else { throw DarkroomError.render }
        let f = DateFormatter(); f.dateFormat = "d MMM yyyy"
        let days = Set(ordered.map { f.string(from: $0.date) })
        let title = "CARAMEL   " + (name.map { $0.uppercased() + "   " } ?? "") + (days.count == 1 ? f.string(from: first.date) : "\(f.string(from: first.date)) – \(f.string(from: last.date))")
            + "   \(RollWords.photos(frames.count).uppercased())"
        let seed = UInt64(abs(first.date.timeIntervalSince1970))
        let jpeg: Data = try await Task.detached(priority: .userInitiated) {
            guard let cg = ContactSheet.render(frames, title: title, seed: seed) else { throw DarkroomError.render }
            return try JPEGEncoder.encode(cg, metadata: [:])
        }.value
        // Its own name, so that a second one doesn't replace the first while that's being looked at.
        let when = DateFormatter(); when.dateFormat = "d MMM yyyy HH.mm.ss"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Caramel contact sheet \(when.string(from: Date())).jpg")
        try jpeg.write(to: url, options: .atomic)
        return url
    }

    /// Frames whose print a re-develop deleted by mistake (fixed bug) are re-made from their negatives, on the stock
    /// saved with the frame or else the current one, so they come back on the roll and in Photos.
    #if DEBUG || DEVTOOLS       // never in the version people get: see tools/redevelop.sh
    /// Test files copied into Documents/Debug/import from a Mac go straight to Photos (then are removed), to check
    /// how Photos treats a file — e.g. which Portrait files it lets you re-focus.
    func importDebugFiles() async {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Debug/import")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "heic" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return }
        var n = 0
        for f in files {
            guard let data = try? Data(contentsOf: f) else { continue }
            if (try? await PhotoLibrary.create(print: data, original: nil, recipe: Data(), location: nil, date: Date())) != nil { n += 1 }
            try? FileManager.default.removeItem(at: f)
        }
        show("Added \(n) test photo\(n == 1 ? "" : "s") to Photos")
    }

    /// Re-develops named frames when the app is started from a paired Mac (tools/redevelop.sh):
    /// `-redevelop=<frame>,<frame>` and optionally `-stock=<id>`. Launch arguments can only come from a Mac that is
    /// paired for development. Each frame goes through `reprint`, as when tapped: its negative and settings stay. Photos
    /// copies are marked behind and updated together next time the app opens. Progress: Documents/Debug/redevelop.txt.
    func redevelopFromMac() async {
        func value(_ name: String) -> String? {
            ProcessInfo.processInfo.arguments.first { $0.hasPrefix(name) }.map { String($0.dropFirst(name.count)) }
        }
        guard let ids = value("-redevelop=")?.split(separator: ",").map(String.init), !ids.isEmpty else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Debug")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log = ""
        func note(_ line: String) {
            log += line + "\n"
            try? log.write(to: dir.appendingPathComponent("redevelop.txt"), atomically: true, encoding: .utf8)
        }
        note("run \(value("-run=") ?? "") frames \(ids.count)")
        var stock: FilmStock?
        if let id = value("-stock=") {
            stock = FilmStock.with(id: id)
            guard stock != nil else { note("unknown stock \(id)"); note("finished"); return }
        }
        UIApplication.shared.isIdleTimerDisabled = true          // a locked screen would stop the run
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        var done = 0
        for (i, id) in ids.enumerated() {
            show("Re-developing \(i + 1) of \(ids.count)")
            guard let item = roll.item(id: id) else { note("\(id) not on the roll"); continue }
            guard item.hasNegative else { note("\(id) no negative"); continue }
            do {
                try await reprint(item, stock: stock, syncPhotos: false, undoable: false)
                done += 1; note("\(id) ok")
            } catch { note("\(id) failed: \(error.localizedDescription)") }
        }
        note("finished"); show("Re-developed \(done) of \(ids.count)")
    }

    #endif

    func recoverLostPrints() async {
        var recovered = 0
        let kept = Set(await shots.waiting().map(\.base))         // those get developed from the shot itself
        for (base, date) in roll.printlessNegatives() where !kept.contains(base) {
            let recipeURL = roll.folderURL.appendingPathComponent("\(base).recipe.json")
            let defaults = DevelopOptions(date: date)
            var options = (try? Data(contentsOf: recipeURL)).flatMap { try? DevelopOptions.tolerant(from: $0, defaults: defaults) } ?? defaults
            let stock = options.customStock?.stock ?? prefs.film
            if options.customStock == nil { options.customStock = snapshot(of: stock) }
            guard let negative = try? Data(contentsOf: roll.folderURL.appendingPathComponent("\(base).neg.heic")) else { continue }
            let depth = try? Data(contentsOf: roll.folderURL.appendingPathComponent("\(base).depth.png"))
            do {
                let jpeg = try await OnScreen.shared.run {
                    try await Darkroom.shared.redevelop(negative: negative, depth: depth, metadata: [:], stock: stock, options: options)
                }
                let item = try roll.restorePrint(base: base, date: date, stock: stock, jpeg: jpeg, options: options)
                if roll.photosID(for: item) != nil { roll.markPhotosStale(item) }
                recovered += 1
            } catch { continue }
        }
        flushPhotos()           // Photos updates left over from last time (and for recovered frames)
        if recovered > 0 { show("Recovered \(recovered) photo\(recovered == 1 ? "" : "s") from \(recovered == 1 ? "its negative" : "their negatives")") }
    }

    // MARK: deleting

    /// Frames deleted a moment ago, for the Undo that's offered.
    struct Deleted: Equatable { var bases: [String]; var photosToo: Int }
    private(set) var justDeleted: Deleted?

    /// Moves frames off the roll into Deleted frames. Their photos stay in Photos.
    func delete(_ items: [RollItem]) { offerUndo(Deleted(bases: roll.trash(items, photoToo: false), photosToo: 0)) }

    /// Moves frames into Deleted frames and their saved copies into Photos' Recently Deleted. Photos asks first; if the
    /// user says no there, nothing is deleted anywhere. False then.
    func deleteEverywhere(_ items: [RollItem]) async -> Bool {
        let ids = items.compactMap { roll.photosID(for: $0) }
        var found = Set<String>()
        if !ids.isEmpty {
            do {
                try await photos.authorize()
                found = try await photos.delete(ids)
            } catch { return false }                        // the Photos prompt was declined (or access is off)
        }
        let both = items.filter { roll.photosID(for: $0).map(found.contains) ?? false }
        let bases = roll.trash(both, photoToo: true) + roll.trash(items, photoToo: false)       // the rest
        offerUndo(Deleted(bases: bases, photosToo: found.count))
        return true
    }

    private func offerUndo(_ deleted: Deleted) {
        guard !deleted.bases.isEmpty else { return }
        justChanged = nil
        justDeleted = deleted
        Task {
            try? await Task.sleep(for: .seconds(8))
            if justDeleted == deleted { justDeleted = nil }
        }
    }

    func undoDelete() {
        guard let deleted = justDeleted else { return }
        restore(deleted.bases)
        if deleted.photosToo > 0 {
            show("Back on the roll. In Photos, \(deleted.photosToo == 1 ? "it's" : "they're") in Recently Deleted.")
        }
    }

    /// Puts deleted frames back on the roll.
    func restore(_ bases: [String]) {
        photosSync.catchUp()
        roll.restore(bases)
        if let deleted = justDeleted, !Set(deleted.bases).isDisjoint(with: bases) { justDeleted = nil }
    }

    /// Saves a frame to Photos: updates its existing copy, or adds a new one.
    func saveToPhotos(_ item: RollItem) async throws -> String {
        // Still waiting to be saved from when it was taken: that copy has its original, place and Styles.
        if let entry = await owed.waiting().first(where: { $0.base == item.base }), try await handOver(entry) {
            await countOwed()
            return "Saved to Photos"
        }
        if roll.photosID(for: item) == nil {
            try await photos.authorize()
            await findImportedPhotos()          // imported: it may be there already
        }
        guard handingOver.insert(item.base).inserted else { return "Being saved to Photos" }
        defer { handingOver.remove(item.base) }
        let jpeg = try Data(contentsOf: item.url)
        let recipe = (try? JSONEncoder().encode(roll.recipe(for: item))) ?? Data()
        if let id = roll.photosID(for: item) {
            do {
                try await PhotoLibrary.applyEdit(id: id, print: jpeg, recipe: recipe)
                return "Updated in Photos"
            } catch PhotoLibrary.Failure.missing {
                roll.setPhotosID(nil, for: item)
            }
        }
        let added = try await PhotoLibrary.create(print: jpeg, original: nil, recipe: recipe, location: nil, date: item.date)
        roll.setPhotosID(added.id, for: item)
        return "Saved to Photos"
    }

    #if DEBUG
    /// Launch with `-demoRoll` to develop the test scene once on every stock (simulator testing).
    /// Add `-demoRedevelop` to also re-develop the newest frame on Coast, pushed +1, square, half strength.
    func developDemoRollIfRequested() async {
        let args = ProcessInfo.processInfo.arguments
        guard camera.isSimulated else { return }
        // `-demoPanoUI`: PANO mode with one shot taken. `-demoPano`: three overlapping crops of the test scene,
        // stitched and developed (written to Documents/DemoOut/pano.jpg).
        if args.contains("-demoPanoUI") {
            prefs.panoMode = true
            panoShot()
            return
        }
        if args.contains("-demoPano") {
            let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("DemoOut")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let scene = SimulatedScene.capture, e = scene.extent
            let w = (e.width * 0.5).rounded(), step = (e.width * 0.25).rounded()
            let strips = (0..<3).map { scene.cropped(to: CGRect(x: e.minX + CGFloat($0) * step, y: e.minY, width: w, height: e.height)) }
            do {
                let result = try await Darkroom.shared.developPanorama(strips, sceneReferred: false, focal35: nil, metadata: [:],
                                                                       stock: .honey, options: currentOptions(for: .honey))
                try result.jpeg.write(to: out.appendingPathComponent("pano.jpg"))
            } catch {
                try? "\(error)".write(to: out.appendingPathComponent("pano-error.txt"), atomically: true, encoding: .utf8)
            }
            return
        }
        // `-demoSheet` / `-demoDouble`: a contact sheet of the roll and a double exposure of its two newest frames,
        // written to Documents/DemoOut.
        if args.contains("-demoSheet") || args.contains("-demoDouble") {
            let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("DemoOut")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var log = "items \(roll.items.count)\n"
            let keepSaving = prefs.saveToPhotos
            prefs.saveToPhotos = false            // the simulator's Photos prompt would block
            defer { prefs.saveToPhotos = keepSaving }
            if args.contains("-demoDouble"), roll.items.count >= 2 {
                do {
                    let item = try await doubleExposure(roll.items[1], roll.items[0])
                    try FileManager.default.copyItem(at: item.url, to: out.appendingPathComponent("double.jpg"))
                } catch { log += "double: \(error)\n" }
            }
            if args.contains("-demoSheet") {
                do {
                    let url = try await contactSheet(roll.items, progress: { _, _ in })
                    try? FileManager.default.removeItem(at: out.appendingPathComponent("sheet.jpg"))
                    try FileManager.default.copyItem(at: url, to: out.appendingPathComponent("sheet.jpg"))
                } catch { log += "sheet: \(error)\n" }
            }
            try? log.write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
            return
        }
        // `-demoInput`: develop every image in Documents/DemoInput on every stock.
        if args.contains("-demoInput") {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("DemoInput")
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
            // `-demoClock=<seconds>`: a fixed time, so that two runs draw the same grain and can be compared.
            var t = args.first { $0.hasPrefix("-demoClock=") }.flatMap { Double($0.dropFirst(11)) }.map(Date.init(timeIntervalSince1970:)) ?? Date()
            for file in files {
                guard let data = try? Data(contentsOf: file) else { continue }
                // `-asRAW`: feed the photo in as an under-exposed scene-referred capture, like ProRAW of a backlit scene.
                let asRAW = args.contains("-asRAW")
                let rawLike = CIImage(data: data, options: [.applyOrientationProperty: true])?
                    .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.3])
                let isDNGFile = ["dng", "nef", "cr2", "cr3", "arw", "raf", "orf", "rw2"].contains(file.pathExtension.lowercased())
                // `-demoPortrait`: a synthetic depth map (near in the middle) and each lens, on Honey.
                if args.contains("-demoPortrait"), let probe = CIImage(data: data, options: [.applyOrientationProperty: true]) {
                    // Subject = warm, saturated pixels (red well above green): a sharp-edged "near" region, stored at
                    // the iPhone's depth-map resolution (768 px wide) so upsampling artefacts show up as on device.
                    let e = probe.extent
                    let warm = probe.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 5, y: -5, z: 0, w: 0), "inputGVector": CIVector(x: 5, y: -5, z: 0, w: 0),
                        "inputBVector": CIVector(x: 5, y: -5, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                        "inputBiasVector": CIVector(x: 0.15, y: 0.15, z: 0.15, w: 0)])
                        .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                                                                    "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
                    let k = 768 / e.width
                    let depth = warm.transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: CGRect(x: 0, y: 0, width: 768, height: (e.height * k).rounded()))
                    for lens in PortraitLens.allCases {
                        t = t.addingTimeInterval(1)
                        var options = currentOptions(for: .honey); options.date = t
                        options.portraitLens = lens; options.blurAmount = 0.9
                        let frame = CapturedFrame(source: isDNGFile ? .raw(data, hint: UTType(filenameExtension: file.pathExtension)?.identifier) : .processed(data),
                                                  metadata: [:], depth: depth)
                        if let result = try? await Darkroom.shared.develop(frame, stock: .honey, options: options) {
                            try? roll.add(result, stock: .honey)
                        }
                    }
                    continue
                }
                // `-stocks=a,b,c` limits which stocks are rendered.
                let only = args.first { $0.hasPrefix("-stocks=") }.map { Set($0.dropFirst(8).split(separator: ",").map(String.init)) }
                for stock in FilmStock.all where (only?.contains(stock.id) ?? true)
                    && (isDNGFile || !asRAW || ["honey", "coast", "pine", "valley"].contains(stock.id)) {
                    t = t.addingTimeInterval(1)
                    var options = currentOptions(for: stock); options.date = t
                    let isDNG = ["dng", "nef", "cr2", "cr3", "arw", "raf", "orf", "rw2"].contains(file.pathExtension.lowercased())
                    let frame = isDNG ? CapturedFrame(source: .raw(data, hint: UTType(filenameExtension: file.pathExtension)?.identifier), metadata: [:])
                        : asRAW && rawLike != nil
                        ? CapturedFrame(source: .image(rawLike!, sceneReferred: true), metadata: [:])
                        : CapturedFrame(source: .processed(data), metadata: [:])
                    if let result = try? await Darkroom.shared.develop(frame, stock: stock, options: options) {
                        try? roll.add(result, stock: stock)
                    }
                }
            }
            return
        }
        // `-demoNegatives`: re-develop shared negatives (Documents/DemoNegatives/<base>.neg.heic + .recipe.json)
        // on every stock — the calibration loop for tuning stocks on real captures.
        if args.contains("-demoNegatives") {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("DemoNegatives")
            let negs = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix(".neg.heic") }.sorted { $0.path < $1.path }
            var t = Date()
            for neg in negs {
                let base = neg.lastPathComponent.replacingOccurrences(of: ".neg.heic", with: "")
                guard let data = try? Data(contentsOf: neg) else { continue }
                var recipe = (try? JSONDecoder().decode(DevelopOptions.self, from: Data(contentsOf: dir.appendingPathComponent(base + ".recipe.json")))) ?? DevelopOptions()
                recipe.dateStamp = false; recipe.frame = .none
                for stock in FilmStock.all {
                    t = t.addingTimeInterval(1)
                    guard let jpeg = try? await Darkroom.shared.redevelop(negative: data, metadata: [:], stock: stock, options: recipe) else { continue }
                    let result = DevelopResult(jpeg: jpeg, negative: data, options: recipe)
                    try? roll.add(result, stock: stock, filedAt: t)
                }
            }
            return
        }
        // `-demoDepth`: real portrait negatives (Documents/DemoNegatives/<base>.neg.heic + .depth.png + .recipe.json)
        // with every lens, at auto focus and at the near subject.
        if args.contains("-demoDepth") {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("DemoNegatives")
            let negs = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix(".neg.heic") }.sorted { $0.path < $1.path }
            var t = Date()
            for neg in negs {
                let base = neg.lastPathComponent.replacingOccurrences(of: ".neg.heic", with: "")
                guard let data = try? Data(contentsOf: neg), let depth = try? Data(contentsOf: dir.appendingPathComponent(base + ".depth.png")),
                      let depthImage = CIImage(data: depth, options: [.colorSpace: NSNull()]) else { continue }
                var recipe = (try? JSONDecoder().decode(DevelopOptions.self, from: Data(contentsOf: dir.appendingPathComponent(base + ".recipe.json")))) ?? DevelopOptions()
                recipe.dateStamp = false; recipe.frame = .none; recipe.dust = nil; recipe.blurAmount = 0.6
                let auto = DepthMap.autoFocus(depthImage, matte: nil, context: CIContext())
                for lens in PortraitLens.allCases {
                    for focus in [auto, 0.85] {
                        t = t.addingTimeInterval(1)
                        var o = recipe; o.portraitLens = lens; o.focusDepth = focus
                        guard let jpeg = try? await Darkroom.shared.redevelop(negative: data, depth: depth, metadata: [:], stock: .pine, options: o) else { continue }
                        try? roll.add(DevelopResult(jpeg: jpeg, negative: data, options: o), stock: .pine, filedAt: t)
                    }
                }
            }
            return
        }
        guard args.contains("-demoRoll") else { return }
        for stock in FilmStock.all {
            await shoot(stock: stock, saveToPhotos: false).value
            try? await Task.sleep(for: .milliseconds(20))
        }
        if args.contains("-demoRedevelop"), let first = roll.items.first {
            _ = try? await reprint(first, stock: .coast) { $0.pushPull = 1; $0.aspect = .r1x1; $0.strength = 0.5 }
        }
    }
    #endif
}

/// Which way the phone is physically held, so icons can turn upright while the UI stays portrait.
@Observable
final class DeviceOrientation {
    private(set) var angle: Angle = .zero
    @ObservationIgnored private var observer: NSObjectProtocol?

    @MainActor
    func start() {
        guard observer == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        observer = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            switch UIDevice.current.orientation {
            case .portrait: self?.angle = .zero
            case .landscapeLeft: self?.angle = .degrees(90)
            case .landscapeRight: self?.angle = .degrees(-90)
            default: break   // face up/down, upside down: keep the last
            }
        }
    }
}

/// A photo from the library: the RAW original when there is one, otherwise the image as stored.
struct ImportedPhoto: Transferable {
    let data: Data
    let isRAW: Bool

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .rawImage) { ImportedPhoto(data: $0, isRAW: true) }
        DataRepresentation(importedContentType: .image) { ImportedPhoto(data: $0, isRAW: false) }
    }
}

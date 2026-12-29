import Foundation

/// User settings, persisted to UserDefaults.
@Observable
final class Preferences {
    @ObservationIgnored private let d = UserDefaults.standard

    /// The film in the camera, one of `FilmStock.camera`.
    var selectedStockID: String { didSet { d.set(selectedStockID, forKey: "selectedStock") } }
    var aspect: AspectRatio { didSet { d.set(aspect.rawValue, forKey: "aspect") } }
    var grainAmount: Double { didSet { d.set(grainAmount, forKey: "grain") } }
    var halation: Bool { didSet { d.set(halation, forKey: "halation") } }
    /// Lens flare strength: 0 off … 1 full … 1.5 strong.
    var flareAmount: Double { didSet { d.set(flareAmount, forKey: "flareAmount") } }
    var dateStamp: Bool { didSet { d.set(dateStamp, forKey: "dateStamp") } }
    var frameStyle: FrameStyle { didSet { d.set(frameStyle.rawValue, forKey: "frame") } }
    /// Light leaks on new frames: 0 off, 0.5 subtle, 1 strong.
    var lightLeak: Double { didSet { d.set(lightLeak, forKey: "lightLeak") } }
    var dust: Bool { didSet { d.set(dust, forKey: "dust") } }
    /// 48MP ProRAW (main camera) instead of 12MP.
    var highResolution: Bool { didSet { d.set(highResolution, forKey: "hires") } }
    /// Keep the chosen lens: the back camera doesn't switch to the ultra-wide on its own (close-ups, low light).
    var lockLens: Bool { didSet { d.set(lockLens, forKey: "lockLens") } }
    /// Process Zero: one unmerged Bayer RAW frame, no Apple processing (12MP).
    var zeroProcess: Bool { didSet { d.set(zeroProcess, forKey: "zero") } }
    /// Manual shutter in seconds; 0 = automatic. Over ~1 s, frames are stacked.
    var shutter: Double { didSet { d.set(shutter, forKey: "shutter") } }
    /// Long exposures keep moving lights as solid trails.
    var trails: Bool { didSet { d.set(trails, forKey: "trails") } }
    /// The shutter takes panorama shots (stitched when done) instead of single photos.
    var panoMode = false
    /// Expired-film amount for new frames (0…1).
    var expired: Double { didSet { d.set(expired, forKey: "expired") } }
    /// Lab scanner look for new frames.
    var scanner: ScannerLook? { didSet { d.set(scanner?.rawValue ?? "", forKey: "scanner") } }
    var portraitLens: PortraitLens { didSet { d.set(portraitLens.rawValue, forKey: "portraitLens") } }
    var blurAmount: Double { didSet { d.set(blurAmount, forKey: "blurAmount") } }
    var saveToPhotos: Bool { didSet { d.set(saveToPhotos, forKey: "saveToPhotos") } }
    var saveOriginal: Bool { didSet { d.set(saveOriginal, forKey: "saveOriginal") } }
    /// Photos copies carry Apple's Photographic Styles package, so their Style can be changed in Photos.
    let stylesInPhotos = true
    /// A notification the day before this copy of the app expires.
    var remindExpiry: Bool { didSet { d.set(remindExpiry, forKey: "remindExpiry") } }
    var showGrid: Bool { didSet { d.set(showGrid, forKey: "grid") } }
    var showLevel: Bool { didSet { d.set(showLevel, forKey: "level") } }
    var showMeter: Bool { didSet { d.set(showMeter, forKey: "meter") } }
    /// Names given to days on the roll ("2026-11-20" → "Park walk").
    var dayNames: [String: String] { didSet { d.set(dayNames, forKey: "dayNames") } }
    var saveLocation: Bool { didSet { d.set(saveLocation, forKey: "saveLocation") } }
    var haptics: Bool { didSet { d.set(haptics, forKey: "haptics") } }
    var advanceSound: Bool { didSet { d.set(advanceSound, forKey: "advanceSound") } }
    /// Everything moves as it was made to, also with Reduce Motion on in the iPhone's settings. Off: Caramel does as the iPhone does.
    var fullMotion: Bool { didSet { d.set(fullMotion, forKey: "fullMotion"); Motion.anyway = fullMotion } }
    /// Show each new frame developing full screen.
    var bigReveal: Bool { didSet { d.set(bigReveal, forKey: "bigReveal"); if !bigReveal { firstReveal = false } } }
    /// The very first photo comes up full screen, whatever `bigReveal` says.
    private var firstReveal: Bool { didSet { d.set(firstReveal, forKey: "firstReveal") } }
    func reveals(first: Bool) -> Bool { bigReveal || first && firstReveal }
    /// Stocks the user made, while the app could do that. Photos may be on them.
    var customStocks: [CustomStock] {
        didSet {
            StockRegistry.set(customStocks)
            d.set(try? JSONEncoder().encode(customStocks), forKey: "customStocks")
        }
    }
    /// The first-launch introduction has been shown.
    var onboarded: Bool { didSet { d.set(onboarded, forKey: "onboarded") } }

    init() {
        d.register(defaults: [
            "selectedStock": FilmStock.physicalGold.id, "aspect": AspectRatio.r3x2.rawValue, "grain": LookSettings.plain.grain,
            "halation": true, "flareAmount": LookSettings.plain.flare, "dateStamp": false, "frame": FrameStyle.none.rawValue, "lightLeak": 0.0, "dust": false, "hires": false, "zero": false, "shutter": 0.0, "trails": true, "expired": 0.0, "portraitLens": PortraitLens.classic.rawValue, "blurAmount": 0.6,
            "saveToPhotos": true, "saveOriginal": false, "grid": false, "level": true, "meter": true,
            "saveLocation": false, "haptics": true, "advanceSound": false,
        ])
        // It may be one the camera no longer has, or Random.
        let film = d.string(forKey: "selectedStock") ?? ""
        selectedStockID = FilmStock.camera.contains { $0.id == film } ? film : FilmStock.physicalGold.id
        aspect = AspectRatio(rawValue: d.string(forKey: "aspect") ?? "") ?? .r3x2
        grainAmount = d.double(forKey: "grain")
        // The camera no longer has switches for these (27 Dec 2026): one left on would be stuck. A photo can still have them afterwards.
        halation = true; dateStamp = false; frameStyle = .none; lightLeak = 0; dust = false; expired = 0; scanner = nil
        // Earlier builds had an on/off switch; carry "off" over once, then drop the old key.
        if d.object(forKey: "flare") as? Bool == false { d.set(0.0, forKey: "flareAmount") }
        d.removeObject(forKey: "flare")
        flareAmount = d.double(forKey: "flareAmount")
        highResolution = d.bool(forKey: "hires")
        lockLens = d.bool(forKey: "lockLens")
        zeroProcess = d.bool(forKey: "zero")
        shutter = 0          // always start on AUTO: a long night exposure shouldn't still be set the next morning
        trails = d.bool(forKey: "trails")
        portraitLens = PortraitLens(rawValue: d.string(forKey: "portraitLens") ?? "") ?? .classic
        blurAmount = d.double(forKey: "blurAmount")
        saveToPhotos = d.bool(forKey: "saveToPhotos")
        saveOriginal = d.bool(forKey: "saveOriginal")
        remindExpiry = d.bool(forKey: "remindExpiry")
        showGrid = d.bool(forKey: "grid")
        showLevel = d.bool(forKey: "level")
        showMeter = d.bool(forKey: "meter")
        dayNames = d.dictionary(forKey: "dayNames") as? [String: String] ?? [:]
        var customs: [CustomStock] = []
        if let data = d.data(forKey: "customStocks") {
            if let list = try? CustomStock.tolerantList(from: data) { customs = list }
            // Still unreadable: keep the original aside rather than letting the next save overwrite it.
            else { d.set(data, forKey: "customStocks.unreadable") }
        }
        customStocks = customs
        StockRegistry.set(customs)
        saveLocation = d.bool(forKey: "saveLocation")
        haptics = d.bool(forKey: "haptics")
        advanceSound = d.bool(forKey: "advanceSound")
        fullMotion = d.bool(forKey: "fullMotion")
        // Existing users (who already have photos) skip the introduction.
        let hasRoll = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Roll").path))?.isEmpty == false
        let known = d.bool(forKey: "onboarded") || hasRoll
        onboarded = known
        bigReveal = Self.bigReveal(in: d)
        firstReveal = Self.firstReveal(in: d, isNew: !known)
    }

    /// Every photo full screen: only for who asked for it. It stands between one photo and the next, and the thumbnail shows them coming up too.
    static func bigReveal(in d: UserDefaults) -> Bool { d.bool(forKey: "bigReveal") }
    /// The first photo full screen: for someone new. Written down the first time, because by the second launch nobody is new.
    static func firstReveal(in d: UserDefaults, isNew: Bool) -> Bool {
        if d.object(forKey: "firstReveal") == nil { d.set(isNew, forKey: "firstReveal") }
        return d.bool(forKey: "firstReveal")
    }

    /// The film for the next photo.
    var film: FilmStock { FilmStock.camera.first { $0.id == selectedStockID } ?? .physicalGold }

    func save(_ custom: CustomStock) {
        if let i = customStocks.firstIndex(where: { $0.id == custom.id }) { customStocks[i] = custom }
        else { customStocks.append(custom) }
    }
}

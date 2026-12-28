import Foundation

/// A stock the user made: a built-in stock plus adjustments. Stored in Preferences as JSON, and with each photo taken on it.
/// The app can't make them any more (28 Dec 2026); this is for the photos that are on one.
struct CustomStock: Codable, Identifiable, Equatable {
    var id = "custom-" + UUID().uuidString.prefix(8).lowercased()
    var name = "My film"
    var iso = 400
    var baseID = FilmStock.honey.id

    // Adjustments, each 0 = unchanged (multipliers: 1 = unchanged).
    var brightness = 0.0    // -1…1
    var warmth = 0.0        // -1…1
    var tint = 0.0          // -1 green … +1 magenta
    var contrast = 0.0      // -1…1
    var fade = 0.0          // 0…1  lifts the blacks
    var saturation = 0.0    // -1…1
    var grain = 1.0         // 0…2
    var halation = 1.0      // 0…2
    var glow = 0.0          // -1…1 bloom
    var softness = 0.0      // -1…1
    var vignette = 0.0      // -1…1

    var base: FilmStock { FilmStock.builtIn(id: baseID) ?? .honey }

    /// The finished stock the darkroom prints with.
    var stock: FilmStock {
        var s = base
        s.id = id; s.name = name.isEmpty ? "Untitled" : name; s.iso = iso
        s.blurb = "Your film, based on \(base.displayName)."
        s.exposureBias += brightness * 0.7
        s.temperature += warmth * 0.6
        s.tint += tint * 0.5
        s.contrast *= 1 + contrast * 0.4
        s.black += RGB(repeating: fade * 0.09)
        s.white -= RGB(repeating: fade * 0.03)
        s.saturation = max(0, s.saturation * (1 + saturation * 0.6))
        s.grain *= grain
        s.halation *= halation
        s.bloom = max(0, s.bloom + glow * 0.45)
        s.softness = max(0, s.softness + softness * 0.4)
        s.vignette = max(0, s.vignette + vignette * 0.4)
        // Films with their own way from light to print don't read all of those settings: the rest act on their print.
        if s.physical != nil {
            s.controls = PrintControls(warmth: warmth * 0.6, tint: tint * 0.5, contrast: 1 + contrast * 0.4, fade: fade,
                                       saturation: max(0, 1 + saturation * 0.6), grain: grain, halation: halation)
        } else if s.profile != nil {
            s.controls = PrintControls(contrast: 1 + contrast * 0.4, fade: fade)
        }
        return s
    }
}

/// Lets `FilmStock.with(id:)` find custom stocks from anywhere (the darkroom, the roll, previews).
enum StockRegistry {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stocks: [String: FilmStock] = [:]

    static func set(_ customs: [CustomStock]) {
        lock.lock(); defer { lock.unlock() }
        stocks = Dictionary(uniqueKeysWithValues: customs.map { ($0.id, $0.stock) })
    }

    static func stock(id: String) -> FilmStock? {
        lock.lock(); defer { lock.unlock() }
        return stocks[id]
    }
}

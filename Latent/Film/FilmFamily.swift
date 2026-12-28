import Foundation

/// The films in groups: a group shares the mark that's printed on its boxes.
enum FilmFamily: String, CaseIterable {
    case kodak, fujifilm, sunny, moody, wild, mono

    var mark: FilmMark {
        switch self {
        case .kodak: .stripes
        case .fujifilm: .stairs
        case .sunny: .sunrise
        case .moody: .moon
        case .wild: .zigzag
        case .mono: .wedge
        }
    }

    var films: [String] {
        switch self {
        case .kodak: ["gold-physical", "gold", "portrait", "vivid"]
        case .fujifilm: ["memory", "street", "verde", "mint", "slide"]
        case .sunny: ["clear", "honey", "valley", "sunny", "peach", "cream"]
        case .moody: ["coast", "pine", "dusk", "twilight", "night", "reel"]
        case .wild: ["cross", "bypass"]
        case .mono: ["press", "noir", "silver", "umber"]
        }
    }
}

extension FilmStock {
    /// The film in a few words, where its whole description doesn't fit.
    var gist: String { Self.gists[id] ?? "Made by you" }

    private static let gists = [
        "gold-physical": "Kodak Gold, warm and rich", "gold": "After Kodak Gold", "portrait": "After Kodak Portra", "vivid": "After Kodak Ektar",
        "memory": "Fujifilm, warm and dreamy", "street": "Fujifilm, faded and misty", "verde": "After Fujifilm Superia", "mint": "After Fujifilm Pro 400H", "slide": "After Fujifilm Velvia",
        "clear": "True colour, fine grain", "honey": "Golden and glowing", "valley": "Late sun, green hills", "sunny": "Holiday snapshots", "peach": "Warm drugstore print",
        "cream": "Bright, pale and creamy", "coast": "Airy, teal and sand", "pine": "Deep, moody greens", "dusk": "Faded and rosy", "twilight": "Blue hour, warm lights",
        "night": "Teal dark, red halos", "reel": "Teal and orange", "cross": "Loud, acid colour", "bypass": "Silvery and hard",
        "press": "Bold black and white", "noir": "Gritty black & white", "silver": "Smooth black & white", "umber": "Brown-toned, soft grain",
    ]
}

import Foundation

/// One knock against the hand: when it comes, how hard, and how sharp (0 a dull thud, 1 a hard click). `lasts`: a push instead of a knock.
struct Knock: Equatable {
    var at = 0.0
    var strength: Float
    var sharp: Float
    var lasts = 0.0
}

/// Everything the camera can say to the hand, and what each is made of. The sounds are cut to the same times, so what's heard is what's felt.
enum Feel: CaseIterable {
    /// The shutter; and its two halves, for a slow one: open now, closed when the light has been let in.
    case shutter, open, closed
    case advance
    case third, thirdFast, whole, rest, stop
    case selection, lift, land, caught, level, refused, success
    case developing, developed

    var knocks: [Knock] {
        switch self {
        case .shutter: Feel.open.knocks + [Knock(at: 0.06, strength: 0.42, sharp: 0.25)]
        case .open: [Knock(strength: 1, sharp: 0.9)]
        case .closed: [Knock(strength: 0.6, sharp: 0.45)]

        case .advance: WindOn.knocks

        // A dial's clicks differ in weight and in sharpness: the finer the step, the thinner the click.
        case .third: [Knock(strength: 0.38, sharp: 0.8)]
        case .thirdFast: [Knock(strength: 0.22, sharp: 0.8)]
        case .whole: [Knock(strength: 0.68, sharp: 0.55)]
        case .rest: [Knock(strength: 1, sharp: 0.3)]
        case .stop: [Knock(strength: 0.75, sharp: 0.05), Knock(strength: 0.5, sharp: 0, lasts: 0.045)]

        case .selection: [Knock(strength: 0.42, sharp: 0.6)]
        case .lift: [Knock(strength: 0.6, sharp: 0.5)]
        case .land: [Knock(strength: 0.65, sharp: 0.3), Knock(at: 0.055, strength: 0.2, sharp: 0.15)]
        // Light and round: something small dropping into its place.
        case .caught: [Knock(strength: 0.3, sharp: 0.2)]
        // Only just there: it comes by itself, however often the hand passes level.
        case .level: [Knock(strength: 0.28, sharp: 0.6)]
        // A catch that won't give; and one that does.
        case .refused: [Knock(strength: 0.65, sharp: 0.35), Knock(at: 0.09, strength: 0.65, sharp: 0.35)]
        case .success: [Knock(strength: 0.4, sharp: 0.4), Knock(at: 0.12, strength: 0.75, sharp: 0.65)]

        case .developing: [Knock(strength: 1, sharp: 0.1, lasts: 2.75)]        // shaped by `swell`
        case .developed: [Knock(strength: 0.55, sharp: 0.15), Knock(strength: 0.4, sharp: 0.1, lasts: 0.12)]
        }
    }

    /// How a long push rises and falls: time and strength. The print is up at 2.6 s, as `Motion.develop`; what's left is the hand letting go.
    var swell: [(at: Double, strength: Float)] {
        switch self {
        case .developing: [(0, 0), (0.5, 0.05), (1.3, 0.11), (2.1, 0.19), (2.6, 0.27), (2.75, 0)]
        case .developed: [(0, 1), (0.12, 0)]
        default: []
        }
    }

    /// Answers to a finger are worth nothing late. These have their own time.
    var canWait: Bool { self == .advance || self == .developing || self == .developed || self == .success || self == .closed || self == .caught }
}

/// The film winding on: the lever takes hold, the ratchet runs faster and faster under the thumb, the film stops it dead, the lever springs home.
enum WindOn {
    static let lever = 0.0
    static let teeth: [Double] = {
        var t = 0.05, gap = 0.048
        return (0..<8).map { _ in defer { t += gap; gap *= 0.89 }; return t }
    }()
    static let end = 0.33, home = 0.43

    static var knocks: [Knock] {
        [Knock(at: lever, strength: 0.5, sharp: 0.45)]
            + teeth.enumerated().map { i, t in Knock(at: t, strength: 0.26 + 0.02 * Float(i), sharp: 0.75) }
            + [Knock(at: end, strength: 0.85, sharp: 0.25), Knock(at: home, strength: 0.32, sharp: 0.6)]
    }
}

/// Keeps a dial's clicks apart when it's spun: the ones too close to feel are dropped, never saved up, and the thirds go quiet so that the whole stops
/// still stand out.
struct ClickGate {
    /// Closer than this, two clicks are one buzz.
    static let apart = 0.028
    static let fast = 0.055
    private var last = -Double.infinity
    private var weight = 0

    mutating func pass(_ feel: Feel, at now: Double) -> Feel? {
        let weight = feel == .rest ? 2 : feel == .whole ? 1 : 0
        let gap = now - last
        guard gap >= Self.apart || weight > self.weight else { return nil }
        last = now; self.weight = weight
        return feel == .third && gap < Self.fast ? .thirdFast : feel
    }
}

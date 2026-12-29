import Foundation

/// Everything the tools in the roll can set on a frame. A change always carries all of it, so the newest one says how the frame should end up.
struct FrameEdit: Codable, Equatable {
    var stockID: String
    var strength, push, cropShift: Double
    /// Nil: only `cropShift`. Use `framing`.
    var crop: FreeCrop?
    var aspect: AspectRatio?
    var dateStamp: Bool, border: FrameStyle
    var leak: Double, dust: Bool
    var lens: PortraitLens?, blur, focus: Double
    var grain: Double, halation: Bool, flare: Double
    var expired: Double, crisp: Bool, scanner: ScannerLook?

    /// How a frame is printed now. `blur`: for a frame that hasn't had any.
    init(stockID: String, recipe r: DevelopOptions, blur standard: Double) {
        self.stockID = stockID
        strength = r.strength ?? 1; push = r.pushPull ?? 0; cropShift = r.crop == nil ? r.cropShift ?? 0 : 0; crop = r.crop
        aspect = r.aspect
        dateStamp = r.dateStamp; border = r.frame
        leak = r.lightLeak ?? 0; dust = r.dust ?? false
        lens = r.portraitLens; blur = r.blurAmount ?? standard; focus = r.focusDepth ?? 0.8
        grain = r.grainAmount; halation = r.halation; flare = r.flareStrength
        expired = r.expired ?? 0; crisp = r.crisp ?? false; scanner = r.scanner
    }

    /// Where and how it's cut from the negative, within its shape. One that's only been slid one way stays as such crops always were.
    var framing: FreeCrop {
        get { crop ?? FreeCrop(x: cropShift, y: cropShift) }
        set {
            let plain = newValue == FreeCrop(x: newValue.x, y: newValue.x)
            crop = plain ? nil : newValue; cropShift = plain ? newValue.x : 0
        }
    }

    /// Before a frame's own have been read.
    static let blank = FrameEdit(stockID: "", recipe: DevelopOptions(), blur: 0.6)

    func write(to o: inout DevelopOptions) {
        o.strength = strength; o.pushPull = push; o.aspect = aspect; o.dateStamp = dateStamp; o.frame = border
        o.cropShift = cropShift == 0 ? nil : cropShift; o.crop = crop
        o.lightLeak = leak > 0 ? leak : nil; o.dust = dust ? true : nil
        o.portraitLens = lens; o.blurAmount = blur; o.focusDepth = focus
        o.grainAmount = grain; o.halation = halation; o.flareAmount = flare
        o.expired = expired > 0.01 ? expired : nil; o.scanner = scanner; o.crisp = crisp ? true : nil
    }
}

/// A change to a frame that isn't on its print yet.
@MainActor
final class PendingEdit {
    let edit: FrameEdit
    /// How often the app closed on it before.
    let tries: Int
    /// It's being developed; until then a newer change to the same frame takes its place.
    var started = false
    /// How it went, once it's done; nil if it was dropped.
    var said: String?
    /// Its value: whether the frame was changed.
    var task: Task<Bool, Never>!

    init(_ edit: FrameEdit, tries: Int) { self.edit = edit; self.tries = tries }
}

/// The changes not on their prints yet, on disk, so that one the app was closed on isn't lost.
struct KeptEdits {
    struct Entry: Codable { var edit: FrameEdit, tries: Int }
    let url: URL

    func read() -> [String: Entry] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func write(_ entries: [String: Entry]) {
        if entries.isEmpty { try? FileManager.default.removeItem(at: url) }
        else { try? JSONEncoder().encode(entries).write(to: url, options: .atomic) }
    }
}

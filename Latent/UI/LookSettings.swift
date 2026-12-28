import SwiftUI

/// One thing the options page sets, or the photo size from Settings.
enum LookSetting: CaseIterable {
    case mode, timer, flash, raw
    case grain, flare
}

/// Everything set for the next photos, all at once: to see what's switched on, to put it all back, and to undo that.
struct LookSettings: Equatable {
    enum Mode { case photo, pano }
    enum RAW { case normal, full, zero }

    var mode = Mode.photo, timer = 0, flash = FlashSetting.off
    /// Set once, in Settings.
    var raw = RAW.normal
    var grain = 1.5, flare = 0.0

    static let plain = LookSettings()

    /// Back to normal. The photo size stays: it isn't on the same page. `keepingCamera`: a panorama is running, and can't change underneath it.
    func reset(keepingCamera: Bool) -> LookSettings {
        var new = Self.plain
        new.raw = raw
        if keepingCamera { new.mode = mode; new.timer = timer; new.flash = flash }
        return new
    }

    /// What's switched on that changes how the photo is taken, in a word or two each, for the viewfinder. Grain and flare are taste, not a state:
    /// they'd be there for good.
    var said: [(setting: LookSetting, words: String)] {
        var out: [(LookSetting, String)] = []
        if mode == .pano { out.append((.mode, "Panorama")) }
        if timer > 0 { out.append((.timer, "\(timer) s")) }
        if flash != .off, mode == .photo { out.append((.flash, flash == .auto ? "Auto flash" : "Flash")) }
        if raw != .normal { out.append((.raw, raw == .zero ? "Zero" : "48MP")) }
        return out
    }

    /// The same, for VoiceOver.
    static func spoken(_ setting: LookSetting, _ words: String) -> String {
        setting == .timer ? "Self-timer, \(LookLabels.spoken(words))" : LookLabels.spoken(words)
    }
}

@MainActor
extension LookSettings {
    init(_ model: AppModel) {
        let p = model.prefs
        mode = p.panoMode ? .pano : .photo
        timer = model.timerSeconds; flash = model.flash
        raw = p.zeroProcess ? .zero : p.highResolution ? .full : .normal
        grain = p.grainAmount; flare = p.flareAmount
    }

    /// Sets the app to these.
    func set(_ model: AppModel) {
        model.prefs.grainAmount = grain; model.prefs.flareAmount = flare
        if !model.captureBusy { model.timerSeconds = timer; model.flash = flash }
        Self.use(mode, model); Self.use(raw, model)
    }

    /// Switches one thing back to normal, from its tag on the viewfinder.
    static func turnOff(_ setting: LookSetting, _ model: AppModel) {
        switch setting {
        case .mode: use(.photo, model)
        case .timer: model.timerSeconds = 0
        case .flash: model.flash = .off
        case .raw: use(.normal, model)
        case .grain: model.prefs.grainAmount = plain.grain
        case .flare: model.prefs.flareAmount = plain.flare
        }
    }

    static func use(_ mode: Mode, _ model: AppModel) {
        guard !model.captureBusy, LookSettings(model).mode != mode else { return }
        if mode == .photo { model.cancelPanorama() }
        model.prefs.panoMode = mode == .pano
    }

    /// 12MP, 48MP and Zero are one choice: Zero (single-frame Bayer RAW) is always 12MP.
    static func use(_ raw: RAW, _ model: AppModel) {
        guard !model.captureBusy else { return }
        let p = model.prefs
        if p.zeroProcess != (raw == .zero) { p.zeroProcess = raw == .zero; model.camera.setZero(raw == .zero) }
        if p.highResolution != (raw == .full) { p.highResolution = raw == .full; model.camera.setHighResolution(raw == .full) }
    }
}

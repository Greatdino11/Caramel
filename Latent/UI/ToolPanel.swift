import SwiftUI

enum DevelopTool: String, CaseIterable, Identifiable {
    case film = "FILM", light = "LIGHT", crop = "CROP", effects = "EFFECTS", lens = "LENS", lab = "LAB"
    var id: String { rawValue }
    /// As it's shown and spoken. The raw value is what "-tool LAB" asks for.
    /// `light` goes by the name its dial has on the camera.
    var name: String { self == .light ? "Exposure" : rawValue.capitalized }

    func symbol(_ on: Bool) -> String {
        switch self {
        case .film: on ? "film.fill" : "film"
        case .light: on ? "sun.max.fill" : "sun.max"
        case .effects: on ? "aqi.medium" : "aqi.low"
        case .lab: on ? "flask.fill" : "flask"
        case .lens: "camera.aperture"
        case .crop: "crop"
        }
    }
}

extension FrameEdit {
    /// These settings with one tool's taken from others.
    func taking(_ tool: DevelopTool, from o: FrameEdit) -> FrameEdit {
        var e = self
        switch tool {
        case .film: e.stockID = o.stockID; e.strength = o.strength
        case .light: e.push = o.push
        case .effects: e.grain = o.grain; e.halation = o.halation; e.flare = o.flare; e.crisp = o.crisp; e.leak = o.leak; e.dust = o.dust; e.dateStamp = o.dateStamp
        case .lab: e.expired = o.expired; e.scanner = o.scanner
        case .lens: e.lens = o.lens; e.blur = o.blur; e.focus = o.focus
        case .crop: e.aspect = o.aspect; e.cropShift = o.cropShift; e.crop = o.crop; e.border = o.border
        }
        return e
    }

    /// Whether they'd make the same print. Sliders leave tiny differences behind; blur and focus do nothing without a lens.
    func prints(like o: FrameEdit) -> Bool {
        func tidy(_ e: FrameEdit) -> FrameEdit {
            var t = e
            for path in [\FrameEdit.strength, \.push, \.leak, \.blur, \.focus, \.grain, \.flare, \.expired] {
                t[keyPath: path] = (t[keyPath: path] * 1000).rounded() / 1000 + 0          // + 0: no minus zero
            }
            t.framing = t.framing.tidied
            if t.lens == nil { t.blur = 0; t.focus = 0 }
            return t
        }
        return tidy(self) == tidy(o)
    }

    /// It has a scanner's look or was made old: hardly ever, so the tool for it only comes with a photo that has.
    var hasLab: Bool { scanner != nil || expired > 0.01 }

    func changed(_ tool: DevelopTool, since first: FrameEdit) -> Bool { !prints(like: taking(tool, from: first)) }
}

/// What can be done to the open photo: the tools' names, and the one that's chosen. `edit` is what they show; `apply` develops it.
struct ToolPanel: View {
    @Environment(AppModel.self) private var model
    let item: RollItem
    @Binding var tool: DevelopTool
    @Binding var edit: FrameEdit
    /// The frame `edit` is of: right after a swipe it isn't `item` yet.
    let loadedFor: String
    let negativeSize: CGSize?
    /// For a picture that keeps up with a slider while it moves.
    let preview: EditPreview
    /// Puts the photo on another film.
    let use: (String) -> Void
    let apply: () -> Void
    /// Develops a push/pull that hadn't settled when it's left.
    let settle: () -> Void
    /// Put away: nothing to see, but a change still being developed goes on showing on the photo.
    var away = false
    /// The tools are there, if out of sight: making them takes a moment, and Edit mustn't wait for it.
    @Binding var made: Bool

    /// The photo as it is on the roll, read once per print.
    @State private var paper: Paper?
    /// The photo the page has come to rest on: small pictures are only made for that one.
    @State private var rested: String?
    /// The print there was when developing began.
    @State private var started: RollItem?

    private struct Paper {
        let item: RollItem
        let recipe: DevelopOptions
        let hasDepth: Bool
        /// Its settings now, and when it was taken.
        let edit, first: FrameEdit
    }
    private var here: Bool { loadedFor == item.id && paper?.item.id == item.id }

    var body: some View {
        VStack(spacing: 10) {
            if made || !away {
                ToolNames(tool: $tool, tools: tools, changed: Set(tools.filter(changed)), putBack: putBack)
                chosen
            }
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        // They come up with the photo, once what was there before is gone.
        .opacity(away ? 0 : 1).animation(away ? Motion.swapOut : Motion.swapIn, value: away)
        .offset(y: away && !Motion.isReduced ? 24 : 0)
        .frame(height: away ? 0 : nil, alignment: .bottom)              // in their place from the start: it's the photo that makes room
        .allowsHitTesting(!away).accessibilityHidden(away)
        .deckType()
        .onChange(of: item, initial: true) { old, new in
            if old.id != new.id { preview.clear() }
            read()
        }
        .onChange(of: edit) { showChange() }
        .onChange(of: model.isActive) { if !model.isActive { preview.clear() } }
        .onDisappear { preview.clear(); QuickRoom.letGo() }
        .task(id: Resting(id: item.id, away: away)) {
            if rested != item.id { rested = nil } else if !away { return }
            // Put away, only the films under the photo can be asked for: ready a little later, for a photo that's stayed on.
            try? await Task.sleep(for: .milliseconds(away ? 800 : 300))
            guard !Task.isCancelled else { return }
            made = true
            if !away { rested = item.id }
            if let paper, item.hasNegative { _ = try? await QuickRoom.scene(item.negativeURL, format: paper.recipe.negativeFormat) }
            // One that's being looked at for longer may well be edited: it's there on every film by then.
            guard away, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { rested = item.id }
        }
        .onChange(of: model.isDeveloping(item.id)) { _, busy in if busy { started = item } }
        .task(id: Printing(item: item, busy: model.isDeveloping(item.id))) { await swapForPrint() }
    }

    private struct Resting: Equatable { let id: String, away: Bool }

    private var tools: [DevelopTool] {
        DevelopTool.allCases.filter { t in
            switch t {
            case .lens: paper?.hasDepth ?? item.hasDepth
            case .lab: tool == .lab || here && (edit.hasLab || paper?.first.hasLab == true)
            default: true
            }
        }
    }

    @ViewBuilder private var chosen: some View {
        ToolSpace {
            switch tool {
            case .film:
                FilmTool(item: item, edit: $edit, rested: rested == item.id, recipe: paper?.recipe, first: paper?.first.stockID,
                         use: use, apply: apply, reset: reset)
            case .light:
                LightTool(push: $edit.push, reset: reset)
                    .task(id: edit.push) {
                        // Develop once the dial has settled.
                        guard loadedFor == item.id else { return }
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled, let now = model.roll.item(id: item.id), edit.push != model.latestEdit(for: now).push else { return }
                        apply()
                    }
                    .onDisappear { settle() }           // another tool, before it had
            case .effects: EffectsTool(edit: $edit, apply: apply, reset: reset)
            case .lab:
                LabTool(item: item, edit: $edit, rested: rested == item.id, print: paper?.edit, recipe: paper?.recipe, apply: apply, reset: reset)
            case .lens: LensTool(edit: $edit, standard: model.prefs.portraitLens, focusByItself: focusByItself, apply: apply, reset: reset)
            case .crop:
                CropTool(edit: $edit, negativeSize: negativeSize, bordered: edit.border != .none || paper.map { $0.edit.border != .none || $0.first.border != .none } == true, apply: apply, reset: reset)
                    .task(id: edit.framing.tilt) {
                        // Develop once the wheel has settled.
                        guard loadedFor == item.id else { return }
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled, let now = model.roll.item(id: item.id), edit.changed(.crop, since: model.latestEdit(for: now)) else { return }
                        apply()
                    }
                    .onDisappear { settle() }           // another tool, before it had
            }
        }
        .id(tool)
    }

    // MARK: what's been changed

    private func changed(_ t: DevelopTool) -> Bool {
        guard here, let paper else { return false }
        return edit.changed(t, since: paper.first)
    }

    private func putBack(_ t: DevelopTool) {
        guard here, let paper else { return }
        Feedback.click(.rest)
        withAnimation(Motion.quiet) { edit = edit.taking(t, from: paper.first) }
        apply()
    }

    private var reset: (() -> Void)? {
        // A film deleted since can't be gone back to here; Back to original keeps its print.
        guard changed(tool), tool != .film || paper.map({ FilmStock.with(id: $0.first.stockID) != nil }) == true else { return nil }
        return { putBack(tool) }
    }

    private func read() {
        let recipe = model.roll.recipe(for: item), blur = model.prefs.blurAmount
        let now = FrameEdit(stockID: item.stockID, recipe: recipe, blur: blur)
        paper = Paper(item: item, recipe: recipe, hasDepth: item.hasDepth, edit: now,
                      first: model.roll.original(of: item).map { FrameEdit(stockID: $0.stockID, recipe: $0.recipe, blur: blur) } ?? now)
    }

    // MARK: showing it

    private struct Printing: Equatable { let item: RollItem, busy: Bool }

    /// Whether the print on the roll already is what the tools say.
    private var isPrinted: Bool {
        guard let paper, paper.item == item else { return false }
        return edit.prints(like: paper.edit)
    }

    private func showChange() {
        guard here, let paper else { return }
        // Back to how it was while something else is still developing: the page keeps the last quick picture until that's done, so it needs this one.
        if isPrinted, !model.isDeveloping(item.id) { preview.clear(); return }
        guard let film = edit.film(for: item, recipe: paper.recipe) else { return }
        preview.show(edit, of: item, recipe: paper.recipe, stock: film)
    }

    /// Takes the quick picture away once the real print can be shown in its place.
    private func swapForPrint() async {
        guard preview.frame == item.id, !model.isDeveloping(item.id) else { return }
        if isPrinted {
            _ = await model.roll.thumbnail(for: item, maxPixel: 2400)           // as the page loads it: it's there when this is
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled, isPrinted { preview.clear() }
        } else {
            // Developing ended and the print is still the old one: it failed, so don't go on showing something that isn't so.
            let shown = edit
            if started != item { try? await Task.sleep(for: .seconds(3)) }      // a new print, and something changed since: more is coming
            if !Task.isCancelled, edit == shown, !isPrinted { preview.clear() }
        }
    }

    private func focusByItself() {
        guard let depth = try? Data(contentsOf: item.depthURL) else { return }
        let asked = item
        Task {
            guard let f = await Darkroom.shared.autoFocus(depth: depth) else { return }
            guard model.frameOpen == asked.id else {           // swiped on meanwhile: it's for the frame it was asked for
                var e = model.latestEdit(for: asked)
                e.focus = f; e.lens = e.lens ?? model.prefs.portraitLens
                model.edit(asked.id, to: e)
                return
            }
            edit.focus = f
            if edit.lens == nil { edit.lens = model.prefs.portraitLens }
            apply()
        }
    }
}

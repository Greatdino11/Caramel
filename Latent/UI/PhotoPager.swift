import ImageIO
import SwiftUI

/// A photo from the roll. It opens to be looked at, with only the film, the date and what's wanted most round it; Edit brings out the tools.
/// Tapping the photo puts everything away.
struct PhotoPager: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: String
    /// Closes it. The photo goes on from where it's let go of; nil if there's none to follow.
    var close: (PhotoFlight?) -> Void
    var exit: () -> Void
    /// The photo is being pulled off its page (true) or is back on it: what's underneath shows meanwhile.
    var pulling: (Bool) -> Void = { _ in }

    @State private var viewing = Viewing()
    @State private var area = CGRect.zero
    @State private var comparing = false
    @State private var original: UIImage?
    @State private var originalFor: String?
    @State private var tool: DevelopTool = UserDefaults.standard.string(forKey: "tool").flatMap(DevelopTool.init) ?? .film     // "-tool LAB" for screenshots
    /// The tools are out. They stay out from photo to photo, but a photo is always opened to look at it.
    @State private var editing = Self.startsEditing
    /// How tall the tools are, so that a photo without any keeps the same place.
    @State private var toolsHeight: CGFloat = 194
    /// The tools have been made, out of sight: they're ready when Edit is pressed.
    @State private var toolsMade = false
    /// The frame whose latest change is being undone: what the tools show for it isn't what it will be.
    @State private var takingBack: String?
    /// Counts the changes made with the tools, to tell whether there was one since.
    @State private var changes = 0
    @State private var message: Message?
    /// The film a photo was left on when the app was: said on coming back.
    @State private var keptAway: String?
    @State private var confirmDelete = false
    @State private var showInfo = false

    /// The frame's settings as the tools show them; read from its recipe whenever the frame changes.
    @State private var edit = FrameEdit.blank
    /// The negative's size, to know which way the crop can slide.
    @State private var negativeSize: CGSize?
    @State private var sharing = false
    /// The frame `edit` is of.
    @State private var loadedFor = ""
    /// Its first print's settings.
    @State private var takenAs = FrameEdit.blank
    @State private var preview = EditPreview()

    private static var startsEditing: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "tool") != nil         // "-tool LIGHT" for screenshots
        #else
        false
        #endif
    }
    private var item: RollItem? { model.roll.item(id: selection) }

    /// Something to say over the photo, for a moment. `stays`: until there's something else to say.
    /// `undo`: it can be taken back from here. `of`: it's about that photo, not the one that's open.
    private struct Message: Equatable { let id = UUID(); let text: String; var stays = false, undo = false; var of: String? }

    var body: some View {
        let item = item
        ZStack {
            Backdrop(viewing: viewing)
            photo(item)
            VStack(spacing: 0) {
                Color.clear
                    .overlay {
                        if tool == .crop, editing, let item, item.hasNegative, loadedFor == item.id {
                            CropOverlay(item: item, edit: $edit, negativeSize: negativeSize, apply: apply, preview: preview, zoomed: viewing.zoomed).transition(.opacity)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0; if model.stage.viewer != $0 { model.stage.viewer = $0 } }
                controls(item)
            }
            .modifier(StepsBack(viewing: viewing))
            PhotoLabels(viewing: viewing, comparing: comparing, area: area)
        }
        .overlay(alignment: .top) {
            if let message {
                Group {
                    if message.undo { Toast(text: message.text, button: "Undo", hint: "Undo", action: { if let of = message.of { undo(of: of) } else { undo() } }) { self.message = nil } }
                    else { Toast(text: message.text).onTapGesture { self.message = nil } }
                }
                .id(message.id).padding(.top, Space.s).padding(.horizontal, Space.edge)
            }
        }
        .animation(Motion.quiet, value: message)
        .task(id: message) {
            guard let message, !message.stays else { return }
            try? await Task.sleep(for: .seconds(message.undo ? 6 : max(2.2, Double(message.text.count) * 0.06)))
            if !Task.isCancelled, self.message == message { self.message = nil }
        }
        .onChange(of: selection, initial: true) { old, new in
            // A push/pull still settling on the frame being left would be lost: develop it now. The frame just left gets
            // its single Photos update, after any change still in line for it.
            let kept = old != new ? keeps() : nil, left = loadedFor
            if old != new, !model.isDeveloping(old), hasNews(old) { model.flushPhotos([old]) }
            load()
            // It's no longer in sight, so it's said here.
            if let kept { say("Last photo kept on \(kept)", undo: true, of: left) }
        }
        .onChange(of: model.isActive) {
            if !model.isActive { keptAway = keeps() ?? keptAway }
            else if let film = keptAway { keptAway = nil; say("Kept on \(film)", undo: true) }
        }
        .onChange(of: model.roll.items) { was, items in
            // What was in the tray has landed: on to it.
            guard selection == PhotoPages.tray else { return }
            let known = Set(was.map(\.id))
            if let fresh = items.first(where: { !known.contains($0.id) }) { selection = fresh.id }
        }
        .onChange(of: model.isDeveloping) { _, still in
            guard !still, selection == PhotoPages.tray else { return }
            if let newest = model.roll.items.first { selection = newest.id } else { close(nil) }
        }
        .onDisappear { settle() }
        // Flicking through films makes nothing. The one that's stayed on is developed.
        .task(id: Tried(frame: loadedFor, film: edit.stockID)) {
            guard !editing else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            // Said at once: it's on its way, and can already be stopped.
            if let film = keeps() { say("Kept on \(film)", undo: true) }
        }
        .sheet(isPresented: $showInfo) { if let item { PhotoInfo(item: item) } }
        .sheet(isPresented: $sharing) {
            if let item {
                SharePhotoSheet(item: item) { said, ok in
                    if loadedFor == item.id { say(said) }
                    ok ? Feedback.success() : Feedback.refused()
                }
            }
        }
        #if DEBUG
        .task { await pose() }
        #endif
    }

    private struct Tried: Equatable { let frame, film: String }

    // MARK: pieces

    private func photo(_ item: RollItem?) -> some View {
        PhotoPagesView(viewing: viewing, preview: preview, open: selection, area: area,
                       actions: .init(open: { selection = $0 }, close: close, pulling: pulling, compare: compare, info: { if item != nil { showInfo = true } }))
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(item.map(name) ?? "Photo being developed")
            .accessibilityValue(comparing ? "Without the film" : model.isDeveloping(selection) ? "Developing a change" : "")
            .accessibilityAddTraits(.isImage)
            .accessibilityHint("Swipe up or down for another photo")
            .accessibilityAdjustableAction { turnPage($0 == .increment ? 1 : -1) }
            .accessibilityScrollAction { edge in
                if edge == .trailing { turnPage(1) } else if edge == .leading { turnPage(-1) }
            }
            .accessibilityAction { viewing.pages?.setAlone(!viewing.alone) }
            .accessibilityAction(.escape) { viewing.pages?.close() }
            .accessibilityActions {
                if let item {
                    if item.hasNegative { Button(comparing ? "Show it with the film" : "Show it without the film") { compare(!comparing) } }
                    if model.canUndo(item.id) || model.isDeveloping(item.id) { Button("Undo the last change") { undo() } }
                    Button("Details") { showInfo = true }
                    if !editing { Button("Delete") { confirmDelete = true } }
                }
                Button("Close") { viewing.pages?.close() }
            }
    }

    private func name(_ item: RollItem) -> String {
        "Photo on \(model.stock(for: item)?.displayName ?? "a deleted film"), \(item.date.formatted(.dateTime.day().month(.wide))), \(item.date.formatted(date: .omitted, time: .shortened))"
    }

    private func turnPage(_ n: Int) {
        viewing.pages?.turnPage(by: n)
        if let now = self.item { AccessibilityNotification.PageScrolled(name(now)).post() }
    }

    /// Everything round the photo.
    private func controls(_ item: RollItem?) -> some View {
        VStack(spacing: 0) {
            PhotoCaption(viewing: viewing, open: selection, edit: loadedFor == selection ? edit : nil, takenOn: takenAs.stockID,
                         editing: editing, comparing: comparing, tryOn: tryOn, compare: compare, info: { showInfo = true })
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.s).padding(.bottom, editing ? Space.s : 0)
                .deckLine()
            if !editing {
                PhotoStrip(viewing: viewing, open: selection).padding(.vertical, Space.xs).transition(.swap)
            }
            if let item, item.hasNegative {
                // Put away, it's still there: it shows a change until its print is made.
                ToolPanel(item: item, tool: $tool, edit: $edit, loadedFor: loadedFor, negativeSize: negativeSize, preview: preview,
                          use: use, apply: apply, settle: { settle() }, away: !editing, made: $toolsMade)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if editing, $0 > 60 { toolsHeight = $0 } }
            } else if editing {
                Text(item == nil ? "It can be changed as soon as it's developed." : Self.noNegative)
                    .font(Theme.note).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                    .padding(.horizontal, Space.xl)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).frame(height: toolsHeight)
                    .deckLine()
                    .transition(.swap)
            }
            bar(item)
        }
        .overlay(alignment: .top) {
            DevelopLine(busy: model.isDeveloping(selection) || selection == PhotoPages.tray, seconds: model.lastDevelopSeconds ?? 1.5)
                .id(selection)
                .padding(.horizontal, Space.edge)
        }
        .background { Ground(viewing: viewing) }
    }

    private static let noNegative = "Taken before negatives were kept, so its film can't be changed."

    private func bar(_ item: RollItem?) -> some View {
        RollBottomBar(done: editing) {
            // The outer buttons stay where they are and change what they do; the inner ones go.
            let can = !editing || item.map { model.canUndo($0.id) || model.isDeveloping($0.id) } ?? false
            HStack(spacing: Space.m) {
                Button { if editing { undo() } else { viewing.pages?.close() ?? close(nil) } } label: {
                    RoundIcon(systemName: editing ? "arrow.uturn.backward" : "square.grid.2x2", tint: can ? Theme.label : Theme.dim, title: editing ? "Undo" : "Roll")
                }
                .disabled(!can)
                .accessibilityLabel(editing ? "Undo the last change" : "All photos")
                if !editing {
                    Button(action: share) { RoundIcon(systemName: "square.and.arrow.up", tint: item == nil ? Theme.dim : Theme.label, title: "Share") }
                        .disabled(item == nil)
                        .accessibilityLabel("Share")
                        .transition(.swap)
                }
            }
        } center: {
            if editing { Feedback.click(.rest); turnEditing(false) } else { exit() }
        } trailing: {
            let film = editing ? item.flatMap { model.originalFilm(of: $0) } : nil, can = editing ? film != nil : item != nil
            HStack(spacing: Space.m) {
                if !editing {
                    Button {
                        guard item?.hasNegative == true else { say(Self.noNegative); Feedback.refused(); return }
                        Feedback.selection(); turnEditing(true)
                    } label: { RoundIcon(systemName: "slider.horizontal.3", tint: item?.hasNegative == true ? Theme.label : Theme.dim, title: "Edit") }
                        .disabled(item == nil)
                        .accessibilityLabel("Edit")
                        .transition(.swap)
                }
                Button {
                    guard editing else { confirmDelete = true; return }
                    guard let item else { return }
                    Feedback.selection()
                    model.dropWaiting(item.id); goBack(item.id) { try await model.backToOriginal(item.id) }
                } label: { RoundIcon(systemName: editing ? "clock.arrow.circlepath" : "trash", tint: can ? Theme.label : Theme.dim, title: editing ? "Original" : "Delete") }
                        .disabled(!can)
                        .accessibilityLabel(editing ? "Back to the original\(film.map { ", \($0)" } ?? "")" : "Delete")
                        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            let linked = item.map { model.roll.photosID(for: $0) != nil } == true
                            if linked {
                                Button("Delete from Caramel and Photos", role: .destructive) { deleteCurrent(everywhere: true) }
                            }
                            Button(linked ? "Delete from Caramel only" : "Delete", role: .destructive) { deleteCurrent(everywhere: false) }
                        } message: {
                            if let item, model.roll.photosID(for: item) != nil {
                                Text("It's saved in Photos. Deleting from Photos too moves it to Recently Deleted there. ") + RollGrid.putBack(1)
                            } else {
                                RollGrid.putBack(1)
                            }
                        }
            }
        }
        .buttonStyle(.press(.key))
    }

    private func turnEditing(_ on: Bool) {
        settle()
        func go() {
            withAnimation(Motion.isReduced ? Motion.fade : Motion.settle) { editing = on }
            AccessibilityNotification.ScreenChanged().post()
        }
        // Making the tools takes long enough to lose the start of the move: pressed before they were ready, they're made first.
        guard on, !toolsMade else { go(); return }
        toolsMade = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: go)
    }

    private func say(_ text: String?, stays: Bool = false, undo: Bool = false, of: String? = nil) {
        message = text.map { Message(text: $0, stays: stays, undo: undo, of: of) }
        if let text { AccessibilityNotification.Announcement(text).post() }
    }

    // MARK: without the film

    private func compare(_ on: Bool) {
        guard on != comparing, !on || item?.hasNegative == true else { return }
        withAnimation(Motion.fade) { comparing = on }
        guard on else { viewing.pages?.showPlain(nil, opening: .zero); return }
        Feedback.selection()
        loadOriginal()
    }

    /// The neutral print of its negative, in the place the photo has inside its border.
    private func loadOriginal() {
        guard let item else { return }
        let key = item.url.lastPathComponent + "\(item.stamp)", recipe = model.roll.recipe(for: item)
        func show(_ image: UIImage) {
            viewing.pages?.showPlain(image, opening: PrintBorder.opening(photo: image.size, border: recipe.frame))
        }
        if originalFor == key, let original { show(original); return }
        original = nil
        Task {
            guard let negative = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: item.negativeURL) }).value,
                  let cg = try? await Darkroom.shared.original(negative: negative, recipe: recipe) else { return }
            let image = UIImage(cgImage: cg)
            original = image; originalFor = key
            if comparing, selection == item.id { show(image) }
        }
    }

    /// Puts this frame on another film.
    private func use(_ id: String) {
        guard id != edit.stockID, FilmStock.with(id: id) != nil else { return }
        edit.stockID = id
        edit.strength = 1
        apply()
    }

    /// Shows this photo on another film. Nothing is made of it until it's left on it.
    private func tryOn(_ id: String) {
        guard let item, loadedFor == item.id, id != edit.stockID, id == item.stockID || FilmStock.with(id: id) != nil else { return }
        Feedback.selection()
        changes += 1
        edit = Self.tried(id, on: edit, before: [model.latestEdit(for: item), takenAs])
    }

    /// Only the film changes. Back on one it has been on, it's as strong as it was.
    static func tried(_ id: String, on edit: FrameEdit, before: [FrameEdit]) -> FrameEdit {
        if let was = before.first(where: { $0.stockID == id }) { return edit.taking(.film, from: was) }
        var e = edit
        e.stockID = id; e.strength = 1
        return e
    }

    /// Shares what's on screen: a film just put on is developed first.
    private func share() {
        guard let item else { return }
        Feedback.selection()
        let kept = settle(), change = model.pendingEdits[item.id]?.last
        guard kept != nil || change != nil else { sharing = true; return }
        if change != nil { say("Developing it first…", stays: true) }
        Task {
            let problem = await kept?.value
            _ = await change?.task.value
            guard selection == item.id, !editing, problem == nil else { return }
            say(nil); sharing = true
        }
    }

    // MARK: actions

    nonisolated static func pixelSize(_ url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: w, height: h)
    }

    private func load() {
        message = nil
        guard let item else { return }
        model.withdrawOffer(item.id)
        // As it will be: a change still in line for this frame counts, or the next one would undo it.
        edit = model.latestEdit(for: item)
        let first = model.roll.original(of: item) ?? (item.stockID, model.roll.recipe(for: item))
        takenAs = FrameEdit(stockID: first.stockID, recipe: first.recipe, blur: model.prefs.blurAmount)
        // Out of the way: it's read from a large file, and this is the moment a swipe goes on by itself.
        if loadedFor != item.id { negativeSize = nil }
        Task {
            let size = await Task.detached(priority: .userInitiated) { Self.pixelSize(item.negativeURL) }.value
            if loadedFor == item.id { negativeSize = size }
        }
        if tool == .lens && !item.hasDepth || tool == .lab && !edit.hasLab { tool = .film }
        loadedFor = item.id
    }

    /// Re-develops the current frame with everything the tools show, after a change to it that's still developing.
    private func apply() {
        guard let item else { return }
        changes += 1
        let id = item.id, mine = changes
        let change = model.edit(id, to: edit)
        Task {
            let changed = await change.task.value
            guard loadedFor == id, changes == mine, let said = change.said else { return }
            // The new print coming up says it by itself.
            if changed { AccessibilityNotification.Announcement("Developed").post() } else { say(said); Feedback.refused() }
        }
    }

    /// Develops what hadn't settled yet when its frame, tool or the app was left: a push/pull, or a film being tried.
    /// Its value: when a film that was being tried is on the print.
    @discardableResult
    private func settle() -> Task<String?, Never>? {
        guard takingBack != loadedFor, let left = model.roll.item(id: loadedFor), left.hasNegative else { return nil }
        var e = model.latestEdit(for: left)
        guard Self.unsettled(edit, e) else { return nil }
        e.push = edit.push; e = e.taking(.crop, from: edit)
        guard edit.stockID != e.stockID else { model.edit(left.id, to: e); return nil }
        e = e.taking(.film, from: edit)
        let id = left.id, mine = changes, kept = model.keepFilm(e, on: id)
        Task {
            guard let problem = await kept.value else {
                // Closed before it was kept: the roll says so.
                if model.frameOpen == nil, let name = FilmStock.with(id: e.stockID)?.name { model.offerUndo(id, what: "Photo kept on \(name)") }
                return
            }
            guard loadedFor == id, changes == mine else {
                if message?.of == id { say(problem); Feedback.refused() }          // it was said to be kept
                return
            }
            load(); say(problem); Feedback.refused()
        }
        return kept
    }

    /// Settles. The film the photo is kept on by that, if it wasn't on it.
    private func keeps() -> String? {
        let film = edit.stockID, was = model.roll.item(id: loadedFor)?.stockID
        return settle() != nil && film != was ? FilmStock.with(id: film)?.name : nil
    }

    private static func unsettled(_ shown: FrameEdit, _ asked: FrameEdit) -> Bool {
        shown.push != asked.push || shown.stockID != asked.stockID || shown.changed(.crop, since: asked)
    }

    private func undo() {
        guard let item else { return }
        Feedback.selection()
        // What hasn't settled is simply dropped.
        if Self.unsettled(edit, model.latestEdit(for: item)) { load(); say("Undone"); return }
        let work = model.takeBack(item.id)
        load()                                  // what was dropped is gone from the tools at once
        goBack(item.id) { try await work.value }
    }

    /// Takes back what was kept on a photo that was swiped away from.
    private func undo(of id: String) {
        Feedback.selection()
        message = nil
        let work = model.takeBack(id)
        Task {
            let said: String
            do { said = try await work.value } catch { said = error.localizedDescription }
            if !model.isDeveloping(id) { model.flushPhotos([id]) }
            if loadedFor == id { load() }
            say(said)
        }
    }

    /// Undo and Back to original: changes the frame, then shows its settings in the tools.
    private func goBack(_ id: String, _ change: @escaping () async throws -> String) {
        let before = changes
        takingBack = id
        Task {
            let said: String
            do { said = try await change() } catch { said = error.localizedDescription }
            if takingBack == id { takingBack = nil }
            guard model.frameOpen == id else { model.flushPhotos([id]); return }     // swiped on, or closed
            guard changes == before else { return }         // changed again since: the tools show that
            load()
            say(said)
        }
    }

    /// `everywhere`: also moves its Photos copy to Recently Deleted (same as deleting from the roll's selection).
    private func deleteCurrent(everywhere: Bool) {
        guard let item, let index = model.roll.items.firstIndex(where: { $0.id == item.id }) else { return }
        let items = model.roll.items
        let neighbour = index + 1 < items.count ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
        let moveOn = { if let neighbour { viewing.pages?.drop(); selection = neighbour } else { close(nil) } }
        guard everywhere else { model.delete([item]); moveOn(); return }
        say("Deleting…", stays: true)
        Task {
            // If Photos said no, nothing was deleted: stay on the frame and say so.
            if await model.deleteEverywhere([item]) { say(nil); moveOn() } else { say("Nothing was deleted") }
        }
    }

    /// Its Photos copy is behind.
    private func hasNews(_ id: String) -> Bool {
        model.roll.item(id: id).map { FileManager.default.fileExists(atPath: $0.photosStaleURL.path) } ?? false
    }

    #if DEBUG
    /// "-pose zoom" and so on: what a finger would have to do first, for screenshots.
    private func pose() async {
        guard let pose = UserDefaults.standard.string(forKey: "pose") else { return }
        if let n = UserDefaults.standard.string(forKey: "photo").flatMap(Int.init), model.roll.items.indices.contains(n) { selection = model.roll.items[n].id }
        try? await Task.sleep(for: .seconds(1.2))
        let pages = viewing.pages, middle = CGPoint(x: (pages?.bounds.midX ?? 0) + 40, y: 420)
        switch pose {
        case "alone": pages?.setAlone(true)
        case "zoom": pages?.page?.toggleZoom(at: middle)
        case "zoomtools": pages?.page?.toggleZoom(at: middle); try? await Task.sleep(for: .seconds(1)); pages?.setAlone(false)
        case "compare": compare(true)
        case "info": showInfo = true
        case "share": sharing = true
        case "ask": confirmDelete = true
        case "pull": pages?.posePull(CGFloat(UserDefaults.standard.double(forKey: "by")))
        case "tray": selection = PhotoPages.tray
        case "land":
            selection = PhotoPages.tray
            try? await Task.sleep(for: .seconds(1))
            selection = model.roll.items.first?.id ?? selection
        case "change": use(edit.stockID == "coast" ? "honey" : "coast")
        case "changed": use(edit.stockID == "coast" ? "honey" : "coast"); try? await Task.sleep(for: .seconds(4)); compare(false)
        case "try": tryOn(UserDefaults.standard.string(forKey: "on") ?? "memory")
        case "say": say("Saved to Photos", stays: true)
        case "delete": deleteCurrent(everywhere: false)
        default: break
        }
    }
    #endif
}

// MARK: - Pieces

/// Behind the photo: almost no colour, or black when there's only the photo. It clears as the photo is pulled away.
private struct Backdrop: View {
    let viewing: Viewing
    var body: some View {
        ZStack {
            Theme.surround
            Color.black.opacity(viewing.alone || viewing.turned ? 1 : 0)
        }
        // The roll stays in the shade while a photo is held over it, and lights up when it's let go.
        .opacity(1 - 0.7 * viewing.pull)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Under the controls, so that a zoomed photo doesn't run on beneath them.
private struct Ground: View {
    let viewing: Viewing
    var body: some View { Theme.surround.opacity(viewing.zoomed ? 1 : 0).ignoresSafeArea(edges: .bottom) }
}

/// What's round the photo goes when the photo is all there should be, and fades as it's pulled away.
private struct StepsBack: ViewModifier {
    let viewing: Viewing
    func body(content: Content) -> some View {
        content.opacity(viewing.controls)
            .allowsHitTesting(viewing.controls > 0.5)
            .accessibilityHidden(viewing.alone || viewing.turned)
            .persistentSystemOverlays(viewing.alone || viewing.turned ? .hidden : .automatic)
    }
}

/// Words over the photo: that it's shown without its film, and how large it's shown.
private struct PhotoLabels: View {
    let viewing: Viewing
    let comparing: Bool
    let area: CGRect
    @State private var size: String?

    var body: some View {
        ZStack {
            if comparing {
                Text("Without film").font(Theme.small).foregroundStyle(Theme.cocoa)
                    .padding(.horizontal, Space.m).padding(.vertical, 6)
                    .floating(on: true)
                    .padding(.top, Space.m)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
            if let size {
                Text(size).font(Theme.value).foregroundStyle(.primary)
                    .padding(.horizontal, Space.m).padding(.vertical, 6)
                    .floating()
                    .transition(.opacity)
                    .position(x: area.midX, y: viewing.alone ? area.maxY + 120 : area.maxY - 30)
                    .ignoresSafeArea()
            }
        }
        .deckType()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: viewing.size) {
            withAnimation(Motion.press) { size = viewing.size }
            guard viewing.size != nil else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { withAnimation(Motion.fade) { size = nil } }
        }
    }
}

/// Which film, and when. The other films are beside it, to see the photo on; while editing, they're among the tools.
private struct PhotoCaption: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    let viewing: Viewing
    let open: String
    /// The open photo's settings as they're shown, and the film it was taken on.
    let edit: FrameEdit?, takenOn: String
    let editing: Bool, comparing: Bool
    let tryOn: (String) -> Void
    let compare: (Bool) -> Void, info: () -> Void

    var body: some View {
        // The photo under the finger, before it's the one that's open.
        let id = viewing.passing ?? open, item = model.roll.item(id: id)
        HStack(spacing: Space.xs) {
            if let item, !editing, item.hasNegative { films(item).transition(.swap) } else if let item { film(item).transition(.swap) } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("New photo").font(Theme.heading).foregroundStyle(Theme.label)
                    Text("Just taken").font(Theme.note).foregroundStyle(Theme.soft)
                }
            }
            Spacer(minLength: 0)
            if editing, item?.hasNegative == true {
                Disc(symbol: comparing ? "circle.righthalf.filled" : "circle.lefthalf.filled", on: comparing)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in compare(true) }.onEnded { _ in compare(false) })
                    .accessibilityLabel("Without the film")
                    .accessibilityValue(comparing ? "On" : "Off")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { compare(!comparing) }
                    .transition(.swap)
            }
            if !editing, item != nil {
                Button(action: info) { Disc(symbol: "info") }.accessibilityLabel("Details").transition(.swap)
            }
        }
        .buttonStyle(.press)
        .frame(minHeight: 48)
    }

    private func films(_ item: RollItem) -> some View {
        let shown = item.id == open ? edit : nil, on = shown?.stockID ?? item.stockID, changed = shown != nil && takenOn != on
        let first = FilmStock.with(id: takenOn)?.name, when = Self.when(item.date)
        return VStack(alignment: .leading, spacing: 7) {
            PhotoFilms(films: FilmStock.choices(also: [shown == nil ? nil : takenOn, item.stockID, on].compactMap(\.self)), on: on, passing: viewing.passing != nil, use: tryOn)
            Text(changed && first != nil ? "Taken on \(first!) · \(when)" : when)
                .font(Theme.note).foregroundStyle(Theme.soft).lineLimit(size.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.75)
                .allowsHitTesting(false)
        }
    }

    private func film(_ item: RollItem) -> some View {
        // The one it's on now, though it may still be developing.
        let new = item.id == open && edit?.stockID != item.stockID ? edit.flatMap { FilmStock.with(id: $0.stockID) } : nil
        let film = (new ?? model.stock(for: item))?.displayName ?? "Deleted film"
        return Button(action: info) {
            VStack(alignment: .leading, spacing: 3) {
                Text(film).font(Theme.heading).foregroundStyle(Theme.label).lineLimit(1).minimumScaleFactor(0.7)
                Text(Self.when(item.date)).font(Theme.note).foregroundStyle(Theme.soft).lineLimit(size.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
            }
            .fingertip()
        }
        .accessibilityLabel("Film: \(film). \(Self.when(item.date))")
        .accessibilityHint("Shows how it was taken")
    }

    /// "Fri, Dec 18 at 3:30 PM", with the year when it isn't this one.
    static func when(_ date: Date, now: Date = Date()) -> String {
        let same = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        let day = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
        return date.formatted(same ? day : day.year())
    }
}

/// A small round control beside the film's name.
private struct Disc: View {
    let symbol: String
    var on = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? Theme.cocoa : Theme.label)
            .frame(width: 40, height: 40)
            .background(on ? Theme.caramel : Theme.panel, in: Circle())
            .overlay { if contrast == .increased { Circle().strokeBorder(Theme.label, lineWidth: 1) } }
            .fingertip()
    }
}

/// Where a print's border leaves the photo, as fractions of the print. The measurements are `Finisher`'s.
enum PrintBorder {
    static func opening(photo: CGSize, border: FrameStyle) -> CGRect {
        guard photo.width > 0, photo.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let short = min(photo.width, photo.height)
        var side = CGFloat.zero, top = CGFloat.zero, foot = CGFloat.zero
        switch border {
        case .none: break
        case .white, .black: side = short * 0.045; top = side; foot = short * 0.09
        case .film:
            let along = short / 24 * 3.7, across = short / 24 * 6.5
            (side, top) = photo.width > photo.height ? (along, across) : (across, along)
        }
        let whole = CGSize(width: photo.width + side * 2, height: photo.height + top * 2 + foot)
        return CGRect(x: side / whole.width, y: top / whole.height, width: photo.width / whole.width, height: photo.height / whole.height)
    }
}

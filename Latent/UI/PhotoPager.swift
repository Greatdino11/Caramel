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
    /// The frame whose latest change is being undone: what the tools show for it isn't what it will be.
    @State private var takingBack: String?
    /// Counts the changes made with the tools, to tell whether there was one since.
    @State private var changes = 0
    @State private var message: Message?
    @State private var confirmDelete = false
    @State private var showInfo = false

    /// The frame's settings as the tools show them; read from its recipe whenever the frame changes.
    @State private var edit = FrameEdit.blank
    /// The negative's size, to know which way the crop can slide.
    @State private var negativeSize: CGSize?
    @State private var sharing = false
    /// The frame `edit` is of.
    @State private var loadedFor = ""
    @State private var choosing = false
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
    private struct Message: Equatable { let id = UUID(); let text: String; var stays = false }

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
                Toast(text: message.text).id(message.id).padding(.top, Space.s).padding(.horizontal, Space.edge)
                    .onTapGesture { self.message = nil }
            }
        }
        .animation(Motion.snap, value: message)
        .task(id: message) {
            guard let message, !message.stays else { return }
            try? await Task.sleep(for: .seconds(max(2.2, Double(message.text.count) * 0.06)))
            if !Task.isCancelled, self.message == message { self.message = nil }
        }
        .onChange(of: selection, initial: true) { old, new in
            // A push/pull still settling on the frame being left would be lost: develop it now. The frame just left gets
            // its single Photos update, after any change still in line for it.
            if old != new { settle() }
            if old != new, !model.isDeveloping(old), hasNews(old) { model.flushPhotos([old]) }
            load()
        }
        .onChange(of: model.isActive) { if !model.isActive { settle() } }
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
        .sheet(isPresented: $choosing) {
            if let item { FilmPicker(current: edit.stockID, photo: item, choose: use) }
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
            PhotoCaption(viewing: viewing, open: selection, editing: editing, comparing: comparing, choose: { choosing = true }, compare: compare, info: { showInfo = true })
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.s)
            if !editing {
                PhotoStrip(viewing: viewing, open: selection).padding(.vertical, Space.xs).transition(.opacity)
            }
            if let item, item.hasNegative {
                // Put away, it's still there: it shows a change until its print is made.
                ToolPanel(item: item, tool: $tool, edit: $edit, loadedFor: loadedFor, negativeSize: negativeSize, preview: preview,
                          use: use, apply: apply, settle: settle, away: !editing)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if editing, $0 > 60 { toolsHeight = $0 } }
            } else if editing {
                Text(item == nil ? "It can be changed as soon as it's developed." : Self.noNegative)
                    .font(Theme.note).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                    .padding(.horizontal, Space.xl)
                    .frame(maxWidth: .infinity).frame(height: toolsHeight)
            }
            bar(item)
        }
        .deckType()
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
            if editing {
                let can = item.map { model.canUndo($0.id) || model.isDeveloping($0.id) } ?? false
                Button(action: undo) { RoundIcon(systemName: "arrow.uturn.backward", tint: can ? Theme.label : Theme.dim, title: "Undo") }
                    .disabled(!can)
                    .accessibilityLabel("Undo the last change")
            } else {
                HStack(spacing: Space.m) {
                    Button { viewing.pages?.close() ?? close(nil) } label: { RoundIcon(systemName: "square.grid.2x2", title: "Roll") }
                        .accessibilityLabel("All photos")
                    Button { Feedback.selection(); sharing = true } label: { RoundIcon(systemName: "square.and.arrow.up", tint: item == nil ? Theme.dim : Theme.label, title: "Share") }
                        .disabled(item == nil)
                        .accessibilityLabel("Share")
                }
            }
        } center: {
            if editing { Feedback.click(.rest); turnEditing(false) } else { exit() }
        } trailing: {
            if editing {
                let film = item.flatMap { model.originalFilm(of: $0) }
                Button {
                    guard let item else { return }
                    Feedback.selection()
                    model.dropWaiting(item.id); goBack(item.id) { try await model.backToOriginal(item.id) }
                } label: { RoundIcon(systemName: "clock.arrow.circlepath", tint: film == nil ? Theme.dim : Theme.label, title: "Original") }
                    .disabled(film == nil)
                    .accessibilityLabel("Back to the original\(film.map { ", \($0)" } ?? "")")
            } else {
                HStack(spacing: Space.m) {
                    Button {
                        guard item?.hasNegative == true else { say(Self.noNegative); Feedback.refused(); return }
                        Feedback.selection(); turnEditing(true)
                    } label: { RoundIcon(systemName: "slider.horizontal.3", tint: item?.hasNegative == true ? Theme.label : Theme.dim, title: "Edit") }
                        .disabled(item == nil)
                        .accessibilityLabel("Edit")
                    Button { confirmDelete = true } label: { RoundIcon(systemName: "trash", tint: item == nil ? Theme.dim : Theme.label, title: "Delete") }
                        .disabled(item == nil)
                        .accessibilityLabel("Delete")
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
        }
        .buttonStyle(.press)
    }

    private func turnEditing(_ on: Bool) {
        if !on { settle() }
        withAnimation(Motion.isReduced ? Motion.fade : Motion.settle) { editing = on }
        AccessibilityNotification.ScreenChanged().post()
    }

    private func say(_ text: String?, stays: Bool = false) {
        message = text.map { Message(text: $0, stays: stays) }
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

    // MARK: actions

    static func pixelSize(_ url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: w, height: h)
    }

    private func load() {
        message = nil
        guard let item else { return }
        // As it will be: a change still in line for this frame counts, or the next one would undo it.
        edit = model.latestEdit(for: item)
        negativeSize = Self.pixelSize(item.negativeURL)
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

    /// Develops a push/pull that hadn't settled yet when its frame, tool or the app was left.
    private func settle() {
        guard takingBack != loadedFor, let left = model.roll.item(id: loadedFor), left.hasNegative else { return }
        var e = model.latestEdit(for: left)
        guard edit.push != e.push else { return }
        e.push = edit.push
        model.edit(left.id, to: e)
    }

    private func undo() {
        guard let item else { return }
        Feedback.selection()
        // A push/pull that hasn't settled is simply dropped.
        if edit.push != model.latestEdit(for: item).push { load(); say("Undone."); return }
        let work = model.takeBack(item.id)
        load()                                  // what was dropped is gone from the tools at once
        goBack(item.id) { try await work.value }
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
            if await model.deleteEverywhere([item]) { say(nil); moveOn() } else { say("Nothing deleted") }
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

/// Which film, and when. While editing, the film's name is a way to change it.
private struct PhotoCaption: View {
    @Environment(AppModel.self) private var model
    let viewing: Viewing
    let open: String
    let editing: Bool, comparing: Bool
    let choose: () -> Void, compare: (Bool) -> Void, info: () -> Void

    var body: some View {
        // The photo under the finger, before it's the one that's open.
        let id = viewing.passing ?? open, item = model.roll.item(id: id)
        HStack(spacing: Space.xs) {
            if let item { film(item) } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("New photo").font(Theme.heading).foregroundStyle(Theme.label)
                    Text("Just taken").font(Theme.note).foregroundStyle(Theme.soft)
                }
            }
            Spacer(minLength: Space.s)
            if editing, item?.hasNegative == true {
                Disc(symbol: comparing ? "circle.righthalf.filled" : "circle.lefthalf.filled", on: comparing)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in compare(true) }.onEnded { _ in compare(false) })
                    .accessibilityLabel("Without the film")
                    .accessibilityValue(comparing ? "On" : "Off")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { compare(!comparing) }
            }
            if !editing, item != nil {
                Button(action: info) { Disc(symbol: "info") }.accessibilityLabel("Details")
            }
        }
        .buttonStyle(.press)
        .frame(minHeight: 48)
    }

    private func film(_ item: RollItem) -> some View {
        let film = model.stock(for: item)?.displayName ?? "Deleted film", canChange = editing && item.hasNegative
        return Button(action: canChange ? choose : info) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(film).font(Theme.heading).lineLimit(1).minimumScaleFactor(0.7)
                    if canChange { Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).accessibilityHidden(true) }
                }
                .foregroundStyle(canChange ? Theme.caramel : Theme.label)
                Text(Self.when(item.date)).font(Theme.note).foregroundStyle(Theme.soft).lineLimit(1).minimumScaleFactor(0.8)
            }
            .fingertip()
        }
        .accessibilityLabel("Film: \(film). \(Self.when(item.date))")
        .accessibilityHint(canChange ? "Shows this photo on every film" : "Shows how it was taken")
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

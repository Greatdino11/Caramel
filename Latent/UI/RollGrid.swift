import Photos
import PhotosUI
import SwiftUI

// MARK: - Grid

/// The roll as a grid: every photo by day, and what can be done with several at once.
struct RollGrid: View {
    @Environment(AppModel.self) private var model
    /// The photo open on top of it.
    let viewing: String?
    let undone: Int
    var open: (String) -> Void
    var exit: () -> Void

    @AppStorage("rollColumns") private var columns = 3
    @State private var choice = RollChoice()
    @State private var days: [RollDay] = []
    @State private var revision = 0
    @State private var picks: [PhotosPickerItem] = []
    @State private var bringingIn: [PhotosPickerItem] = []
    @State private var work: Work?
    @State private var working: Task<Void, Never>?
    @State private var deleting: Deleting?
    @State private var showSheet = false
    @State private var doublePair: [RollItem]?
    @State private var choosingFilm = false
    @State private var sharing: [URL] = []
    /// Why what was just pressed can't be done, and which button it was.
    @State private var refusal: String?
    @State private var shaken: [String: Int] = [:]
    /// How much of the screen isn't safe, and how high what floats at the bottom is: the photos scroll under all of it.
    @State private var unsafe = EdgeInsets()
    @State private var covered: CGFloat = 0
    @Namespace private var glass
    private static let topHeight: CGFloat = 44

    /// Something being done to several photos, one after another.
    struct Work: Equatable { var verb: String; var done: Int; var of: Int }
    fileprivate struct Deleting { let items: [RollItem], inPhotos: Int }

    static func putBack(_ count: Int) -> Text {
        Text("You can put \(count == 1 ? "it" : "them") back, negative\(count == 1 ? "" : "s") included, from Settings ▸ Deleted photos.")
    }

    private var chosenItems: [RollItem] { model.roll.items.filter { choice.ids.contains($0.id) } }
    private var isEmpty: Bool { days.isEmpty && model.roll.items.isEmpty && model.developingCount == 0 }     // the days are sorted a moment later

    var body: some View {
        ZStack {
            PhotoGrid(days: days, revision: revision, columns: columns, choice: choice, selecting: choice.on, chosen: choice.ids, viewing: viewing,
                      top: unsafe.top + Self.topHeight, covered: covered + unsafe.bottom, act: actions)
                .ignoresSafeArea(.container)
            if isEmpty { EmptyRoll().padding(.top, Self.topHeight).padding(.bottom, covered).transition(.opacity) }
            VStack(spacing: 0) {
                top
                Spacer(minLength: 0)
                bottom
            }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { unsafe = $0 }
        .animation(Motion.quiet, value: choice.on)
        .animation(Motion.quiet, value: isEmpty)
        .accessibilityAction(.escape) { if choice.on { stopChoosing() } else { exit() } }
        .onChange(of: model.roll.items, initial: true) { arrange() }
        .onChange(of: model.developingCount) { arrange() }
        .onChange(of: choice.ids) { refusal = nil }
        .onChange(of: undone) { refusal = nil }
        .onChange(of: picks) { _, new in
            guard !new.isEmpty else { return }
            bringingIn = new; picks = []
        }
        .onChange(of: model.sheets.ready) { _, url in if url != nil, viewing == nil { showSheet = true } }
        .task(id: revision) {
            // Once the roll has been looked at for a moment, the small pictures it lacks are made.
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { await model.roll.pictures.prepare(model.roll.items) }
        }
        .onAppear(perform: debug)
        .sheet(isPresented: $showSheet, onDismiss: { model.sheets.ready = nil }) {
            if let url = model.sheets.ready { ContactSheetView(url: url) }
        }
        .sheet(isPresented: Binding(get: { doublePair != nil }, set: { if !$0 { doublePair = nil } })) {
            if let pair = doublePair, pair.count == 2 {
                DoubleExposureView(base: pair[0], top: pair[1]) { item in
                    doublePair = nil
                    stopChoosing()
                    open(item.id)
                }
            }
        }
        .sheet(isPresented: Binding(get: { !bringingIn.isEmpty }, set: { if !$0 { bringingIn = [] } })) {
            ImportSheet(picks: bringingIn) { film, extras in
                let picks = bringingIn
                bringingIn = []
                model.startImport(picks, on: film, with: extras)
            }
        }
        .sheet(isPresented: Binding(get: { !sharing.isEmpty }, set: { if !$0 { sharing = [] } })) { ShareSheet(items: sharing).presentationDetents([.medium, .large]) }
        #if DEBUG
        .sheet(isPresented: $debugImport) { ImportSheet(picks: [.init(itemIdentifier: "a"), .init(itemIdentifier: "b"), .init(itemIdentifier: "c")]) { _, _ in } }
        #endif
        .sheet(isPresented: $choosingFilm) {
            if let first = chosenItems.first(where: \.hasNegative) { FilmPicker(current: first.stockID, photo: first) { develop(on: $0) } }
        }
        .modifier(DeleteQuestion(going: choice.on ? .constant(nil) : $deleting, delete: delete))     // asked for from a photo's own menu
    }

    private func arrange() {
        var developing = model.developingCount
        #if DEBUG
        developing += debugDeveloping
        #endif
        days = RollDay.group(model.roll.items, developing: developing)
        revision += 1
        // What was deleted elsewhere can't stay chosen.
        if !choice.ids.isEmpty {
            let left = choice.ids.intersection(model.roll.items.map(\.id))
            if left != choice.ids { choice.ids = left }
        }
    }

    private var actions: PhotoGridView.Actions {
        .init(open: open,
              choose: { choice.ids = $0 },
              start: { id in choice.on = true; choice.ids = [id] },
              delete: { id in if let item = model.roll.item(id: id) { ask([item]) } },
              resize: { columns = $0 })
    }

    // MARK: pieces

    private var top: some View {
        HStack(spacing: Space.s) {
            if choice.on {
                Text(choice.ids.isEmpty ? "Choose photos" : "\(choice.ids.count) chosen").font(Theme.title).foregroundStyle(Theme.label)
                    .contentTransition(.numericText(value: Double(choice.ids.count)))
                    .animation(Motion.quiet, value: choice.ids.count)
                    .accessibilityAddTraits(.updatesFrequently)
                Spacer()
                let all = choice.ids.count == model.roll.items.count
                Button {
                    Feedback.selection()
                    choice.ids = all ? [] : Set(model.roll.items.map(\.id))
                } label: { Text(all ? "None" : "All").font(Theme.button).foregroundStyle(Theme.caramel).padding(.horizontal, Space.s).fingertip() }
                    .accessibilityLabel(all ? "Choose none" : "Choose all")
            } else {
                Button { model.stage.grid?.toTop() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("Roll").font(Theme.title).foregroundStyle(Theme.label)
                        if !model.roll.items.isEmpty {
                            Text(RollWords.photos(model.roll.items.count)).font(Theme.value).foregroundStyle(Theme.soft)
                                .contentTransition(.numericText(value: Double(model.roll.items.count)))
                        }
                    }
                    .frame(minWidth: Space.target, minHeight: Space.target, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityLabel("Roll, \(RollWords.photos(model.roll.items.count))")
                .accessibilityHint("Goes back to the newest")
                Spacer()
                if !model.roll.items.isEmpty { sizeButton }
            }
        }
        .buttonStyle(.press)
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)         // as tall as the bar
        .padding(.leading, Space.edge).padding(.trailing, Space.s)
        .frame(height: Self.topHeight)
        // A tap beside the buttons isn't meant for a photo passing behind them.
        .background { Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true).ignoresSafeArea(.container, edges: .top) }
    }

    /// Floats over the photos. When choosing starts, the button that was pressed flows into the bar of what can be done.
    private var bottom: some View {
        VStack(spacing: 0) {
            messages
            GlassGroup(spacing: Space.m) {
                VStack(spacing: 0) {
                    if choice.on { tray.transition(OutOfTheWay()) }
                    bar
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { covered = $0 }
        .background(alignment: .bottom) {
            // The photos go into the shade towards the edge, so that the names under the buttons can be read.
            LinearGradient(stops: [.init(color: Theme.body.opacity(0), location: 0), .init(color: Theme.body.opacity(0.35), location: 0.42),
                                   .init(color: Theme.body.opacity(0.84), location: 0.62), .init(color: Theme.body.opacity(0.92), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 124)
                .ignoresSafeArea(.container, edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    /// What pinching does, for one hand.
    private var sizeButton: some View {
        let sizes = RollLayout.sizes, i = sizes.firstIndex(of: columns) ?? 1
        return Button {
            Feedback.selection()
            columns = sizes[(i + 1) % sizes.count]
        } label: {
            Image(systemName: columns == 2 ? "square.grid.2x2" : columns == 3 ? "square.grid.3x3" : "square.grid.4x3.fill")
                .font(.body.weight(.medium)).foregroundStyle(Theme.label)
                .contentTransition(.symbolEffect(.replace))
                .fingertip()
        }
        .accessibilityLabel("Photo size")
        .accessibilityValue("\(columns) across")
        .accessibilityAdjustableAction { way in
            let next = way == .increment ? i - 1 : i + 1
            if sizes.indices.contains(next) { columns = sizes[next] }
        }
    }

    /// Whatever there is to say, over the photos and in reach.
    private var messages: some View {
        VStack(spacing: Space.s) {
            if viewing == nil {
                RollToasts()
                if let refusal { Toast(text: refusal).transition(.opacity) }
                if let work {
                    ProgressPill(text: "\(work.verb) \(min(work.done + 1, work.of)) of \(work.of)", part: Double(work.done) / Double(max(1, work.of))) { working?.cancel() }
                } else if let going = model.importing {
                    ProgressPill(text: "Developing \(min(going.done + 1, going.of)) of \(going.of)", part: Double(going.done) / Double(max(1, going.of))) { model.stopImport() }
                } else if let printing = model.sheets.progress {
                    ProgressPill(text: printing, part: model.sheets.part) { model.sheets.stop() }
                } else if model.sheets.ready != nil, !showSheet {
                    Toast(text: "Contact sheet ready", button: "View", hint: "View the contact sheet") { showSheet = true }
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, hasMessage ? Space.m : 0)
        .frame(maxWidth: .infinity)
        .animation(Motion.quiet, value: refusal)
        .animation(Motion.quiet, value: work == nil)
        .animation(Motion.quiet, value: model.importing == nil)
        .animation(Motion.quiet, value: model.sheets.progress == nil)
        .animation(Motion.quiet, value: model.sheets.ready)
        .animation(Motion.quiet, value: model.notice)
        .animation(Motion.quiet, value: model.justDeleted)
        .animation(Motion.quiet, value: model.justChanged)
    }
    private var hasMessage: Bool {
        viewing == nil && (refusal != nil || work != nil || model.importing != nil || model.sheets.progress != nil || model.sheets.ready != nil
            || model.notice != nil || model.justDeleted != nil || model.justChanged != nil)
    }

    private var bar: some View {
        RollBottomBar {
            if choice.on {
                Button { stopChoosing() } label: { RoundIcon(systemName: "xmark", title: "Cancel", glass: .init(id: "left", space: glass)) }
                    .accessibilityLabel("Stop choosing")
            } else {
                PhotosPicker(selection: $picks, maxSelectionCount: 20, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
                    RoundIcon(systemName: "photo.badge.plus", title: "Import", glass: .init(id: "left", space: glass))
                }
                .disabled(model.importing != nil)
                .accessibilityLabel("Import photos")
            }
        } center: {
            exit()
        } trailing: {
            if choice.on {
                Button { choice.ids.isEmpty ? refuse("Delete", "Choose the photos to delete first") : ask(chosenItems) } label: {
                    RoundIcon(systemName: "trash", tint: choice.ids.isEmpty ? Theme.dim : Theme.label, title: "Delete", glass: .init(id: "delete", space: glass))
                }
                .shaking(shaken["Delete"])
                .accessibilityLabel(choice.ids.isEmpty ? "Delete" : "Delete \(RollWords.photos(choice.ids.count))")
                .modifier(DeleteQuestion(going: $deleting, delete: delete))
            } else if !model.roll.items.isEmpty {
                Button { Feedback.selection(); choice.on = true } label: { RoundIcon(systemName: "checkmark.circle", title: "Choose", glass: .init(id: "choose", space: glass)) }
                    .accessibilityLabel("Choose photos")
            }
        }
        .buttonStyle(.press(.key))
    }

    /// What you can do with the chosen photos: what's wanted most in view, the rest one tap further.
    private var tray: some View {
        let items = chosenItems, n = items.count
        let none = n == 0 ? "Choose some photos first" : nil
        let pair = n != 2 ? "A double exposure is made of two photos" : items.allSatisfy(\.hasNegative) ? nil : "Both photos need their negatives for that"
        let noNegative = none ?? (items.contains(where: \.hasNegative) ? nil : "Without a negative, a photo can't be developed again")
        return HStack(spacing: 6) {
            if none == nil {
                ShareLink(items: items.map(\.url)) { ActionLabel(title: "Share", icon: "square.and.arrow.up") }
            } else { action("Share", "square.and.arrow.up", cant: none, says: "Share") {} }
            action("Film", "film", cant: noNegative, says: "Develop on another film") { choosingFilm = true }
            Menu {
                Button { save() } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                Button { print(items, name: oneDay(items)); stopChoosing() } label: { Label("Contact sheet", systemImage: "squares.below.rectangle") }
                Button { if let pair { refuse("More", pair) } else { doublePair = items.sorted { $0.date < $1.date } } } label: { Label("Double exposure", systemImage: "circle.circle") }
                Button { shareNegatives() } label: { Label("Share negatives", systemImage: "film.stack") }
                Button { backToOriginals() } label: { Label("Back to original", systemImage: "arrow.uturn.backward") }
            } label: { ActionLabel(title: "More", icon: "ellipsis", enabled: none == nil) }
                .disabled(none != nil)
                .shaking(shaken["More"])
        }
        .buttonStyle(.press)
        .disabled(work != nil)
        .opacity(work != nil ? 0.4 : 1)
        .tint(Color.primary)
        .floating(in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .samePiece("choose", in: glass)
        .padding(.horizontal, Space.m)
        .padding(.top, Space.m)
        .deckType()
    }

    /// The name of the day they're all of, if it was ever given one: it's printed on the contact sheet.
    private func oneDay(_ items: [RollItem]) -> String? {
        let ids = Set(items.map(\.id))
        return days.first { ids.isSubset(of: $0.items.map(\.id)) }.flatMap { model.prefs.dayNames[$0.key] }
    }

    private func action(_ title: String, _ icon: String, cant why: String?, says: String, _ run: @escaping () -> Void) -> some View {
        Button {
            if let why { refuse(title, why) } else { Feedback.selection(); run() }
        } label: { ActionLabel(title: title, icon: icon, enabled: why == nil) }
            .shaking(shaken[title])
            .accessibilityLabel(says)
            .accessibilityHint(why ?? "")
    }

    /// Never a dead button: it shakes, and says why.
    private func refuse(_ title: String, _ why: String) {
        Feedback.refused()
        shaken[title, default: 0] += 1
        refusal = why
        UIAccessibility.post(notification: .announcement, argument: why)
        let time = shaken[title]
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if refusal == why, shaken[title] == time { refusal = nil }      // pressed again, it stays its full time
        }
    }

    private func stopChoosing() { choice.on = false; choice.ids = [] }

    // MARK: doing things to several

    private func ask(_ items: [RollItem]) {
        deleting = Deleting(items: items, inPhotos: items.filter { model.roll.photosID(for: $0) != nil }.count)
    }

    private func delete(_ items: [RollItem], everywhere: Bool) {
        guard everywhere else { model.delete(items); stopChoosing(); return }
        Task { if await model.deleteEverywhere(items) { stopChoosing() } else { model.show("Nothing was deleted") } }
    }

    private func print(_ items: [RollItem], name: String?) {
        guard model.sheets.progress == nil else { Feedback.refused(); return }      // it's being printed, as the line above the bar says
        Feedback.selection()
        model.sheets.print(items, name: name, app: model)
    }

    private func save() {
        let items = chosenItems
        run("Saving", items) { _ = try await model.saveToPhotos($0) } then: { done, problem in
            if done == items.count { Feedback.success() }
            model.show(done == items.count ? "Saved \(RollWords.photos(done)) to Photos" : "Saved \(done) of \(items.count)." + (problem.map { " \($0)" } ?? ""))
        }
    }

    private func develop(on id: String) {
        guard let film = FilmStock.with(id: id) else { return }
        change("Developing", chosenItems.filter(\.hasNegative), left: chosenItems.filter { !$0.hasNegative }.count, whyLeft: "no negative", said: { "\(RollWords.photos($0)) on \(film.name)" }) {
            _ = try await model.reprint($0, stock: film, syncPhotos: false)
        }
    }

    private func shareNegatives() {
        let files = chosenItems.filter(\.hasNegative).flatMap { [$0.negativeURL, $0.recipeURL] }
        if files.isEmpty { refuse("More", "None of these has a negative") } else { sharing = files }
    }

    /// The chosen photos that have been changed go back to their original prints.
    private func backToOriginals() {
        let changed = chosenItems.filter(model.roll.hasOriginal)
        guard !changed.isEmpty else { refuse("More", "None of these has been changed"); return }
        change("Putting back", changed, left: chosenItems.count - changed.count, whyLeft: "not changed", said: { "\(RollWords.photos($0)) back to original" }) { _ = try await model.backToOriginal($0.id) }
    }

    /// Changes several prints, then offers to take that back.
    private func change(_ verb: String, _ items: [RollItem], left: Int, whyLeft: String, said: @escaping (Int) -> String, _ each: @escaping (RollItem) async throws -> Void) {
        var steps: [String: String] = [:]
        run(verb, items) { item in
            let before = model.lastStep(item.id)
            try await each(item)
            if let step = model.lastStep(item.id), step != before { steps[item.id] = step }
        } then: { done, problem in
            model.flushPhotos(Set(items.map(\.id)))          // a few Photos changes for the whole batch
            let failed = items.count - done
            if let problem { model.show("\(RollWords.photos(failed)) couldn't be changed. \(problem)") }
            guard !steps.isEmpty else { if problem == nil { model.show("They already look like that") }; return }
            Feedback.success()
            model.offerUndo(.init(steps: steps, what: said(steps.count) + (left > 0 ? ". \(left) left: \(whyLeft)" : "")))
        }
    }

    /// Does something to photos one at a time, with progress. Stopping leaves the rest as they are.
    private func run(_ verb: String, _ items: [RollItem], _ each: @escaping (RollItem) async throws -> Void, then: @escaping (_ done: Int, _ problem: String?) -> Void) {
        guard work == nil, !items.isEmpty else { return }
        work = Work(verb: verb, done: 0, of: items.count)
        working = Task {
            var done = 0, problem: String?
            for (i, item) in items.enumerated() {
                guard !Task.isCancelled else { break }
                work?.done = i
                do { try await each(item); done += 1 } catch is CancellationError { break } catch {
                    problem = error.localizedDescription
                    if case PhotoLibrary.Failure.denied = error { break }           // so would the rest
                }
            }
            work = nil; working = nil
            stopChoosing()
            then(done, problem)
        }
    }

    #if DEBUG
    @State private var debugImport = false
    @State private var debugDeveloping = 0
    #endif

    private func debug() {
        #if DEBUG
        let d = UserDefaults.standard
        if let open = d.string(forKey: "open"), ["select", "double"].contains(open) {
            choice.on = true
            choice.ids = Set(model.roll.items.prefix(d.object(forKey: "pick") == nil ? 2 : d.integer(forKey: "pick")).map(\.id))
            if open == "double" { doublePair = chosenItems.sorted { $0.date < $1.date } }
        }
        switch d.string(forKey: "roll") {
        case "empty": _ = model.roll.trash(model.roll.items, photoToo: false)
        case "import": debugImport = true
        case "tray": debugDeveloping = 2; arrange()
        case "long" where model.roll.items.count < 500: // 780 photos over 60 days, all of them copies of these
            let from = model.roll.items, day = 86_400_000
            for i in 0..<780 {
                let item = from[(i * 7 + i / from.count) % from.count], base = 1_797_000_000_000 - (i / 13) * day - (i % 13) * 300_000
                try? FileManager.default.copyItem(at: item.url, to: model.roll.folderURL.appendingPathComponent("\(base)_\(item.stockID).jpg"))
            }
            model.roll.reload()
        case "work": work = Work(verb: "Developing", done: 4, of: 12)
        case "sheet": print(Array(model.roll.items.suffix(12)), name: "Park walk")
        case "refuse": DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { refuse("Double", "A double exposure is made of two photos") }
        case "deleted": model.delete(Array(model.roll.items.prefix(1)))
        default: break
        }
        #endif
    }
}

// MARK: - Pieces

private struct ActionLabel: View {
    let title: String, icon: String
    var enabled = true

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
            Text(title).font(Theme.small).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(enabled ? .primary : .secondary)
        .frame(maxWidth: .infinity, minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// What's being done, how far it is, and a way to stop it.
struct ProgressPill: View {
    let text: String
    let part: Double
    let stop: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            VStack(alignment: .leading, spacing: 7) {
                Text(text).font(Theme.value).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                Capsule().fill(Color.primary.opacity(0.2)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(Theme.caramel).frame(width: max(4, g.size.width * min(1, max(0, part)))) }
                    }
                    .animation(Motion.quiet, value: part)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.updatesFrequently)
            Button(action: stop) { Text("Stop").font(Theme.button).foregroundStyle(.primary).padding(.horizontal, Space.m).fingertip() }
                .buttonStyle(.press)
        }
        .padding(.leading, 18).padding(.trailing, Space.xs).padding(.vertical, Space.xs)
        .frame(maxWidth: 420)
        .floating(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .transition(Motion.isReduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }
}

/// What the app has to say while the roll is open, and what can be undone.
struct RollToasts: View {
    @Environment(AppModel.self) private var model
    /// Comes after an undo: with the photos that came back, or nil for a change to several.
    var undone: ([String]?) -> Void = { _ in }
    var edge = Edge.bottom

    var body: some View {
        Group {
            if let notice = model.notice { Toast(text: notice) }
            if let deleted = model.justDeleted {
                Toast(text: RollWords.deleted(deleted.bases.count), button: "Undo", hint: "Undo delete") {
                    Feedback.selection()
                    model.undoDelete()
                    undone(deleted.bases)
                }
            } else if let changed = model.justChanged {
                Toast(text: changed.what, button: "Undo", hint: "Undo for all of them") {
                    Feedback.selection()
                    undone(nil)
                    Task { await model.undoChanged() }
                }
            }
        }
        .transition(Motion.isReduced ? .opacity : .move(edge: edge).combined(with: .opacity))
    }
}

/// Asks before photos are deleted. It comes out of the button that was pressed.
private struct DeleteQuestion: ViewModifier {
    @Binding var going: RollGrid.Deleting?
    let delete: ([RollItem], Bool) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete \(RollWords.photos(going?.items.count ?? 0))?",
                                isPresented: Binding(get: { going != nil }, set: { if !$0 { going = nil } }), titleVisibility: .visible, presenting: going) { going in
                if going.inPhotos > 0 {
                    Button("Delete from Caramel and Photos", role: .destructive) { delete(going.items, true) }
                }
                Button(going.inPhotos > 0 ? "Delete from Caramel only" : "Delete \(RollWords.photos(going.items.count))", role: .destructive) { delete(going.items, false) }
            } message: { going in
                if going.inPhotos > 0 {
                    Text("\(going.items.count == 1 ? "It's" : going.inPhotos == going.items.count ? "They're" : "\(going.inPhotos) of them \(going.inPhotos == 1 ? "is" : "are")") saved in Photos too. Deleting there moves \(going.inPhotos == 1 ? "it" : "them") to Recently Deleted. ") + RollGrid.putBack(going.items.count)
                } else {
                    RollGrid.putBack(going.items.count)
                }
            }
    }
}

private extension View {
    func shaking(_ times: Int?) -> some View {
        modifier(Shake(times: Motion.isReduced ? 0 : CGFloat(times ?? 0))).animation(.linear(duration: 0.3), value: times)
    }
}

/// The roll split into days, newest first.
struct RollDay: Identifiable {
    let key: String          // "2026-11-21"
    let title: String        // "Sat 21 Nov"
    let items: [RollItem]
    /// Photos of today that are still in the tray.
    var developing = 0
    var id: String { key }
    /// What's in its part of the grid.
    var ids: [String] { (developing > 0 ? [RollView.developingID] : []) + items.map(\.id) }

    /// What it's called over its photos: "Today", "Yesterday", or its date.
    func said(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = items.first?.date else { return "Today" }
        return calendar.isDate(date, inSameDayAs: now) ? "Today"
            : calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } == true ? "Yesterday" : title
    }

    static func group(_ items: [RollItem], developing: Int = 0, now: Date = Date()) -> [RollDay] {
        let calendar = Calendar.current
        let keyFormat = DateFormatter(); keyFormat.dateFormat = "yyyy-MM-dd"
        // As under an open photo: in the order the iPhone is set to.
        let titleFormat = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        let thisYear = calendar.component(.year, from: now)
        func title(_ date: Date) -> String {
            date.formatted(calendar.component(.year, from: date) == thisYear ? titleFormat : titleFormat.year())
        }
        var order: [String] = [], groups: [String: [RollItem]] = [:]
        var day: DateInterval?, key = ""                // most photos are of the same day as the one before
        var seen: Set<String> = []                      // a change of film that was cut off can leave a photo's old print beside its new one
        for item in items where seen.insert(item.id).inserted {
            if day == nil || item.date < day!.start || item.date >= day!.end { day = calendar.dateInterval(of: .day, for: item.date); key = keyFormat.string(from: item.date) }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        var days = order.compactMap { k in groups[k].flatMap { g in g.first.map { RollDay(key: k, title: title($0.date), items: g) } } }
        if developing > 0 {
            let today = keyFormat.string(from: now)
            // Not always the first: a photo from a camera whose clock was ahead has a day after today.
            if let i = days.firstIndex(where: { $0.key == today }) { days[i].developing = developing }
            else { days.insert(RollDay(key: today, title: title(now), items: [], developing: developing), at: 0) }
        }
        return days
    }
}

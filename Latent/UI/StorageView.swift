import SwiftUI

/// What the roll takes on the iPhone, keeping a copy of it somewhere else, and making room.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    /// The packed file, once it has been handed to another app.
    @Binding var kept: URL?
    @State private var usage: RollStore.Usage?
    @State private var free: Int64?
    @State private var importing = false
    @State private var savingBackup = false
    @State private var sharing = false
    @State private var clearing: Clearing?
    @AppStorage(LastBackup.key) private var lastBackup = 0.0

    private enum Clearing: Identifiable { case oldNegatives, negatives, originals; var id: Self { self } }

    var body: some View {
        List {
            Section { room }.onPanel()
            Section { backup } header: { GroupName("Backup") }.onPanel()
            if let usage { Section { makeRoom(usage) } header: { GroupName("Make room") }.onPanel() }
        }
        .settingsList()
        .settingsPage("Storage & backup")
        .task(id: model.backup.isBusy) { await measure() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            model.backup.bringIn(url)
        }
    }

    private func measure() async {
        let now = await model.roll.measured(), room = await Task.detached { RollArchive.freeRoom() }.value
        withAnimation(Motion.move) { (usage, free) = (now, room == .max ? nil : room) }
    }

    // MARK: what takes the room

    private var room: some View {
        let u = usage ?? RollStore.Usage()
        return VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(usage == nil ? " " : sizeText(u.total)).font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(Theme.label)
                    .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text(free.map { "\(sizeText($0)) free on this iPhone" } ?? " ").font(Theme.note).foregroundStyle(Theme.soft)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Caramel takes \(sizeText(u.total)). \(free.map { "\(sizeText($0)) free on this iPhone" } ?? "")")
            StorageStrip(parts: StorageStrip.Part.allCases.map { ($0, size(of: $0, u)) })
            VStack(alignment: .leading, spacing: Space.m) {
                key(.prints, "Prints", "The photos on the roll", model.roll.items.count, u)
                key(.negatives, "Negatives", "To develop a photo again", u.negativeCount, u)
                if u.originalCount > 0 { key(.originals, "Original prints", "To go back after a change", u.originalCount, u) }
                if u.deletedCount > 0 { key(.deleted, "Deleted photos", "Kept until you clear them", u.deletedCount, u) }
            }
        }
        .padding(.vertical, Space.s)
    }

    private func size(of part: StorageStrip.Part, _ u: RollStore.Usage) -> Int64 {
        switch part {
        case .prints: u.prints + u.rest
        case .negatives: u.negatives
        case .originals: u.originals
        case .deleted: u.deleted
        }
    }

    private func key(_ part: StorageStrip.Part, _ name: String, _ what: String, _ count: Int, _ u: RollStore.Usage) -> some View {
        KeyRow(part: part, name: name, what: what, count: count, size: sizeText(size(of: part, u)))
    }

    // MARK: a copy somewhere else

    @ViewBuilder private var backup: some View {
        let backup = model.backup
        switch backup.stage {
        case .idle:
            let new = model.roll.items.filter { $0.date.timeIntervalSince1970 > lastBackup }.count
            SettingRow(symbol: lastBackup > 0 && new == 0 ? "checkmark.shield" : "shield", name: LastBackup.text(lastBackup),
                       note: model.roll.items.isEmpty ? "The roll is empty." : lastBackup == 0 ? "The roll is only on this iPhone. If the app is deleted, so is the roll."
                           : new == 0 ? "Every photo is in it." : "\(counted(new, "photo")) taken since.")
                .accessibilityElement(children: .combine)
            Button { Feedback.selection(); withAnimation(Motion.snap) { backup.pack() } } label: {
                SettingRow(symbol: "shippingbox", name: "Back up the roll", note: "Photos and their negatives, in one file. Without deleted photos.", tint: Theme.caramel)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.press(0.98)).disabled(model.roll.items.isEmpty)
            Button { importing = true } label: {
                SettingRow(symbol: "tray.and.arrow.down", name: "Bring a roll in", note: "From a backup. Adds what's missing, and finds your photos in Photos.", tint: Theme.caramel)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.press(0.98))
            if let message = backup.message { said(message) }
        case .packing, .importing:
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text(backup.stage == .packing ? "Packing the roll" : "Adding to the roll").font(Theme.heading).foregroundStyle(Theme.label)
                    Spacer()
                    Text(backup.fraction, format: .percent.precision(.fractionLength(0))).font(Theme.value).foregroundStyle(Theme.soft).contentTransition(.numericText())
                }
                Progress(value: backup.fraction)
                Text(backup.total == 0 ? "Getting ready…" : "\(sizeText(backup.done)) of \(sizeText(backup.total))")
                    .font(Theme.value).foregroundStyle(Theme.soft)
                SmallButton("Stop") { backup.cancel() }
            }
            .padding(.vertical, Space.s)
            .animation(Motion.snap, value: backup.fraction)
        case .ready(let url):
            VStack(alignment: .leading, spacing: Space.m) {
                Label("The roll is packed", systemImage: "checkmark.circle.fill").font(Theme.heading).foregroundStyle(Theme.label)
                if let message = backup.message { Text(message).font(Theme.note).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true) }
                PrimaryButton("Save to Files") { savingBackup = true }
                    .fileMover(isPresented: $savingBackup, file: url) { if case .success = $0 { backup.saved(); done() } }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) { others(url) }
                    VStack(spacing: Space.s) { others(url) }
                }
            }
            .padding(.vertical, Space.s)
            .onAppear { Feedback.success() }
        }
    }

    @ViewBuilder private func others(_ url: URL) -> some View {
        SmallButton("Share or AirDrop") { sharing = true }
            .sheet(isPresented: $sharing) {
                // Rather than ShareLink: it says whether the file really went.
                HandOver(file: url) { went in sharing = false; if went { kept = url; done() } }
                    .presentationDetents([.medium, .large]).ignoresSafeArea()
            }
        SmallButton("Remove the file", .delete) { withAnimation(Motion.snap) { model.backup.discard() } }
    }

    private func done() {
        withAnimation(Motion.snap) { lastBackup = Date().timeIntervalSince1970 }
        Feedback.success()
    }

    private func said(_ text: String) -> some View {
        Text(text).font(Theme.note).foregroundStyle(Theme.label).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }

    // MARK: making room

    @ViewBuilder private func makeRoom(_ u: RollStore.Usage) -> some View {
        NavigationLink { DeletedFramesView() } label: {
            SettingRow(symbol: "trash", name: "Deleted photos", note: "Look through them, or clear them", value: u.deletedCount == 0 ? "None" : sizeText(u.deleted))
        }
        if u.originalCount > 0 {
            clearRow(.originals, "arrow.uturn.backward.square", "Original prints", "Changed photos can't go back to their first print", u.originals)
        }
        clearRow(.oldNegatives, "film", "Negatives over 30 days old", "Those photos can't be developed again", u.oldNegatives)
        clearRow(.negatives, "film.stack", "All negatives", "No photo on the roll can be developed again", u.negatives)
    }

    private func clearRow(_ what: Clearing, _ symbol: String, _ name: String, _ lost: String, _ size: Int64) -> some View {
        let question = question(what)
        return Button { clearing = what } label: {
            SettingRow(symbol: symbol, name: name, note: lost, value: size == 0 ? "None" : "Frees \(sizeText(size))", tint: size == 0 ? Theme.label : Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.press(0.98))
        .disabled(size == 0 || model.backup.isBusy)
        .accessibilityHint("Asks first")
        .confirmationDialog(question.title, isPresented: Binding(get: { clearing == what }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
            Button(question.button, role: .destructive) { clear(what) }
        } message: { Text(question.message) }
    }

    private func question(_ what: Clearing) -> (title: String, message: String, button: String) {
        let u = usage ?? RollStore.Usage()
        switch what {
        case .oldNegatives:
            return ("Delete \(counted(u.oldNegativeCount, "negative")) over 30 days old?", "Those photos stay on the roll, but can't be developed again. This can't be undone.", "Delete \(counted(u.oldNegativeCount, "negative"))")
        case .originals:
            return ("Delete \(counted(u.originalCount, "original print"))?", "Changed photos stay as they are now, but can't go back to how they were first printed. This can't be undone.", "Delete \(counted(u.originalCount, "original print"))")
        case .negatives:
            return ("Delete every negative?", "Your photos stay on the roll, but none of them can be developed again. This can't be undone.", "Delete \(counted(u.negativeCount, "negative"))")
        }
    }

    private func clear(_ what: Clearing) {
        switch what {
        case .oldNegatives: model.roll.discardNegatives(olderThan: 30)
        case .negatives: model.roll.discardNegatives()
        case .originals: model.discardOriginals()
        }
        Feedback.success()
        Task { await measure() }
    }
}

/// How far along something is.
private struct Progress: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.slot)
                Capsule().fill(Theme.caramel).frame(width: max(6, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

private struct KeyRow: View {
    let part: StorageStrip.Part
    let name: String, what: String
    let count: Int
    let size: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var side = 14.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            StorageStrip.Swatch(part: part).frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name) \(Text("\(count)").foregroundStyle(Theme.dim))").font(Theme.text).foregroundStyle(Theme.label)
                Text(what).font(Theme.note).foregroundStyle(Theme.soft)
                if typeSize.isAccessibilitySize { Text(size).font(Theme.value).foregroundStyle(Theme.label) }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: Space.s)
                Text(size).font(Theme.value).foregroundStyle(Theme.label).contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(count)")
        .accessibilityValue("\(size). \(what)")
    }
}

/// The roll's room as a strip of film: each kind of file is as long as the room it takes.
struct StorageStrip: View {
    enum Part: CaseIterable, Identifiable { case prints, negatives, originals, deleted; var id: Self { self } }
    let parts: [(part: Part, size: Int64)]

    var body: some View {
        GeometryReader { geo in
            let gap = 2.0, inside = geo.size.width - 12
            let widths = Self.widths(parts.map(\.size), in: inside + gap, gap: gap)      // the last has no gap after it
            ZStack {
                Theme.slot
                HStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.element.part) { i, p in
                        Swatch(part: p.part).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                            .frame(width: widths[i]).padding(.trailing, widths[i] > 0 ? gap : 0)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 6).padding(.vertical, 11)
                VStack { Holes(); Spacer(minLength: 0); Holes() }.padding(.vertical, 3.5)
            }
        }
        .frame(height: 62)
        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .accessibilityHidden(true)
    }

    /// Side by side in `room`, by size; the smallest still wide enough to see.
    static func widths(_ sizes: [Int64], in room: Double, gap: Double, least: Double = 5) -> [Double] {
        let there = sizes.filter { $0 > 0 }.count, total = Double(sizes.reduce(0, +))
        guard there > 0, total > 0, room > 0 else { return sizes.map { _ in 0 } }
        let free = room - gap * Double(there)
        let small = sizes.filter { $0 > 0 && Double($0) / total * free < least }
        let rest = Double(sizes.reduce(0, +) - small.reduce(0, +)), left = free - least * Double(small.count)
        return sizes.map { $0 <= 0 ? 0 : Double($0) / total * free < least ? least : Double($0) / rest * left }
    }

    /// Told apart by more than colour: cream paper, the brown of a negative, toffee, and stripes for what's on its way out.
    struct Swatch: View {
        let part: Part
        var body: some View {
            switch part {
            case .prints: Theme.paper
            case .negatives:
                LinearGradient(colors: [Color(red: 0.58, green: 0.31, blue: 0.20), Color(red: 0.46, green: 0.23, blue: 0.15)], startPoint: .top, endPoint: .bottom)
            case .originals: Color(red: 0.68, green: 0.54, blue: 0.40)
            case .deleted:
                Canvas { ctx, size in
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.raised))
                    for x in stride(from: -size.height, to: size.width, by: 6) {
                        var line = Path(); line.move(to: CGPoint(x: x, y: size.height)); line.addLine(to: CGPoint(x: x + size.height, y: 0))
                        ctx.stroke(line, with: .color(Theme.dim), lineWidth: 1.5)
                    }
                }
            }
        }
    }

    private struct Holes: View {
        var body: some View {
            Canvas { ctx, size in
                for x in stride(from: 6.0, to: size.width - 5, by: 11) {
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 6, height: size.height), cornerRadius: 1.4), with: .color(Theme.panel))
                }
            }
            .frame(height: 4)
        }
    }
}

/// The system's share sheet, which tells whether the file went anywhere.
private struct HandOver: UIViewControllerRepresentable {
    let file: URL
    let done: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, went, _, _ in done(went) }
        return sheet
    }
    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}

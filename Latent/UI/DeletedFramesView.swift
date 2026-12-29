import SwiftUI

/// Photos deleted in Caramel, or whose photo was deleted in the Photos app. They stay here until they're put back or
/// cleared by hand, never automatically.
struct DeletedFramesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Nil until they've been looked up.
    @State private var frames: [DeletedDay.Frame]?
    @State private var room: Int64 = 0
    @State private var selecting = false
    @State private var chosen: Set<String> = []
    @State private var looking: Looking?
    /// What's about to be erased for good.
    @State private var erasing: [String] = []
    /// What was just put back, to undo it.
    @State private var back: PutBack?
    @Namespace private var space

    private struct Looking: Identifiable, Hashable { let id: String }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        let frames = frames ?? []
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 2) {
                ForEach(DeletedDay.group(frames)) { day in
                    Section {
                        ForEach(day.frames, id: \.item.base) { cell($0) }
                    } header: { header(day) }
                }
            }
            if !frames.isEmpty {
                Text("They stay here, negatives too, until you delete them for good.\(room > 0 ? " Together they take \(sizeText(room))." : "")")
                    .font(Theme.note).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                    .padding(.horizontal, Space.xl).padding(.vertical, Space.xl)
            }
        }
        .overlay { if self.frames?.isEmpty == true { empty.transition(.opacity) } }
        .settingsPage(selecting ? chosen.isEmpty ? "Select photos" : "\(chosen.count) selected" : "Deleted photos")
        .toolbar {
            if !frames.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "Cancel" : "Select") {
                        Feedback.selection()
                        withAnimation(Motion.quiet) { selecting.toggle(); chosen = [] }
                    }
                }
            }
        }
        .bottomBar { if !frames.isEmpty { actions(frames) } }
        .overlay(alignment: .top) { undoToast }
        .task { await load() }
        .navigationDestination(item: $looking) { at in
            DeletedPhotoView(frames: frames, start: at.id, space: space) { base in putBack([base], after: 0.35) } delete: { erase([$0]) }
        }
    }

    static func question(_ n: Int) -> String { n == 1 ? "Delete this photo for good?" : "Delete \(n) photos for good?" }
    static func warning(_ n: Int) -> String { "\(n == 1 ? "Its negative goes" : "Their negatives go") too. This can't be undone." }

    // MARK: the grid

    /// "Deleted today", "Deleted Fri, Dec 18": a day's own name keeps its capital.
    private static func title(_ day: DeletedDay) -> String {
        "Deleted " + (["Today", "Yesterday", "Earlier"].contains(day.title) ? day.title.lowercased() : day.title)
    }

    private func header(_ day: DeletedDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(Self.title(day)).font(Theme.button).foregroundStyle(Theme.label)
            Text("\(day.frames.count)").font(Theme.value).foregroundStyle(Theme.dim)
            Spacer()
        }
        .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Deleted \(day.title.lowercased()), \(counted(day.frames.count, "photo"))").accessibilityAddTraits(.isHeader)
    }

    private func cell(_ frame: DeletedDay.Frame) -> some View {
        let base = frame.item.base, on = chosen.contains(base)
        return Button {
            Feedback.selection()
            if selecting { withAnimation(Motion.press) { if on { chosen.remove(base) } else { chosen.insert(base) } } } else { looking = Looking(id: base) }
        } label: {
            DeletedThumb(url: frame.item.url)
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .medium)).symbolRenderingMode(.palette)
                            .foregroundStyle(on ? Theme.cocoa : Theme.cream, on ? Theme.caramel : Theme.cream)
                            .shadow(color: .black.opacity(0.5), radius: 2).padding(Space.s)
                    }
                }
                .overlay { if on { Rectangle().strokeBorder(Theme.caramel, lineWidth: 3) } }
        }
        .buttonStyle(.press(.print))
        .zoomSource(base, in: space)
        .contextMenu {
            if !selecting {
                Button { putBack([base]) } label: { Label("Put back", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive) { erasing = [base] } label: { Label("Delete for good…", systemImage: "trash") }
            }
        }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .accessibilityLabel(Self.name(of: frame.item, in: model))
        .accessibilityValue(frame.removed.map { "Deleted \($0.formatted(.relative(presentation: .named)))" } ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityAction(named: "Put back") { putBack([base]) }
        .accessibilityAction(named: "Delete for good") { erasing = [base] }
    }

    static func name(of item: RollItem, in model: AppModel) -> String {
        "Photo\(model.stock(for: item).map { " on \($0.displayName)" } ?? ""), \(item.date.formatted(.dateTime.day().month(.wide).hour().minute()))"
    }

    // MARK: what to do with them

    /// All of them, or the ones chosen.
    private func actions(_ frames: [DeletedDay.Frame]) -> some View {
        let some = chosen.count, these = selecting ? frames.map(\.item.base).filter(chosen.contains) : frames.map(\.item.base)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.s))
        return layout {
            SmallButton(selecting ? some == 0 ? "Put back" : "Put back \(some)" : "Put all back", selecting && some > 0 ? .main : .plain) { putBack(these) }
            SmallButton(selecting ? some == 0 ? "Delete" : "Delete \(some)…" : "Delete all…", .delete) { erasing = these }
                .confirmationDialog(Self.question(erasing.count), isPresented: Binding(get: { !erasing.isEmpty }, set: { if !$0 { erasing = [] } }),
                                    titleVisibility: .visible) {
                    let going = erasing                 // fixed now: closing the dialog empties `erasing`
                    Button("Delete \(counted(going.count, "photo"))", role: .destructive) { erase(going) }
                } message: { Text(Self.warning(erasing.count)) }
        }
        .disabled(these.isEmpty)
        .padding(.bottom, Space.s)
    }

    private func putBack(_ bases: [String], after wait: Double = 0) {
        let done = model.putBack(bases)
        guard !done.names.isEmpty else { Feedback.refused(); return }
        Feedback.land()
        Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }      // it goes back to its place first, then leaves it
            withAnimation(Motion.glide) { back = done; chosen = []; selecting = false }
            await load()
            AccessibilityNotification.Announcement(words(for: done)).post()
            try? await Task.sleep(for: .seconds(8))
            if back == done { withAnimation(Motion.quiet) { back = nil } }
        }
    }

    private func erase(_ bases: [String]) {
        model.roll.erase(bases)
        Feedback.success()
        withAnimation(Motion.quiet) { chosen = []; selecting = false }
        Task { await load() }
    }

    private func words(for done: PutBack) -> String {
        let n = done.names.count, gone = done.goneFromPhotos.count
        let text = n == 1 ? "Back on the roll." : "\(n) back on the roll."
        // Its photo is another matter: only iOS can bring that back.
        return gone == 0 ? text : text + " In Photos, \(n == 1 ? "it's" : gone == n ? "they're" : "\(gone) are") in Recently Deleted."
    }

    @ViewBuilder private var undoToast: some View {
        if let done = back {
            Toast(text: words(for: done), button: "Undo", hint: "Undo putting back") {
                model.undo(done)
                Feedback.selection()
                withAnimation(Motion.quiet) { back = nil }
                Task { await load() }
            }
            .padding(.top, Space.s).padding(.horizontal, Space.edge)
        }
    }

    private func load() async {
        let now = await model.roll.trashed(), use = await model.roll.measured()
        withAnimation(frames == nil ? nil : Motion.glide) { (frames, room) = (now, use.deleted) }
    }

    // MARK: nothing here

    private var empty: some View {
        VStack(spacing: Space.xl) {
            EmptySleeve().frame(width: 200, height: 118).accessibilityHidden(true)
            VStack(spacing: Space.s) {
                Text("Nothing deleted").font(Theme.title).foregroundStyle(Theme.label)
                Text("Photos you delete come here with their negatives. So do ones you delete in the Photos app.")
                    .font(Theme.text).foregroundStyle(Theme.soft)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.xxl).padding(.bottom, Space.xxl)
        .accessibilityElement(children: .combine)
    }
}

/// A sleeve for negatives, with nothing in it.
private struct EmptySleeve: View {
    var body: some View {
        Canvas { ctx, size in
            let rows = 3, h = (size.height - 2) / Double(rows)
            for row in 0..<rows {
                let r = CGRect(x: 1, y: 1 + Double(row) * h, width: size.width - 2, height: h - 7)
                ctx.fill(Path(roundedRect: r, cornerRadius: 7, style: .continuous), with: .color(Theme.cream.opacity(0.035)))
                ctx.stroke(Path(roundedRect: r, cornerRadius: 7, style: .continuous), with: .color(Theme.cream.opacity(0.22)), lineWidth: 1)
                for i in 1..<5 {
                    let x = r.minX + r.width * Double(i) / 5
                    var line = Path(); line.move(to: CGPoint(x: x, y: r.minY + 5)); line.addLine(to: CGPoint(x: x, y: r.maxY - 5))
                    ctx.stroke(line, with: .color(Theme.cream.opacity(0.13)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                // The sheen of the sleeve
                var sheen = ctx
                sheen.clip(to: Path(roundedRect: r, cornerRadius: 7, style: .continuous))
                sheen.fill(Path(CGRect(x: r.minX + r.width * 0.12, y: r.minY, width: r.width * 0.2, height: r.height)).applying(.init(a: 1, b: 0, c: -0.5, d: 1, tx: r.midY * 0.5, ty: 0)),
                           with: .color(Theme.cream.opacity(0.05)))
            }
        }
    }
}

private struct DeletedThumb: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Theme.panel.aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } }
            .clipped().contentShape(Rectangle())
            .task(id: url) {
                let url = url
                let picture = await Task.detached(priority: .userInitiated) { RollStore.downsample(url, maxPixel: 400) }.value
                if picture != nil { withAnimation(Motion.fade) { image = picture } }
            }
    }
}

// MARK: - One of them

/// A deleted photo, large; swipe to the next.
private struct DeletedPhotoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let frames: [DeletedDay.Frame]
    let space: Namespace.ID
    let putBack: (String) -> Void, delete: (String) -> Void
    @State private var at: String?
    @State private var zoomed = false
    @State private var confirm = false

    init(frames: [DeletedDay.Frame], start: String, space: Namespace.ID, putBack: @escaping (String) -> Void, delete: @escaping (String) -> Void) {
        self.frames = frames; self.space = space; self.putBack = putBack; self.delete = delete
        _at = State(initialValue: start)
    }

    private var frame: DeletedDay.Frame? { frames.first { $0.item.base == at } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(frames, id: \.item.base) { f in
                        LargePhoto(url: f.item.url, zoomed: $zoomed)
                            .containerRelativeFrame(.horizontal)
                            .accessibilityElement().accessibilityLabel(DeletedFramesView.name(of: f.item, in: model)).accessibilityAddTraits(.isImage)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $at)
            .scrollDisabled(zoomed)
            if let frame { caption(frame) }
        }
        .background(Theme.surround.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .zooms(from: at ?? "", in: space)
    }

    private func caption(_ f: DeletedDay.Frame) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(model.stock(for: f.item)?.displayName ?? "Deleted film").font(Theme.heading).foregroundStyle(Theme.label)
                Text("Taken \(f.item.date.formatted(date: .abbreviated, time: .shortened))").font(Theme.note).foregroundStyle(Theme.soft)
                Text(f.removed.map { "Deleted \($0.formatted(.relative(presentation: .named)))" } ?? "Deleted").font(Theme.note).foregroundStyle(Theme.soft)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Space.m) {
                PrimaryButton("Put back") { if let at { dismiss(); putBack(at) } }
                Button { confirm = true } label: {
                    Image(systemName: "trash").font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.warning)
                        .frame(width: 54, height: 54).background(Theme.panel.shadow(Theme.rim), in: Circle())
                }
                .buttonStyle(.press(.key)).accessibilityLabel("Delete for good")
                .confirmationDialog(DeletedFramesView.question(1), isPresented: $confirm, titleVisibility: .visible) {
                    Button("Delete photo", role: .destructive) { if let at { dismiss(); delete(at) } }
                } message: { Text(DeletedFramesView.warning(1)) }
            }
        }
        .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.s)
    }
}

private struct LargePhoto: View {
    let url: URL
    @Binding var zoomed: Bool
    @State private var image: UIImage?

    var body: some View {
        ZoomableImage(image: image, zoomed: $zoomed)
            .task(id: url) {
                let url = url
                // Something at once, from what the grid had to read anyway; then the rest.
                if image == nil { image = await Task.detached(priority: .userInitiated) { RollStore.downsample(url, maxPixel: 400) }.value }
                if let full = await Task.detached(priority: .userInitiated, operation: { RollStore.downsample(url, maxPixel: 2400) }).value, !Task.isCancelled { image = full }
            }
    }
}

private extension View {
    /// Where a photo opens from, and goes back to.
    @ViewBuilder func zoomSource(_ id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: space) } else { self }
    }
    @ViewBuilder func zooms(from id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: space)) } else { self }
    }
}

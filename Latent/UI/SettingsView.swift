import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var usage: RollStore.Usage?
    @State private var undeveloped = 0
    @State private var owedBytes: Int64 = 0
    @State private var sendingOwed = false
    /// Why the waiting photos couldn't go, the last time.
    @State private var owedProblem: String?
    @State private var confirmForget = false
    @State private var confirmClose = false
    @State private var notificationsOff = false
    /// The packed roll was handed on, so it's all right to let go of it.
    @State private var kept: URL?
    @State private var page: Page?
    @AppStorage(LastBackup.key) private var lastBackup = 0.0

    enum Page: String, Identifiable, Hashable {
        case camera, photos, storage, deleted, help
        var id: Self { self }
    }

    var body: some View {
        @Bindable var prefs = model.prefs
        NavigationStack {
            List {
                attention
                Section {
                    link(.camera, "camera", "Camera")
                    link(.photos, "photo.on.rectangle", "Photos", value: !model.prefs.saveToPhotos ? "Off" : model.behindInPhotos > 0 && !model.photosIsOff ? "\(model.behindInPhotos) to update" : nil)
                }.onPanel()
                Section {
                    link(.storage, "internaldrive", "Storage & backup", note: backupNote, value: usage.map { sizeText($0.total) })
                    link(.deleted, "trash", "Deleted photos", value: usage.map { $0.deletedCount == 0 ? "None" : "\($0.deletedCount)" })
                }.onPanel()
                Section { link(.help, "book", "How Caramel works") }.onPanel()
                thisCopy
                Section {} footer: { plate }
            }
            .settingsList()
            .settingsPage("Settings")
            .navigationDestination(item: $page) { page in
                switch page {
                case .camera: CameraSettings()
                case .storage: StorageView(kept: $kept)
                case .deleted: DeletedFramesView()
                case .help: HelpView()
                case .photos: PhotosSettings()
                }
            }
            .bottomBar {
                // Close where the thumb already is (swipe down works too).
                PrimaryButton("Done") { if case .ready(let url) = model.backup.stage, kept != url { confirmClose = true } else { dismiss() } }
                    .confirmationDialog("The packed roll isn't saved yet", isPresented: $confirmClose, titleVisibility: .visible) {
                        Button("Close without it", role: .destructive) { dismiss() }
                        Button("Save it") { page = .storage }
                    } message: { Text("Closing Settings removes the file. Your roll stays as it is.") }
            }
            .task(id: page) { await refresh() }
        }
        .tint(Theme.caramel)
        .presentationBackground(Theme.body)
        // Outside the stack: opening a page isn't leaving Settings.
        .onDisappear { model.backup.leave() }
        .interactiveDismissDisabled(model.backup.stage != .idle)
        #if DEBUG
        .onAppear {
            let d = UserDefaults.standard
            if d.integer(forKey: "trashed") > 0 { model.roll.trash(Array(model.roll.items.prefix(d.integer(forKey: "trashed"))), photoToo: false) }
            if let name = d.string(forKey: "page") { page = Page(rawValue: name) }
        }
        #endif
    }

    private func refresh() async {
        undeveloped = await model.waitingShots()
        owedBytes = await model.owedSize()
        usage = await model.roll.measured()
    }

    private func link(_ to: Page, _ symbol: String, _ name: String, note: String? = nil, value: String? = nil) -> some View {
        Button { page = to } label: {
            HStack(spacing: Space.s) {
                SettingRow(symbol: symbol, name: name, note: note, value: value).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.dim).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: what needs the user

    private var state: Attention.State {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "attention") == "off" { return .init(photosOff: true, owed: 3, owedBytes: 24_000_000, undeveloped: 1) }
        if UserDefaults.standard.string(forKey: "attention") == "owed" { return .init(owed: 3, owedBytes: 24_000_000, expiry: Date() + 86_400) }
        #endif
        return .init(photosOff: model.photosIsOff, savesToPhotos: model.prefs.saveToPhotos, owed: model.owedToPhotos, owedBytes: owedBytes,
                     behind: model.behindInPhotos, undeveloped: undeveloped, expiry: expiry)
    }

    @ViewBuilder private var attention: some View {
        let all = Attention.needed(state)
        if !all.isEmpty {
            Section {
                ForEach(all) { a in
                    AttentionCard(attention: a, problem: a.kind == .owed ? owedProblem : nil) { buttons(a.kind) }
                        .listRowInsets(.init(top: Space.xs, leading: 0, bottom: Space.xs, trailing: 0))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
        }
    }

    @ViewBuilder private func buttons(_ kind: Attention.Kind) -> some View {
        switch kind {
        case .photosOff:
            SmallButton("Allow access", .main, action: TurnedOff.openIOSSettings)
            if state.owed > 0 { leaveOut }
        case .owed:
            SmallButton(sendingOwed ? "Adding…" : "Add now", .main, busy: sendingOwed) {
                Task {
                    sendingOwed = true
                    let problem = await model.sendOwedToPhotos(), left = await model.owedSize()
                    withAnimation(Motion.move) { (owedProblem, owedBytes, sendingOwed) = (problem, left, false) }
                    if problem == nil { Feedback.success() } else { Feedback.refused() }
                }
            }
            leaveOut
        case .undeveloped:
            SmallButton(model.developingKept ? "Developing…" : "Develop now", .main, busy: model.developingKept) {
                Task {
                    await model.developKeptShots(again: true)
                    let left = await model.waitingShots(), now = await model.roll.measured()
                    withAnimation(Motion.move) { (undeveloped, usage) = (left, now) }
                }
            }
        case .expiring:
            SmallButton("Back up the roll", .main) { page = .storage }
        }
    }

    private var leaveOut: some View {
        SmallButton("Leave out") { confirmForget = true }.disabled(sendingOwed)
            .confirmationDialog("Leave \(model.owedToPhotos == 1 ? "it" : "them") out of Photos?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Leave out", role: .destructive) {
                    Task { await model.forgetOwed(); let left = await model.owedSize(); withAnimation(Motion.move) { owedBytes = left } }
                }
            } message: { Text("\(model.owedToPhotos == 1 ? "It stays" : "They stay") on Caramel's roll, and can still be saved from there. Originals kept to go underneath are deleted.") }
    }

    // MARK: groups

    private var expiry: Date? {
        #if DEBUG
        if let days = UserDefaults.standard.string(forKey: "expires").flatMap(Double.init) { return Date() + days * 86_400 }
        #endif
        return AppExpiry.date
    }

    /// Only for copies that expire (installed from Xcode or SideStore).
    @ViewBuilder private var thisCopy: some View {
        @Bindable var prefs = model.prefs
        if let expiry {
            Section {
                SettingRow(symbol: "hourglass", name: "Opens until \(AppExpiry.text(expiry))",
                           note: "Install it again over the top, don't delete it")
                    .accessibilityElement(children: .combine)
                Toggle(isOn: $prefs.remindExpiry) { SettingRow(symbol: "bell", name: "Remind me the day before") }
                    .onChange(of: prefs.remindExpiry) { _, on in
                        Task {
                            let set = await AppExpiry.setReminder(on, ask: true)
                            withAnimation(Motion.snap) {
                                if on { notificationsOff = !set }
                                if !set { prefs.remindExpiry = false }
                            }
                        }
                    }
                if notificationsOff { TurnedOff(text: "Notifications are off for Caramel in iOS Settings.") }
            }.onPanel()
        }
    }

    private var backupNote: String {
        switch model.backup.stage {
        case .packing: "Packing the roll: \(Int(model.backup.fraction * 100))%"
        case .importing: "Adding to the roll: \(Int(model.backup.fraction * 100))%"
        case .ready: "The packed roll is ready to save"
        case .idle: LastBackup.text(lastBackup)
        }
    }

    /// At the foot, like the maker's mark on the bottom of a tin.
    private var plate: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return VStack(spacing: Space.xs) {
            CaramelMark(width: 60).padding(.bottom, Space.xs)
            Text("Caramel \(version)").font(Theme.heading).foregroundStyle(Theme.soft)
            if let s = model.lastDevelopSeconds {
                Text("Last photo developed in \(s.formatted(.number.precision(.fractionLength(1)))) s").font(Theme.small).foregroundStyle(Theme.dim)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.bottom, Space.s)
        .accessibilityElement(children: .combine)
    }
}

/// When a packed roll was last put somewhere, as far as Latent knows.
enum LastBackup {
    static let key = "lastBackup"

    static func text(_ stamp: Double, now: Date = Date()) -> String {
        guard stamp > 0 else { return "Not backed up yet" }
        let then = Date(timeIntervalSince1970: stamp)
        // "in 0 seconds" and clocks set back read oddly.
        if now.timeIntervalSince(then) < 60 { return "Backed up just now" }
        return "Backed up \(then.formatted(.relative(presentation: .named)))"
    }
}

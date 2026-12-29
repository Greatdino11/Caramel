import SwiftUI

// What the settings pages are made of: panels set into the camera's body, each under its name.

extension View {
    /// A page of settings, with its name at the top.
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .contentMargins(.top, Space.s, for: .scrollContent)
            .softTop()
            .background(Theme.sheet.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(Theme.title).foregroundStyle(Theme.label)
                        .lineLimit(1).minimumScaleFactor(0.7).deckType()
                        .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
                }
            }
    }

    /// The page fades out under its name, rather than ending at a line.
    @ViewBuilder private func softTop() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }

    /// A list of panels, as far from the sides as everything else.
    func settingsList() -> some View {
        listStyle(.insetGrouped).listSectionSpacing(Space.xl).contentMargins(.horizontal, Space.edge, for: .scrollContent)
    }

    /// Rows of a list, on a panel.
    func onPanel() -> some View { listRowBackground(Theme.panel).listRowSeparatorTint(Theme.line) }

    /// What's at the bottom for the thumb, floating over the page, which goes on under it to the edge of the screen.
    @ViewBuilder func bottomBar(@ViewBuilder _ content: () -> some View) -> some View {
        let bar = content().padding(.horizontal, Space.edge).padding(.bottom, Space.xs)
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, spacing: Space.l) { bar }.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                bar.padding(.top, Space.xl).background {
                    LinearGradient(colors: [Theme.sheet.opacity(0), Theme.sheet.opacity(0.9)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
                }
            }
        }
    }
}

/// The name over a group.
struct GroupName: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(Theme.heading).foregroundStyle(Theme.soft).textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row: a symbol, a name, one short line where it helps, and what it's set to.
struct SettingRow: View {
    let symbol: String
    let name: String
    var note: String?
    var value: String?
    var tint = Theme.label
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .subheadline) private var column = 26.0

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: .center, spacing: Space.m) {
            if !large {
                Image(systemName: symbol).font(.system(.body, weight: .medium)).foregroundStyle(!enabled ? Theme.dim : tint == Theme.label ? Theme.soft : tint)
                    .frame(width: column).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Theme.text).foregroundStyle(enabled ? tint : Theme.dim)
                if let note { Text(note).font(Theme.note).foregroundStyle(enabled ? Theme.soft : Theme.dim) }
                if large { valueText }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !large, value != nil { Spacer(minLength: Space.s); valueText }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var valueText: some View {
        if let value {
            Text(value).font(Theme.value).foregroundStyle(Theme.soft).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .contentTransition(.numericText())
        }
    }
}

/// A button that isn't the main one on the page; the one that's likely wanted is written in caramel. The candy is for `PrimaryButton`.
struct SmallButton: View {
    enum Tone { case main, plain, delete }
    let title: String
    var tone = Tone.plain
    var busy = false
    let action: () -> Void

    init(_ title: String, _ tone: Tone = .plain, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.tone = tone; self.busy = busy; self.action = action
    }

    var body: some View {
        Button(action: action) { SmallButtonFace(title: title, tone: tone, busy: busy) }
            .buttonStyle(.press(.key)).disabled(busy)
    }
}

/// How it looks, for a button that needs its own kind of action.
struct SmallButtonFace: View {
    let title: String
    var tone = SmallButton.Tone.plain
    var busy = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: Space.s) {
            if busy { ProgressView().controlSize(.small).tint(tone == .main ? Theme.caramel : Theme.label) }
            Text(title).font(Theme.button).multilineTextAlignment(.center)
        }
        .foregroundStyle(tone == .main ? Theme.caramel : !enabled && !busy ? Theme.dim : tone == .delete ? Theme.warning : Theme.label)
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, minHeight: Space.target)
        .background(Theme.raised, in: Capsule())
        .overlay { if contrast == .increased { Capsule().stroke(tone == .main ? Theme.caramel : Theme.soft, lineWidth: 1) } }
        .contentShape(Capsule())
    }
}

extension Theme {
    /// What can't be undone. Only on words that say so.
    static let warning = Color(red: 1, green: 0.45, blue: 0.39)
    /// Dug out of a panel, for something to lie in.
    static let slot = Color(red: 0.043, green: 0.037, blue: 0.033)
}

func sizeText(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

/// "1 photo", "12 photos".
func counted(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")" }

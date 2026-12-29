import SwiftUI

/// A word from the camera, over whatever's on screen, and at most one thing to do about it. It drops from the island, stays while a finger is on it,
/// and can be flicked back up.
struct Toast: View {
    let text: String
    var button: String?
    var hint: String?
    var action: () -> Void = {}
    /// Flicked away. Nil: it was the camera's own message (`model.notice`), and that goes; one with a button then just springs back.
    var flicked: (() -> Void)?

    @Environment(AppModel.self) private var app: AppModel?
    @State private var pull: CGFloat = 0
    /// It has come down: a drop of caramel, the one soft thing in the app.
    @State private var drops = 0
    @GestureState private var held = false

    private var away: (() -> Void)? { flicked ?? (button == nil ? { app?.dismissNotice() } : nil) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.xs) { words.lineLimit(1).fixedSize(); key }
            HStack(spacing: Space.xs) { words; key }
        }
        .floating(in: RoundedRectangle(cornerRadius: 22, style: .continuous), soft: true)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modifier(Splat(times: drops))
        .task { try? await Task.sleep(for: .milliseconds(190)); if !Task.isCancelled { drops += 1 } }
        .offset(y: pull)
        .gesture(flick)
        .simultaneousGesture(TapGesture().onEnded { if button == nil { leave() } })
        .onChange(of: held) {
            app?.holdNotice(held)
            if !held, pull != 0 { withAnimation(Motion.glide) { pull = 0 } }        // the system took the touch away
        }
        .onDisappear { if held { app?.holdNotice(false) } }
        .frame(maxWidth: 460)
        .transition(Motion.isReduced ? .opacity : .asymmetric(insertion: .modifier(active: Dropping(up: true), identity: Dropping(up: false)).animation(Motion.drop),
                                                             removal: .modifier(active: Dropping(up: true), identity: Dropping(up: false)).animation(Motion.away)))
        .onChange(of: text, initial: true) { speak() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { leave() }
    }

    private var words: some View {
        Text(text).font(Theme.note.weight(.medium)).foregroundStyle(.primary)       // the glass is light over something light
            .multilineTextAlignment(button == nil ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 18).padding(.trailing, button == nil ? 18 : 0).padding(.vertical, 12)
            .frame(minHeight: Space.target)
    }

    @ViewBuilder private var key: some View {
        if let button {
            Button(action: action) {
                Text(button).font(Theme.button).foregroundStyle(Theme.cocoa).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).frame(minHeight: 32)
                    .contentShape(Rectangle().inset(by: -6))          // a fingertip high
            }
            .buttonStyle(ToffeeStyle(fill: Theme.caramel))
            .padding(.leading, Space.s).padding(.trailing, 6)
            .accessibilityLabel(hint ?? button)
        }
    }

    private var flick: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($held) { _, held, _ in held = true }
            .onChanged { g in
                let y = g.translation.height
                pull = y < 0 && away != nil ? y : Motion.rubber(y, limit: 22)
            }
            .onEnded { g in
                if away != nil, g.translation.height + Motion.coast(g.velocity.height) < -36 { leave() }
                else { withAnimation(Motion.glide) { pull = 0 } }
            }
    }

    private func leave() { withAnimation(Motion.away) { away?() } }

    private func speak() {
        var said = AttributedString(button == nil ? text : "\(text). \(hint ?? button ?? "")")
        said.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(said).post()
    }
}

/// Out of the island, or the top edge, and back.
private struct Dropping: ViewModifier {
    let up: Bool
    func body(content: Content) -> some View {
        content.scaleEffect(x: up ? 0.34 : 1, y: up ? 0.6 : 1, anchor: .top).offset(y: up ? -110 : 0).opacity(up ? 0 : 1).allowsHitTesting(!up)
    }
}

/// The camera's messages, one at a time. The newest is said at once, since it's usually the answer to something just done; one it cut short comes back.
struct Notices {
    private(set) var now: String?
    private(set) var waiting: [String] = []

    /// `read`: the one showing has been up long enough. `held`: a finger is on it, so it stays.
    mutating func add(_ message: String, read: Bool = false, held: Bool = false) {
        waiting.removeAll { Self.kind($0) == Self.kind(message) }
        // The same news, or the next number of a count, changes where it stands.
        if let now, Self.kind(now) != Self.kind(message) {
            if held { waiting.append(message); return }
            if !read { waiting.insert(now, at: 0) }
        }
        now = message
    }

    mutating func next() { now = waiting.isEmpty ? nil : waiting.removeFirst() }

    static func kind(_ message: String) -> String { message.filter { !$0.isNumber } }

    /// Reading a short line twice, or a long one once without hurrying.
    static func seconds(toRead text: String) -> Double { min(12, max(3.5, 1.5 + Double(text.count) / 14)) }
}

extension View {
    /// Shows what the camera says over this screen too: for what lies on top of the camera or the roll, like a sheet.
    func toasts(_ on: Bool = true, top: CGFloat = Space.s) -> some View { modifier(ToastPlace(on: on, top: top)) }
}

private struct ToastPlace: ViewModifier {
    @Environment(AppModel.self) private var model
    let on: Bool
    let top: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ZStack(alignment: .top) {
                if on, let notice = model.notice { Toast(text: notice).id(Notices.kind(notice)) }
            }
            .padding(.top, top).padding(.horizontal, Space.l)
            .animation(Motion.glide, value: model.notice)
        }
    }
}

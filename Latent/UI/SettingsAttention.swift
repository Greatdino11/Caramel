import SwiftUI

/// Something that needs the user, at the top of Settings. Not there when all is well.
struct Attention: Equatable, Identifiable {
    enum Kind { case photosOff, owed, undeveloped, expiring }
    let kind: Kind
    let title: String, text: String
    var id: Kind { kind }

    /// Everything they're worked out from.
    struct State: Equatable {
        var photosOff = false, savesToPhotos = true
        /// Photos that haven't reached the Photos app, the room their copies take, and ones changed since they did.
        var owed = 0, owedBytes: Int64 = 0, behind = 0
        var undeveloped = 0
        var expiry: Date?
    }

    static func needed(_ s: State, now: Date = Date()) -> [Attention] {
        var all: [Attention] = []
        let them = s.owed == 1 ? "It's" : "They're"
        if s.photosOff, s.savesToPhotos || s.owed > 0 || s.behind > 0 {
            let waiting = s.owed > 0 ? "\(counted(s.owed, "photo")) \(s.owed == 1 ? "is" : "are") waiting, safe on the roll."
                : s.behind > 0 ? "\(counted(s.behind, "changed photo")) can't be updated there." : "New photos are only on Caramel's roll."
            all.append(.init(kind: .photosOff, title: "Caramel can't add to Photos", text: waiting + " Allow access and Photos catches up."))
        } else if s.owed > 0 {
            all.append(.init(kind: .owed, title: "\(counted(s.owed, "photo")) not in Photos yet",
                             text: them + " safe on the roll." + (s.owedBytes > 1_000_000 ? " The copies waiting take \(sizeText(s.owedBytes))." : "")))
        }
        if s.undeveloped > 0 {
            all.append(.init(kind: .undeveloped, title: "\(counted(s.undeveloped, "photo")) not developed yet",
                             text: "Taken and kept safe, but not on the roll."))
        }
        if let expiry = s.expiry, AppExpiry.isSoon(expiry, now: now) {
            all.append(.init(kind: .expiring, title: "Caramel stops opening soon",
                             text: "Install it again before \(AppExpiry.text(expiry)), over the top. Don't delete it: the roll is inside."))
        }
        return all
    }
}

struct AttentionCard<Buttons: View>: View {
    let attention: Attention
    /// What went wrong the last time, instead of the usual line.
    var problem: String?
    @ViewBuilder let buttons: Buttons
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: symbol).font(Theme.heading).foregroundStyle(Theme.label).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(attention.title).font(Theme.heading).foregroundStyle(Theme.label)
                    Text(problem ?? attention.text).font(Theme.note).foregroundStyle(Theme.soft)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // Side by side, or one under the other when the words are large.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) { buttons }
                VStack(spacing: Space.s) { buttons }
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous).stroke(contrast == .increased ? Theme.soft : Theme.line, lineWidth: 1))
    }

    private var symbol: String {
        switch attention.kind {
        case .photosOff: "lock.fill"
        case .owed: "photo.badge.arrow.down.fill"
        case .undeveloped: "film.fill"
        case .expiring: "hourglass"
        }
    }
}

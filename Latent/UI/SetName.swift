import SwiftUI

/// A film's name set in type, one letter struck after another, and its speed beside it.
struct SetName: View {
    let film: FilmStock
    /// Set, or not yet. Change it to have the name struck.
    var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = film.name
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.m) {
                Struck(text: name, time: shown ? 1 : 0).fixedSize()
                speed
            }
            // A long name, or large text: over as many lines as it takes.
            VStack(spacing: Space.xs) {
                Text(name).multilineTextAlignment(.center).opacity(shown ? 1 : 0)
                speed
            }
        }
        .font(Theme.title)
        .foregroundStyle(Theme.label)
        .animation(reduceMotion || !shown ? Motion.fade : .linear(duration: Struck.duration(name)), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(film.displayName)
        .accessibilityHidden(!shown)
    }

    private var speed: some View {
        Text("\(film.iso)")
            .font(Theme.value).foregroundStyle(Theme.soft)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Theme.dim, lineWidth: 1))
            .opacity(shown ? 1 : 0)
            .animation(shown ? Motion.fade.delay(reduceMotion ? 0 : Struck.duration(film.name) * 0.9) : Motion.fade, value: shown)
    }
}

/// Letters coming down one after the other, each from a little above the paper.
private struct Struck: View, Animatable {
    let text: String
    var time: Double
    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    static func duration(_ text: String) -> Double { 0.14 + Double(text.count) * 0.042 }

    var body: some View {
        let letters = Array(text), total = Self.duration(text)
        HStack(spacing: 0) {
            ForEach(letters.indices, id: \.self) { i in
                let t = min(1, max(0, (time * total - Double(i) * 0.042) / 0.14))
                let left = (1 - t) * (1 - t)
                Text(String(letters[i]))
                    .scaleEffect(1 + (Motion.isReduced ? 0 : 0.7 * left))
                    .opacity(t)
            }
        }
    }
}

import SwiftUI

/// Your photo on every film, side by side, so choosing doesn't come down to knowing what "Pine" means. Hold one to see it large.
struct FilmPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The film that's on now.
    let current: String
    /// The photo a film is being chosen for. Nil: it's for the next photos, shown on the newest one.
    var photo: RollItem?
    let choose: (String) -> Void

    @State private var samples = FilmSamples()
    @State private var back = 0                 // how many photos back the sample is
    @State private var held: HeldFilm?
    /// The film whose box in the strip this closes into.
    @State private var home: String?
    /// They've held one up before, and know that they can.
    @AppStorage("heldAFilm") private var knowsHolding = false
    @State private var hinted = false
    @ScaledMetric(relativeTo: .caption) private var cardWidth = 150.0

    private var films: [FilmStock] {
        photo == nil ? FilmStock.camera : FilmStock.choices(also: [photo.flatMap { model.roll.original(of: $0)?.stockID }, photo?.stockID, current].compactMap(\.self))
    }
    private var subjects: [RollItem] { photo.map { [$0] } ?? Array(model.roll.items.lazy.filter(\.hasNegative).prefix(12)) }

    var body: some View {
        let subjects = subjects
        let subject = subjects.isEmpty ? nil : subjects[back % subjects.count]
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(cardWidth, 330)), spacing: Space.m, alignment: .top)], alignment: .leading, spacing: Space.l) {
                ForEach(Array(films.enumerated()), id: \.element.id) { n, film in card(film, order: n, subject: subject) }
            }
            .padding(.horizontal, Space.edge)
            .padding(.bottom, 40)
        }
        .underBar { header(subjects) }
        .overlay(alignment: .bottom) {
            if !knowsHolding, !hinted {
                Text("Hold a film to see it large").font(Theme.small).foregroundStyle(.primary).multilineTextAlignment(.center)
                    .padding(.horizontal, Space.l).padding(.vertical, Space.m).floating()
                    .padding(.bottom, Space.s).transition(.opacity).allowsHitTesting(false)
                    .task { try? await Task.sleep(for: .seconds(5)); withAnimation(Motion.fade) { hinted = true } }
            }
        }
        .coordinateSpace(.named(Self.space))
        .overlay { if let held { HeldFilmView(held: held, samples: samples, subject: subject, recipe: subject.map(model.roll.recipe)) } }
        .background(Theme.body)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.body)
        .presentationCornerRadius(Radius.sheet)
        .interactiveDismissDisabled(held != nil)
        .preferredColorScheme(.dark)
        .closingInto(photo == nil ? home ?? current : nil)
    }

    static let space = "films"

    private func card(_ film: FilmStock, order: Int, subject: RollItem?) -> some View {
        FilmCard(film: film, samples: samples, on: film.id == current, away: held?.id == film.id,
                 hold: { hold(film, from: $0) }, letGo: letGo, choose: { pick(film.id) })
            .task(id: subject?.id) {
                await samples.print(film, on: subject, recipe: subject.map(model.roll.recipe), strength: 1, order: order)
            }
    }

    // MARK: held up close

    private func hold(_ film: FilmStock, from frame: CGRect) {
        let id = film.id
        Feedback.lift()
        withAnimation(Motion.fade) { knowsHolding = true }
        held = HeldFilm(film: film, from: frame)
        // The next turn, so that it's drawn where it lives first.
        Task { if held?.id == id, held?.leaving == false { withAnimation(Motion.isReduced ? Motion.fade : Motion.hero) { held?.up = true } } }
    }

    private func letGo() {
        guard let id = held?.id else { return }
        held?.leaving = true
        withAnimation(Motion.isReduced ? Motion.fade : Motion.hero) { held?.up = false } completion: { if held?.id == id, held?.leaving == true { held = nil } }
    }

    // MARK: pieces

    private func header(_ subjects: [RollItem]) -> some View {
        let words = VStack(alignment: .leading, spacing: 1) {
            Text("Compare films").font(Theme.title).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
            Text(photo != nil ? "On this photo" : subjects.isEmpty ? "On a test picture" : back % subjects.count == 0 ? "On your latest photo" : "On an earlier photo")
                .font(Theme.note).foregroundStyle(Theme.soft).contentTransition(.opacity)
        }
        // Side by side, or under each other where the type is too large for that.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { words.fixedSize(); Spacer(minLength: 0); GlassGroup { HStack(spacing: Space.s) { headerButtons(subjects) } } }
            VStack(alignment: .leading, spacing: Space.s) { words; GlassGroup { HStack(spacing: Space.s) { headerButtons(subjects) } } }
            VStack(alignment: .leading, spacing: Space.s) { words; GlassGroup { VStack(alignment: .leading, spacing: Space.s) { headerButtons(subjects) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.s)
    }

    @ViewBuilder private func headerButtons(_ subjects: [RollItem]) -> some View {
        if subjects.count > 1 {
            HeaderButton(title: "Next photo", icon: "arrow.triangle.2.circlepath", spoken: "Show the films on another photo") {
                Feedback.selection(); withAnimation(Motion.fade) { back += 1 }
            }
        }
    }

    private func pick(_ id: String) {
        Feedback.selection()
        home = id
        choose(id)
        dismiss()
    }
}

extension View {
    /// What this scrolls goes under the bar and softly out of sight there; before iOS 26 the bar is solid.
    @ViewBuilder fileprivate func underBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .top, spacing: 0) {
                bar().background {
                    // The soft edge alone has let go by the title: it couldn't be read over a photo.
                    LinearGradient(stops: [.init(color: Theme.body.opacity(0.96), location: 0), .init(color: Theme.body.opacity(0.93), location: 0.9), .init(color: Theme.body.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
        else { safeAreaInset(edge: .top, spacing: 0) { bar().background(Theme.body).overlay(alignment: .bottom) { Theme.line.frame(height: 0.5) } } }
    }

    /// The page shrinks back into this film's box in the strip.
    @ViewBuilder fileprivate func closingInto(_ film: String?) -> some View {
        if #available(iOS 18, *), let film, let space = FilmPlaces.strip { navigationTransition(.zoom(sourceID: film, in: space)) } else { self }
    }
}

private struct HeaderButton: View {
    let title: String, icon: String, spoken: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(Theme.small)
                Text(title).font(Theme.small)
            }
            .foregroundStyle(.primary).lineLimit(1).fixedSize()
            .padding(.horizontal, Space.m).padding(.vertical, 9)
            .floating()
            .fingertip()
        }
        .buttonStyle(.press)
        .accessibilityLabel(spoken)
    }
}

private struct OnBadge: View {
    var body: some View {
        Label("On", systemImage: "checkmark").font(Theme.small).labelStyle(TightLabel()).foregroundStyle(Theme.cocoa)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xs).background(Theme.caramel, in: Capsule())
    }
    private struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(spacing: 3) { configuration.icon; configuration.title } }
    }
}

// MARK: - A film

/// One film: its picture, its name and what it's like. Tap to use it, hold to see it large.
private struct FilmCard: View {
    let film: FilmStock
    let samples: FilmSamples
    let on: Bool
    /// Held up close: its place here is empty.
    let away: Bool
    let hold: (CGRect) -> Void, letGo: () -> Void, choose: () -> Void

    @State private var frame = FrameBox()
    @State private var holding: Task<Void, Never>?
    /// The finger that's down has already held it up: letting go isn't choosing.
    @State private var looked = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        Button { if !looked { choose() } } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        FilmPicture(film: film, samples: samples).opacity(away ? 0 : 1)
                    }
                    .background(Theme.panel)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(on ? Theme.caramel : .clear, lineWidth: 2.5))
                    .overlay(alignment: .topLeading) {
                        if on { OnBadge().padding(Space.s) }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FilmPicker.space)) } action: { [frame] in frame.rect = $0 }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(film.name).font(Theme.heading).foregroundStyle(on ? Theme.caramel : Theme.label).multilineTextAlignment(.leading)
                    Text(verbatim: "\(film.iso)").font(Theme.value).foregroundStyle(Theme.soft)
                }
                .padding(.top, Space.xs)
                Text(film.gist).font(Theme.note).foregroundStyle(Theme.soft)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HeldStyle(pressed: pressed))
        .onDisappear(perform: gone)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(film.displayName). \(film.blurb)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, choose)
    }

    private func pressed(_ down: Bool) {
        holding?.cancel()
        if down {
            looked = false
            holding = Task {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                looked = true
                hold(frame.rect)
            }
        } else if looked {
            letGo()
            // Not at once: the button's own action comes with the same lift of the finger, before this or after it.
            holding = Task { try? await Task.sleep(for: .milliseconds(100)); if !Task.isCancelled { looked = false } }
        }
    }

    /// Scrolled away or closed with the finger still on it.
    private func gone() { holding?.cancel(); if looked { looked = false; letGo() } }

    /// Kept up to date while scrolling without redrawing anything.
    @MainActor private final class FrameBox { var rect = CGRect.zero }

    private struct HeldStyle: ButtonStyle {
        let pressed: (Bool) -> Void
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.97 : 1)
                .animation(Motion.press, value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, down in pressed(down) }
        }
    }
}

/// The film's picture, or its box until that's been made. Only this watches the pictures come in.
private struct FilmPicture: View {
    let film: FilmStock
    let samples: FilmSamples

    var body: some View {
        let picture = samples.pictures[film.id]
        ZStack {
            UnprintedFilm(film: film)
            if let picture { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.4), value: picture == nil)
    }
}

/// Until its picture is made: the film's box, in the shade.
private struct UnprintedFilm: View {
    let film: FilmStock
    var body: some View {
        Canvas { [face = FilmFace.of(film)] c, s in
            let k = 0.4, side = s.height * 0.6
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(face.ground * k)))
            face.mark.draw(in: CGRect(x: s.width - side, y: s.height - side, width: side, height: side), colours: face.colours.map { $0 * k },
                           ground: face.ground * k, &c)
        }
    }
}

// MARK: - Up close

private struct HeldFilm: Equatable {
    let film: FilmStock
    /// Where its card is.
    let from: CGRect
    var up = false
    /// The finger is off it. It can't come up again after this.
    var leaving = false
    var id: String { film.id }
}

/// The film's picture as large as the page, for as long as the finger stays down.
private struct HeldFilmView: View {
    let held: HeldFilm
    let samples: FilmSamples
    let subject: RollItem?
    let recipe: DevelopOptions?
    @State private var sharp: UIImage?

    var body: some View {
        GeometryReader { page in
            let side = min(page.size.width - Space.m * 2, page.size.height - 180)
            let there = CGRect(x: (page.size.width - side) / 2, y: (page.size.height - side) / 2 - 24, width: side, height: side)
            let r = held.up || Motion.isReduced ? there : held.from
            ZStack(alignment: .topLeading) {
                Theme.surround.opacity(held.up ? 1 : 0).ignoresSafeArea()
                ZStack {
                    FilmPicture(film: held.film, samples: samples)
                    if let sharp { Image(uiImage: sharp).resizable().scaledToFill().transition(.opacity) }
                }
                .frame(width: r.width, height: r.height)
                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .shadow(color: .black.opacity(held.up ? 0.6 : 0), radius: 24, y: 10)
                .offset(x: r.minX, y: r.minY)
                .opacity(Motion.isReduced && !held.up ? 0 : 1)
                HStack(spacing: Space.m) {
                    FilmLabel(film: held.film, size: .row)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(held.film.displayName).font(Theme.heading).foregroundStyle(Theme.label)
                        Text(held.film.gist).font(Theme.note).foregroundStyle(Theme.soft)
                    }
                }
                .offset(x: there.minX, y: there.maxY + Space.l)
                .opacity(held.up ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: held.id) {
            let picture = await samples.large(held.film, on: subject, recipe: recipe, strength: 1)
            if !Task.isCancelled { withAnimation(Motion.fade) { sharp = picture } }
        }
    }
}

// MARK: - The pictures

/// The picker's pictures: one photo, small, printed on each film as its card comes into view, and kept while there's room.
@MainActor @Observable
final class FilmSamples {
    private(set) var pictures: [String: UIImage] = [:]
    @ObservationIgnored private var shown: String?
    @ObservationIgnored private var scene: Task<CIImage, Error>?
    @ObservationIgnored private var line: [(order: Int, go: CheckedContinuation<Void, Never>)] = []
    @ObservationIgnored private var printing = false
    private static let kept: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 90; return c }()

    /// - Parameter order: the film's place on the page. They're printed one at a time, the uppermost first.
    func print(_ film: FilmStock, on photo: RollItem?, recipe: DevelopOptions?, strength: Double, order: Int = 0) async {
        let subject = photo?.id ?? "test"
        if shown != subject {
            shown = subject; scene = nil; pictures = [:]
        }
        let options = Darkroom.sampleOptions(recipe, film: film, strength: strength)
        let settings = JSONEncoder(); settings.outputFormatting = .sortedKeys
        let key = "\(subject)|\(LUT.cacheKey(film, expandSDR: false))|\((try? settings.encode(options))?.base64EncodedString() ?? "")" as NSString
        if let ready = Self.kept.object(forKey: key) { pictures[film.id] = ready; return }
        await turn(order)
        defer { next() }
        guard shown == subject, !Task.isCancelled else { return }
        if let ready = Self.kept.object(forKey: key) { pictures[film.id] = ready; return }
        if scene == nil {
            let negative = photo?.negativeURL
            scene = Task { try await OnScreen.shared.run { try await Darkroom.shared.sampleScene(negative: negative, format: options.negativeFormat) } }
        }
        guard let scene, let small = try? await scene.value, !Task.isCancelled,
              let print = try? await OnScreen.shared.run({ try await Darkroom.shared.sample(small, options: options, stock: film) }) else { return }
        let picture = UIImage(cgImage: print)
        Self.kept.setObject(picture, forKey: key)
        if shown == subject { pictures[film.id] = picture }
    }

    /// The same picture, sharp enough for the whole page. Nil if it can't be made.
    func large(_ film: FilmStock, on photo: RollItem?, recipe: DevelopOptions?, strength: Double) async -> UIImage? {
        let options = Darkroom.sampleOptions(recipe, film: film, strength: strength, grain: 1)
        let negative = photo?.negativeURL
        let print = try? await OnScreen.shared.run {
            let data = try await Task.detached { try negative.map { try Data(contentsOf: $0) } }.value
            return try await Darkroom.shared.preview(negative: data, recipe: options, stock: film, maxPixel: 1600)
        }
        return print.map { UIImage(cgImage: $0) }
    }

    private func turn(_ order: Int) async {
        await withCheckedContinuation { go in
            line.append((order, go))
            guard !printing else { return }
            printing = true
            Task { next() }         // once every card on the page has asked
        }
    }

    private func next() {
        guard let first = line.indices.min(by: { line[$0].order < line[$1].order }) else { printing = false; return }
        line.remove(at: first).go.resume()
    }
}

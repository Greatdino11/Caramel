import SwiftUI

/// Your photo on every film, side by side, so choosing doesn't come down to knowing what "Pine" means. Hold one to see it large.
struct FilmPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The film that's on now.
    let current: String
    /// The photo a film is being chosen for. Nil: it's for the next photos, shown on the newest one.
    var photo: RollItem?
    /// How it's put away, when it isn't a sheet.
    var close: (() -> Void)?
    /// Whether it's scrolled to the top; whether a film is being held up.
    var atTop: (Bool) -> Void = { _ in }, holding: (Bool) -> Void = { _ in }
    /// Not now: nothing is printed for it. Whether it's in sight; until it is there's no hurry.
    var waiting = false, inSight = true
    /// The boxes that are on their way to its places, or from them: until they're there, the places are empty.
    var board: FilmsBoard?
    var empty = false
    /// The heading, and what's written under the films, come once there's something to read them for.
    var heading = true, words = true
    let choose: (String) -> Void

    @State private var samples = FilmSamples()
    @State private var back = 0                 // how many photos back the sample is
    @State private var held: HeldFilm?
    /// They've held one up before, and know that they can.
    @AppStorage("heldAFilm") private var knowsHolding = false
    @ScaledMetric(relativeTo: .caption) private var cardWidth = 150.0

    private var films: [FilmStock] {
        photo == nil ? FilmStock.camera : FilmStock.choices(also: [photo.flatMap { model.roll.original(of: $0)?.stockID }, photo?.stockID, current].compactMap(\.self))
    }
    private var subjects: [RollItem] { photo.map { [$0] } ?? Array(model.roll.items.lazy.filter(\.hasNegative).prefix(12)) }

    @State private var room: CGFloat = 0
    /// Always two side by side, however large the type is: that's what comparing is.
    private var least: CGFloat { min(cardWidth, room > 0 ? ((room - Space.m) / 2).rounded(.down) : 180) }
    private var endsWide: Bool { Int((room + Space.m) / (least + Space.m)) == 2 && films.count % 2 == 1 }

    /// The page of the camera (`FilmsDrawer`) has its own ground.
    private struct OwnSheet: ViewModifier {
        let own: Bool
        func body(content: Content) -> some View { if own { content.asSheet() } else { content } }
    }

    var body: some View {
        let subjects = subjects
        let subject = subjects.isEmpty ? nil : subjects[back % subjects.count]
        ScrollView {
            let films = Array(films.enumerated()), last = endsWide ? films.last : nil
            VStack(alignment: .leading, spacing: Space.l) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: Space.m, alignment: .top)], alignment: .leading, spacing: Space.l) {
                    ForEach(last == nil ? films : films.dropLast(), id: \.element.id) { n, film in card(film, order: n, subject: subject) }
                }
                // Two by two, the odd one out gets the whole of the last row.
                if let last { card(last.element, order: last.offset, subject: subject, wide: true) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .padding(.horizontal, Space.edge)
            .padding(.bottom, 40)
        }
        .whenAtTop(atTop)
        .underBar { header(subjects).opacity(heading ? 1 : 0).offset(y: heading || Motion.isReduced ? 0 : 10).animation(.easeOut(duration: heading ? 0.18 : 0.08), value: heading) }
        .coordinateSpace(.named(Self.space))
        .overlay { if let held { HeldFilmView(held: held, samples: samples, subject: subject, recipe: subject.map(model.roll.recipe)) } }
        .background(Theme.sheet)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .modifier(OwnSheet(own: close == nil))
        .interactiveDismissDisabled(held != nil)
        .preferredColorScheme(.dark)
        .onChange(of: held != nil) { holding(held != nil) }
        .onChange(of: samples.pictures.count, initial: true) { board?.pictures = samples.pictures }
    }

    static let space = "films"
    private struct Wanted: Equatable { let photo: String?, waiting: Bool }

    private func card(_ film: FilmStock, order: Int, subject: RollItem?, wide: Bool = false) -> some View {
        FilmCard(film: film, samples: samples, on: film.id == current, wide: wide, away: held?.id == film.id, empty: empty, words: words, placed: { [board] in board?.cards[film.id] = $0 },
                 hold: { hold(film, from: $0) }, letGo: letGo, choose: { pick(film.id) })
            .task(id: Wanted(photo: subject?.id, waiting: waiting)) {
                let recipe = subject.map(model.roll.recipe)
                guard !samples.recall(film, on: subject, recipe: recipe, strength: 1), !waiting else { return }
                // Ahead of time, but only if the camera is left alone for a moment.
                if !inSight { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return } }
                await samples.print(film, on: subject, recipe: recipe, strength: 1, order: order)
            }
    }

    // MARK: held up close

    private func hold(_ film: FilmStock, from frame: CGRect) {
        let id = film.id
        Feedback.lift()
        withAnimation(Motion.fade) { knowsHolding = true }
        held = HeldFilm(film: film, from: frame)
        // The next turn, so that it's drawn where it lives first.
        Task { if held?.id == id, held?.leaving == false { withAnimation(Motion.isReduced ? Motion.fade : Motion.glide) { held?.up = true } } }
    }

    private func letGo() {
        guard let id = held?.id else { return }
        held?.leaving = true
        withAnimation(Motion.isReduced ? Motion.fade : Motion.glide) { held?.up = false } completion: { if held?.id == id, held?.leaving == true { held = nil } }
    }

    // MARK: pieces

    private func header(_ subjects: [RollItem]) -> some View {
        let words = VStack(alignment: .leading, spacing: 1) {
            Text("Compare films").font(Theme.title).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
            Text(photo != nil ? "On this photo" : subjects.isEmpty ? "On a test picture" : back % subjects.count == 0 ? "On your latest photo" : "On an earlier photo")
                .font(Theme.note).foregroundStyle(Theme.soft).contentTransition(.opacity)
            if !knowsHolding { Text("Hold a film to see it large").font(Theme.note).foregroundStyle(Theme.soft).transition(.opacity) }
        }
        // Side by side, or under each other where the type is too large for that.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { words.fixedSize(); Spacer(minLength: 0); GlassGroup { HStack(spacing: Space.s) { headerButtons(subjects) } } }
            VStack(alignment: .leading, spacing: Space.s) { words; GlassGroup { HStack(spacing: Space.s) { headerButtons(subjects) } } }
            VStack(alignment: .leading, spacing: Space.s) { words; GlassGroup { VStack(alignment: .leading, spacing: Space.s) { headerButtons(subjects) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.m)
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
        choose(id)
        if let close { close() } else { dismiss() }
    }
}

extension View {
    /// What this scrolls goes under the bar and softly out of sight there; before iOS 26 the bar is solid.
    @ViewBuilder fileprivate func underBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .top, spacing: 0) {
                bar().background {
                    // The soft edge alone has let go by the title: it couldn't be read over a photo.
                    LinearGradient(stops: [.init(color: Theme.sheet.opacity(0.96), location: 0), .init(color: Theme.sheet.opacity(0.93), location: 0.9), .init(color: Theme.sheet.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
        else { safeAreaInset(edge: .top, spacing: 0) { bar().background(Theme.sheet).overlay(alignment: .bottom) { Theme.line.frame(height: 0.5) } } }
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
        .buttonStyle(.press(.key))
        .accessibilityLabel(spoken)
    }
}

// MARK: - A film

/// One film: its picture, its name and what it's like. Tap to use it, hold to see it large.
private struct FilmCard: View {
    let film: FilmStock
    let samples: FilmSamples
    let on: Bool
    /// As wide as two.
    var wide = false
    /// Held up close: its place here is empty.
    let away: Bool
    /// Its box is on the way to it, or back.
    var empty = false
    var words = true
    var placed: (CGRect) -> Void = { _ in }
    let hold: (CGRect) -> Void, letGo: () -> Void, choose: () -> Void

    @State private var frame = FrameBox()
    @State private var holding: Task<Void, Never>?
    /// The finger that's down has already held it up: letting go isn't choosing.
    @State private var looked = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        Button { if !looked { choose() } } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Color.clear.aspectRatio(wide ? 2 : 1, contentMode: .fit)
                    .overlay {
                        FilmPicture(film: film, samples: samples).opacity(away ? 0 : 1)
                    }
                    .background(Theme.panel)
                    .clipShape(shape)
                    .chosenRing(on, radius: Radius.m)
                    .opacity(empty ? 0 : 1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FilmPicker.space)) } action: { [frame, placed] in frame.rect = $0; placed($0) }
                Group {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(film.name).font(Theme.heading).foregroundStyle(on ? Theme.caramel : Theme.label).multilineTextAlignment(.leading)
                    Text(verbatim: "\(film.iso)").font(Theme.value).foregroundStyle(Theme.soft)
                }
                .padding(.top, Space.xs)
                Text(film.gist).font(Theme.note).foregroundStyle(Theme.soft)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(words ? 1 : 0).offset(y: words || Motion.isReduced ? 0 : 6)
                .animation(.easeOut(duration: words ? 0.18 : 0.08), value: words)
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
            Pressing(pressed: configuration.isPressed) { configuration.label.modifier(Touched(down: $0, touch: .print)) }
                .onChange(of: configuration.isPressed) { _, down in pressed(down) }
        }
    }
}

/// The film's picture, or its box until that's been made. Only this watches the pictures come in.
struct FilmPicture: View {
    let film: FilmStock
    let samples: FilmSamples

    var body: some View {
        let picture = samples.pictures[film.id]
        // The mark is gone before the picture comes up, and the picture before the mark is back: never one through the other.
        ZStack {
            Color(FilmFace.of(film).ground * UnprintedFilm.shade)
            UnprintedFilm(film: film).opacity(picture == nil && samples.plain == nil ? 1 : 0).animation(picture == nil ? .easeOut(duration: 0.12).delay(0.08) : Motion.swapOut, value: picture == nil)
            if let plain = samples.plain {
                Self.fill(plain).overlay(.black.opacity(0.6))
                    .transition(.opacity.animation(Motion.swapIn))
            }
            if let picture {
                Self.fill(picture)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.28).delay(0.07)), removal: .opacity.animation(Motion.swapOut)))
            }
        }
        .animation(.easeOut(duration: 0.28), value: picture == nil)
    }

    /// Each fills the tile by itself: sized together, a tall one under it made the other larger.
    private static func fill(_ image: UIImage) -> some View {
        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
    }
}

/// Until its picture is made: the film's box, in the shade.
struct UnprintedFilm: View {
    let film: FilmStock
    static let shade = 0.4
    var body: some View {
        Canvas { [face = FilmFace.of(film)] c, s in
            let k = Self.shade, side = s.height * 0.6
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
    /// The photo as it is, in the shade until it's there on each film.
    private(set) var plain: UIImage?
    @ObservationIgnored private var shown: String?
    @ObservationIgnored private var scene: Task<CIImage, Error>?
    @ObservationIgnored private var line: [(order: Int, go: CheckedContinuation<Void, Never>)] = []
    @ObservationIgnored private var printing = false
    private static let kept: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 90; return c }()

    private func key(_ film: FilmStock, _ subject: String, _ options: DevelopOptions) -> NSString {
        let settings = JSONEncoder(); settings.outputFormatting = .sortedKeys
        // Kept only while the app runs, and what a film is doesn't change in that time: its name says enough.
        return "\(subject)|\(film.id)|\((try? settings.encode(options))?.base64EncodedString() ?? "")" as NSString
    }

    /// Another photo: the last one's pictures go, and this one stands in for its own.
    func wait(for photo: RollItem, plain image: UIImage?) {
        start(photo.id)
        plain = image
    }

    private func start(_ subject: String) {
        guard shown != subject else { return }
        shown = subject; scene = nil; pictures = [:]; plain = nil
    }

    /// The film's picture if it's been made before. Says whether it was.
    func recall(_ film: FilmStock, on photo: RollItem?, recipe: DevelopOptions?, strength: Double) -> Bool {
        let subject = photo?.id ?? "test"
        guard let ready = Self.kept.object(forKey: key(film, subject, Darkroom.sampleOptions(recipe, film: film, strength: strength))) else { return false }
        start(subject)
        pictures[film.id] = ready
        return true
    }

    /// - Parameter order: the film's place on the page. They're printed one at a time, the uppermost first.
    func print(_ film: FilmStock, on photo: RollItem?, recipe: DevelopOptions?, strength: Double, order: Int = 0) async {
        let subject = photo?.id ?? "test"
        start(subject)
        let options = Darkroom.sampleOptions(recipe, film: film, strength: strength)
        let key = key(film, subject, options)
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

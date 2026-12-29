import SwiftUI

/// What Caramel does that other cameras don't, shown on the user's own latest photo, and the gestures that can't be seen.
struct HelpView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var pictures = HelpPictures()
    @State private var showing: LatentGesture?
    /// The cards on screen. They take turns, so that only one thing on the page moves.
    @State private var visible: Set<LatentGesture> = []

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Space.m, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                VStack(spacing: Space.m) {
                    card("No preview", "The viewfinder shows the plain scene. The film comes after you press.", small: false) {
                        BeforeAfter(pictures: pictures).aspectRatio(5 / 4, contentMode: .fit)
                    }
                    LazyVGrid(columns: columns, spacing: Space.m) {
                        card("The negative is kept", "Every photo has one: the whole scene, before any film.") {
                            NegativeStrip(pictures: pictures).frame(height: 132)
                        }
                        card("Develop it again", "Tap a film under a photo to see it on that one. Edit makes it lighter, crops it or levels it.") {
                            PrintFan(pictures: pictures).frame(height: 132)
                        }
                    }
                }
                group("On the camera", LatentGesture.camera)
                group("On a photo", LatentGesture.photos)
                NavigationLink { PhotosHelpView() } label: {
                    HStack {
                        SettingRow(symbol: "photo.on.rectangle", name: "What happens in Photos").frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.dim).accessibilityHidden(true)
                    }
                    .padding(Space.l).background(Theme.panel, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                }
                .buttonStyle(.press)
                Text("Where the iPhone can, Caramel shoots RAW and leaves out the phone's own processing.")
                    .font(Theme.note).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            .padding(.horizontal, Space.edge).padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .settingsPage("How Caramel works")
        .task { await pictures.load(from: model.roll) }
        .task(id: visible.isEmpty) { await takeTurns() }
    }

    private func card(_ title: String, _ text: String, small: Bool = true, @ViewBuilder picture: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            picture().frame(maxWidth: .infinity).clipped()
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(small ? Theme.button : Theme.heading).foregroundStyle(Theme.label)
                Text(text).font(Theme.note).foregroundStyle(Theme.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Space.m)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
    }

    // MARK: gestures

    private func group(_ title: String, _ gestures: [LatentGesture]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            GroupName(title).padding(.leading, Space.xs)
            LazyVGrid(columns: columns, spacing: Space.m) {
                ForEach(gestures) { g in
                    Button { Feedback.selection(); showing = g } label: {
                        card(g.title, g.how) {
                            GestureDrawing(gesture: g, playing: showing == g).frame(height: 124).background(Theme.raised.opacity(0.5))
                        }
                    }
                    .buttonStyle(.press)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(g.title): \(g.how)")
                    .onAppear { visible.insert(g) }.onDisappear { visible.remove(g) }
                }
            }
        }
    }

    private func takeTurns() async {
        guard !visible.isEmpty, !Motion.isReduced else { return }
        while !Task.isCancelled {
            let now = showing
            try? await Task.sleep(for: .seconds(now == nil ? 0.8 : LatentGesture.seconds))
            guard !Task.isCancelled, showing == now else { continue }       // one was tapped meanwhile: it gets its whole turn
            let all = LatentGesture.allCases, from = now.flatMap(all.firstIndex) ?? -1
            showing = (1...all.count).map { all[(from + $0) % all.count] }.first(where: visible.contains)
        }
    }
}

/// What Photos does with what Latent saves there.
struct PhotosHelpView: View {
    private let points: [(symbol: String, title: String, text: String)] = [
        ("photo", "One photo each", "Every photo on the roll is one photo in Photos: a standard (SDR) print that looks the same on every screen."),
        ("arrow.triangle.2.circlepath", "Changes follow", "Develop it again and the one in Photos is updated."),
        ("trash", "Deleted there, off the roll", "It goes to Deleted photos in Caramel, where you can put it back. Needs full access to Photos."),
        ("square.stack", "The original underneath", "If you keep it, Edit ▸ Revert in Photos brings back the RAW. But Photos then shows the photo in HDR, and apps like Lightroom may take the RAW instead of your print."),
        ("camera.filters", "Photographic Styles", "Change it with Edit ▸ Styles, on any iPhone. It stops working on a photo once you develop that again."),
        ("person.crop.square", "Portraits", "Focus them somewhere else with Edit ▸ Portrait."),
    ]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var column = 30.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ForEach(points, id: \.title) { p in
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: p.symbol).font(.system(.body, weight: .medium)).foregroundStyle(Theme.soft).frame(width: column).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(p.title).font(Theme.heading).foregroundStyle(Theme.label)
                            Text(p.text).font(Theme.text).foregroundStyle(Theme.soft)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .padding(.horizontal, Space.edge).padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .settingsPage("What happens in Photos")
    }
}

// MARK: - The three ideas

/// The latest photo as the scene was, on its film and on two others.
@MainActor @Observable
final class HelpPictures {
    private(set) var plain: UIImage?
    private(set) var film: UIImage?
    private(set) var name = FilmStock.physicalGold.displayName
    /// Three, the last on top. Nil: that sheet of paper is still blank.
    private(set) var prints: [UIImage?] = [nil, nil, nil]
    /// The drawn view stands in: there's no photo, or it's taking a while.
    private(set) var isDrawn = false

    func load(from roll: RollStore) async {
        guard plain == nil else { return }
        let late = Task { try await Task.sleep(for: .seconds(1)); standIn() }
        defer { late.cancel(); standIn() }
        guard let item = roll.items.first(where: \.hasNegative) else { return }
        let recipe = roll.recipe(for: item), place = item.negativeURL
        guard let negative = await Task.detached(operation: { try? Data(contentsOf: place) }).value,
              let own = DevelopOptions.resolveStock(stockID: item.stockID, recipe: recipe) ?? .physicalGold as FilmStock? else { return }
        // Both from the negative, so that they cover each other exactly.
        guard let a = await make({ try await Darkroom.shared.original(negative: negative, recipe: recipe, maxPixel: 1200) }),
              let b = await make({ try await Darkroom.shared.preview(negative: negative, recipe: recipe, stock: own, maxPixel: 1200) }) else { return }
        withAnimation(Motion.fade) { (plain, film, name) = (a, b, own.displayName); prints[2] = b }
        var full = recipe
        full.strength = 1
        let options = full, others = [FilmStock.memory, .press, .pine].filter { $0 != own }.prefix(2)
        for (place, stock) in zip([1, 0], others) {
            guard !Task.isCancelled else { return }
            let p = await make { try await Darkroom.shared.preview(negative: negative, recipe: options, stock: stock, maxPixel: 420) }
            withAnimation(Motion.develop) { prints[place] = p }
        }
    }

    private func standIn() {
        guard plain == nil, !isDrawn else { return }
        withAnimation(Motion.fade) { isDrawn = true }
    }

    private func make(_ job: @escaping () async throws -> CGImage) async -> UIImage? {
        (try? await OnScreen.shared.run(job)).map(UIImage.init(cgImage:))
    }
}

/// The scene and the photo, either side of a line that can be moved.
private struct BeforeAfter: View {
    let pictures: HelpPictures
    /// How much of it is still plain.
    @State private var part = 0.94
    @State private var from: Double?
    @State private var played = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, x = w * part
            ZStack(alignment: .topLeading) {
                picture(pictures.film, 1, geo.size)
                picture(pictures.plain, 0, geo.size).mask(alignment: .leading) { Rectangle().frame(width: x) }
                HStack {
                    label("Plain").opacity(played && part > 0.28 ? 1 : 0)
                    Spacer()
                    label(pictures.name).opacity(played && part < 0.62 ? 1 : 0)
                }
                .padding(Space.m).frame(maxHeight: .infinity, alignment: .bottom)
                .animation(Motion.fade, value: part > 0.28).animation(Motion.fade, value: part < 0.62)
                handle.position(x: x, y: geo.size.height / 2).opacity(played ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("before-after"))
                        .onChanged { g in
                            if from == nil { from = part }
                            let to = (from ?? part) + g.translation.width / w
                            let end = min(0.97, max(0.03, to))
                            if (end == 0.97 || end == 0.03), end != part { Feedback.stop() }
                            part = end
                        }
                        .onEnded { _ in from = nil })
            }
            .coordinateSpace(name: "before-after")
        }
        .clipped()
        // The film arrives, as it would after a photo.
        .onChange(of: pictures.film != nil || pictures.isDrawn, initial: true) { _, ready in if ready { play() } }
        .accessibilityElement()
        .accessibilityLabel("Your photo, plain on the left and on \(pictures.name) on the right")
        .accessibilityValue("\(Int(part * 100)) per cent plain")
        .accessibilityAdjustableAction { d in withAnimation(Motion.quiet) { part = min(0.97, max(0.03, part + (d == .increment ? 0.2 : -0.2))) } }
    }

    private func play() {
        guard !played else { return }
        played = true
        guard !Motion.isReduced else { part = 0.5; return }
        withAnimation(.spring(duration: 1.4, bounce: 0.12).delay(0.35)) { part = 0.5 }
    }

    @ViewBuilder private func picture(_ image: UIImage?, _ film: Double, _ size: CGSize) -> some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
            else if pictures.isDrawn { ScenePicture(film: film) } else { Theme.raised }
        }
        .frame(width: size.width, height: size.height).clipped()
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.small).foregroundStyle(Theme.label).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.body.opacity(0.78), in: Capsule()).deckType()
    }

    private var handle: some View {
        ZStack {
            Rectangle().fill(Theme.cream).frame(width: 2)
            Circle().fill(Theme.paper.shadow(.inner(color: .white.opacity(0.8), radius: 0.5, y: 1))).frame(width: 34, height: 34).shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            HStack(spacing: 5) {
                Image(systemName: "chevron.left"); Image(systemName: "chevron.right")
            }
            .font(.system(size: 10, weight: .black, design: .rounded)).foregroundStyle(Theme.cocoa)
        }
        .frame(width: 56).contentShape(Rectangle())
    }
}

/// The photo as it is on the film: light for dark, through the film's orange.
private struct NegativeStrip: View {
    let pictures: HelpPictures

    var body: some View {
        GeometryReader { geo in
            let frame = CGSize(width: geo.size.height * 0.66 * 0.72, height: geo.size.height * 0.66)
            ZStack {
                Theme.slot
                ZStack {
                    Color(red: 0.42, green: 0.20, blue: 0.12)
                    HStack(spacing: 5) {
                        ForEach(0..<6) { _ in
                            Group {
                                if let image = pictures.plain { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
                                else if pictures.isDrawn { ScenePicture() } else { Color(white: 0.75) }
                            }
                                .frame(width: frame.width, height: frame.height).clipped()
                        }
                    }
                    .colorInvert()
                    .colorMultiply(Color(red: 1, green: 0.62, blue: 0.42))
                    .fixedSize()
                    Canvas { ctx, size in
                        for x in stride(from: 3.0, to: size.width, by: 13) {
                            for y in [4.5, size.height - 12.5] {
                                ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: 7, height: 8), cornerRadius: 2.2), with: .color(Theme.slot))
                            }
                        }
                    }
                }
                .frame(width: geo.size.width + 60, height: frame.height + 34)
                .rotationEffect(.degrees(-5))
            }
            .frame(width: geo.size.width, height: geo.size.height).clipped()
        }
        .accessibilityHidden(true)
    }
}

/// The same photo on three films, lying on each other.
private struct PrintFan: View {
    let pictures: HelpPictures
    @State private var open = false

    var body: some View {
        GeometryReader { geo in ZStack {
            Theme.raised.opacity(0.5)
            ForEach(0..<3) { i in
                let side = Double(i - 1)
                print(i)
                    .frame(width: 66, height: 84)
                    .padding(3).background(Theme.cream)
                    .rotationEffect(.degrees(open ? side * 9 : 0), anchor: .bottom)
                    .offset(x: open ? side * 34 : 0, y: open ? abs(side) * 3 : 0)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .zIndex(Double(i))
                    .scaleEffect(min(1, geo.size.width / 178))
            }
        } }
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.25).delay(0.3)) { open = true } }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func print(_ i: Int) -> some View {
        ZStack {
            Theme.panel
            if pictures.isDrawn { ScenePicture(film: Double(i) / 2).saturation(i == 0 ? 0 : 1) }
            if let p = pictures.prints[i] { Image(uiImage: p).resizable().scaledToFill().frame(width: 66, height: 84).clipped().transition(.opacity) }
        }
    }
}

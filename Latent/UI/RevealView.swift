import SwiftUI

/// A new photo coming up in the tray, over the whole screen; then the film it's on is named. It never keeps anyone waiting: a tap, a pull down
/// or the button in the shutter's place puts it away at any moment, and it flies to the thumbnail.
struct RevealView: View {
    @Environment(AppModel.self) private var model
    private var reduceMotion: Bool { Motion.isReduced }
    let item: RollItem
    /// Takes the next photo, and puts this away.
    var shoot: () -> Void = {}
    var done: () -> Void

    @State private var image: UIImage?
    @State private var progress = 0.0
    @State private var named = false
    /// The camera behind it goes dark, and the safelight comes on.
    @State private var dark = 0.0
    @State private var lamp = 0.0
    /// Where the photo is, from where it rests; how far it is from there to the thumbnail (0…1); and whether it's gone.
    @State private var dx: CGFloat = 0
    @State private var dy: CGFloat = 0
    @State private var home: CGFloat = 0
    @State private var leaving = false
    @State private var dropped = false
    /// Where the photo rests, on the screen.
    @State private var restCentre = CGPoint.zero
    /// The first photo of all, and how far the light on its edge has drawn back.
    @State private var isFirst = false
    @State private var burn = 0.0
    @State private var askDelete = false
    @State private var cameUp = Date.distantPast
    /// What the caption takes, measured: it grows with the text size.
    @State private var captionHeight: CGFloat = 78

    var body: some View {
        #if DEBUG
        if DevelopTray.isAsked { DevelopTray() } else { reveal }
        #else
        reveal
        #endif
    }

    private var reveal: some View {
        GeometryReader { outer in
            let safe = outer.safeAreaInsets
            GeometryReader { geo in
                let screen = geo.frame(in: .global)
                let room = CGRect(x: 0, y: max(safe.top, Space.m), width: geo.size.width,
                                  height: geo.size.height - max(safe.top, Space.m) - safe.bottom - 100)       // 100: the bar with the shutter's place
                let rest = RevealLayout(room: room, photo: image?.size ?? CGSize(width: 2, height: 3), caption: captionHeight, turned: model.orientation.angle)
                ZStack {
                    Theme.surround.opacity(dark * (1 - pulled * 0.75))
                    Safelight().opacity(lamp * (1 - pulled))
                    caption.frame(width: rest.captionWidth).fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captionHeight = min($0, 320) }
                        .rotationEffect(rest.angle).position(rest.caption)
                        .opacity(leaving ? 0 : 1 - pulled * 2.5)
                    photo(rest)
                    VStack {
                        Spacer()
                        bar.padding(.bottom, safe.bottom)
                    }
                    .opacity(leaving ? 0 : dark)
                }
                .contentShape(Rectangle())
                .onTapGesture { leave() }
                .gesture(pull)
                .onChange(of: CGPoint(x: rest.centre.x + screen.minX, y: rest.centre.y + screen.minY), initial: true) { restCentre = $1 }
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(!leaving)                  // the shutter underneath works from the moment this starts to go
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { leave() }
        .task(id: item.id) { await develop() }
    }

    /// How far it has been pulled away, 0…1.
    private var pulled: CGFloat { leaving ? home : min(1, max(0, dy) / 340) }

    // MARK: pieces

    private func photo(_ rest: RevealLayout) -> some View {
        let thumb = model.stage.thumb
        let shrunk = 1 - 0.28 * min(1, max(0, dy) / 420)
        let w = rest.photo.width * shrunk, h = rest.photo.height * shrunk
        let size = CGSize(width: w + (thumb.width - w) * home, height: h + (thumb.height - h) * home)
        return ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .develop(progress)
                    .overlay { if isFirst, burn < 1 { LightStruck(gone: burn) } }
            }
        }
        .frame(width: max(1, size.width), height: max(1, size.height))
        .clipShape(RoundedRectangle(cornerRadius: Radius.print + (Radius.m - 2 - Radius.print) * home))
        .rotationEffect(rest.angle)
        .rotationEffect(.degrees(dropped ? 7 : 0))
        .position(x: rest.centre.x + dx, y: rest.centre.y + dy)
        .opacity(dropped || (leaving && reduceMotion) ? 0 : 1)
        .accessibilityElement()
        .accessibilityLabel(spoken)
        .accessibilityHint("Double-tap to go back to the camera")
        .accessibilityAddTraits([.isImage, .isButton])
        .accessibilityAction { leave() }
    }

    private var caption: some View {
        VStack(spacing: 6) {
            if let film = model.stock(for: item) {
                SetName(film: film, shown: named)
                Text(isFirst ? "The first photo on your roll." : film.inOneLine)
                    .font(Theme.text).foregroundStyle(Theme.soft)
                    .multilineTextAlignment(.center)
                    .opacity(named ? 1 : 0)
                    .animation(Motion.fade.delay(named && !reduceMotion ? 0.55 : 0), value: named)
            }
        }
        .padding(.top, Space.l).padding(.bottom, Space.xs)
    }

    private var bar: some View {
        RollBottomBar {
            ShareLink(item: item.url) { RoundIcon(systemName: "square.and.arrow.up", title: "Share") }
                .buttonStyle(.press(.key)).accessibilityLabel("Share")
                .opacity(named ? 1 : 0).allowsHitTesting(named)
        } center: {
            // As on the roll, the way back to the camera takes no photo. But a finger that was already on its way to the shutter when this came up meant the shutter.
            if Date().timeIntervalSince(cameUp) < Self.tooSoon { shoot() } else { leave() }
        } trailing: {
            Button { model.roll.photosID(for: item) == nil ? delete(everywhere: false) : (askDelete = true) } label: { RoundIcon(systemName: "trash", title: "Delete") }
                .buttonStyle(.press(.key)).accessibilityLabel("Delete")
                .confirmationDialog("Delete this photo?", isPresented: $askDelete, titleVisibility: .visible) {
                    Button("Delete from Caramel and Photos", role: .destructive) { delete(everywhere: true) }
                    Button("Delete from Caramel only", role: .destructive) { delete(everywhere: false) }
                }
                .opacity(named ? 1 : 0).allowsHitTesting(named)
        }
        .animation(Motion.fade, value: named)
    }

    /// Nobody can have seen the photo come up and pressed something about it in this time.
    static let tooSoon = 0.35

    private var spoken: String {
        let when = item.date.formatted(.dateTime.day().month(.wide).hour().minute())
        return "Photo on \(model.stock(for: item)?.displayName ?? "a deleted film"), \(when)"
    }

    // MARK: what happens

    private func develop() async {
        // A second photo while the first is still up starts again from the dark.
        cameUp = Date()
        image = nil; progress = 0; named = false; burn = 0; lamp = 0
        dx = 0; dy = 0; home = 0; leaving = false; dropped = false
        isFirst = FirstPhoto.isIt(item, on: model.roll)
        withAnimation(Motion.fade) { dark = 1 }
        withAnimation(.easeOut(duration: 0.5)) { lamp = 1 }
        let picture = await model.roll.thumbnail(for: item, maxPixel: 2000)
        guard !Task.isCancelled, !leaving else { return }
        guard let picture else { leave(); return }
        image = picture
        #if DEBUG
        if let still = UserDefaults.standard.string(forKey: "progress").flatMap(Double.init) {        // "-open reveal -progress 0.3": held there
            progress = still; burn = still; named = still > 0.9; lamp = 1 - Bath.ramp(still, 0.6, 1); return
        }
        #endif
        Feedback.developing()
        withAnimation(reduceMotion ? .easeOut(duration: 0.8) : Motion.develop) { progress = 1 }
        withAnimation(.easeInOut(duration: 1.5).delay(0.9)) { lamp = 0 }
        if isFirst { withAnimation(.easeInOut(duration: 1.7).delay(1.3)) { burn = 1 } }
        try? await Task.sleep(for: .seconds(1.7))
        guard !Task.isCancelled, !leaving else { return }
        named = true
        try? await Task.sleep(for: .seconds(0.9))
        guard !Task.isCancelled, !leaving else { return }
        Feedback.developed()
        if isFirst { FirstPhoto.seen() }
        UIAccessibility.post(notification: .announcement, argument: isFirst ? "\(spoken). The first photo on your roll." : spoken)
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { g in
                guard !leaving else { return }
                dx = g.translation.width * (g.translation.height > 0 ? 1 : 0.35)
                dy = g.translation.height > 0 ? g.translation.height : Motion.rubber(g.translation.height, limit: 60)
            }
            .onEnded { g in
                guard !leaving else { return }
                if g.translation.height + Motion.coast(g.velocity.height) > 130 { leave(g.velocity) } else {
                    withAnimation(Motion.glide) { dx = 0; dy = 0 }
                }
            }
    }

    /// To the thumbnail, as fast as the finger let go of it.
    private func leave(_ velocity: CGSize = .zero) {
        guard !leaving else { return }
        let id = item.id, unfinished = progress < 1 || !named
        if unfinished { Feedback.developed() }
        let thumb = model.stage.thumb
        guard !reduceMotion, thumb.width > 0, image != nil else {
            withAnimation(Motion.fade) { leaving = true; dark = 0; lamp = 0 } completion: { finish(id) }
            return
        }
        let away = CGSize(width: thumb.midX - restCentre.x, height: thumb.midY - restCentre.y)
        func spring(_ v: CGFloat, _ distance: CGFloat) -> Animation {
            .interpolatingSpring(duration: 0.40, bounce: 0.06, initialVelocity: abs(distance) > 1 ? min(30, max(-30, v / distance)) : 0)
        }
        leaving = true
        withAnimation(.easeOut(duration: 0.26)) { dark = 0; lamp = 0 }
        withAnimation(spring(velocity.width, away.width - dx)) { dx = away.width }
        withAnimation(Motion.glide) { home = 1 }
        withAnimation(spring(velocity.height, away.height - dy)) { dy = away.height } completion: {
            if !unfinished { Feedback.land() }
            finish(id)
        }
    }

    /// Unless another photo has come up in the meantime.
    private func finish(_ id: String) { if model.reveal?.id == id { done() } }

    private func delete(everywhere: Bool) {
        let photo = item
        Task {
            if everywhere, await !model.deleteEverywhere([photo]) { return }            // Photos asked, and the answer was no
            Feedback.lift()
            withAnimation(.easeIn(duration: 0.24)) { leaving = true; dropped = !reduceMotion; dy = reduceMotion ? 0 : 260; dark = 0 } completion: {
                if !everywhere { model.delete([photo]) }
                finish(photo.id)
            }
        }
    }
}

/// Where the photo and its caption go. The pair is centred in the room there is, and turned with the phone.
struct RevealLayout {
    /// The photo's size before it's turned.
    let photo: CGSize
    let centre, caption: CGPoint
    let captionWidth: CGFloat
    let angle: Angle

    init(room: CGRect, photo size: CGSize, caption height: CGFloat, turned angle: Angle) {
        let sideways = abs(sin(angle.radians)) > 0.5
        let seen = sideways ? CGSize(width: room.height, height: room.width) : room.size          // the room as whoever holds the phone sees it
        let edge = sideways ? Space.xl : Space.m
        let most = CGSize(width: max(1, seen.width - 2 * edge), height: max(1, seen.height - height - (sideways ? Space.m : 0)))
        let k = min(most.width / max(1, size.width), most.height / max(1, size.height))
        photo = CGSize(width: size.width * k, height: size.height * k)
        func point(_ down: CGFloat) -> CGPoint {
            CGPoint(x: room.midX - down * sin(angle.radians), y: room.midY + down * cos(angle.radians))
        }
        centre = point(-height / 2)
        caption = point(photo.height / 2)
        captionWidth = most.width - Space.l
        self.angle = angle
    }
}

/// The darkroom's lamp, up and out of sight.
struct Safelight: View {
    var body: some View {
        GeometryReader { g in
            RadialGradient(stops: [.init(color: Theme.safelight.opacity(0.42), location: 0), .init(color: Theme.safelight.opacity(0.20), location: 0.35),
                                   .init(color: Theme.safelight.opacity(0.06), location: 0.7), .init(color: .clear, location: 1)],
                           center: UnitPoint(x: 0.5, y: -0.12), startRadius: 0, endRadius: max(g.size.width, g.size.height) * 0.8)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The very first photo comes up with the light still on one edge of it, as the first of a roll does when the film was loaded in daylight.
/// The light draws back and is gone: the photo itself is untouched.
struct LightStruck: View {
    var gone: Double

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                spill(Color(red: 0.86, green: 0.24, blue: 0.07), width: 0.62 * w, height: 1.35 * h, down: 0.50 * h, soft: 0.085 * w)
                spill(Color(red: 0.98, green: 0.55, blue: 0.15), width: 0.44 * w, height: 0.52 * h, down: 0.14 * h, soft: 0.065 * w)
                spill(Color(red: 0.98, green: 0.52, blue: 0.13), width: 0.34 * w, height: 0.60 * h, down: 0.74 * h, soft: 0.065 * w)
                spill(Color(red: 1.00, green: 0.86, blue: 0.56), width: 0.20 * w, height: 1.10 * h, down: 0.44 * h, soft: 0.050 * w)
            }
            .offset(x: -0.5 * w * gone)
            .opacity(1 - gone * gone)
        }
        .clipped()
        .blendMode(.screen)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func spill(_ colour: Color, width: CGFloat, height: CGFloat, down: CGFloat, soft: CGFloat) -> some View {
        Ellipse().fill(colour).frame(width: width, height: height).blur(radius: soft).position(x: 0, y: down)
    }
}

/// The very first photo gets a little extra, once.
enum FirstPhoto {
    private static let key = "firstPhotoSeen"
    static func isIt(_ item: RollItem, on roll: RollStore) -> Bool {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "first") != nil { return true }             // "-open reveal -first 1"
        #endif
        return roll.items.count == 1 && roll.items.first?.id == item.id && !UserDefaults.standard.bool(forKey: key)
    }
    static func seen() { UserDefaults.standard.set(true, forKey: key) }
}

extension FilmStock {
    /// What it's like, in a few words: its first sentence, or the start of it if that's a long one.
    var inOneLine: String {
        let sentence = blurb.components(separatedBy: ". ")[0]
        let start = sentence.count > 44 ? String(sentence.prefix { $0 != "," && $0 != ":" }) : sentence
        return start.hasSuffix(".") ? start : start + "."
    }
}

/// On the camera, after a photo is deleted straight from here: the way to get it back.
struct JustDeleted: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Both are read every time, and there's always something here to watch from: otherwise it can miss the reveal going.
        let deleted = model.reveal == nil ? model.justDeleted : nil
        ZStack(alignment: .top) {
            Color.clear.frame(height: 1).allowsHitTesting(false).accessibilityHidden(true)
            if let deleted {
                Toast(text: RollWords.deleted(deleted.bases.count), button: "Undo", hint: "Undo delete") {
                    Feedback.land()
                    model.undoDelete()
                }
            }
        }
        .padding(.top, model.notice == nil ? 102 : 158).padding(.horizontal, Space.l)      // where the camera's own messages come down
        .animation(Motion.glide, value: deleted)
        .animation(Motion.glide, value: model.notice == nil)
    }
}

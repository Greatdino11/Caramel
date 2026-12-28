import ImageIO
import SwiftUI

/// What a photo can be shared as. The border goes round a copy: the photo on the roll stays as it is.
enum ShareStyle: String, CaseIterable, Identifiable {
    case photo, white, black, film, post, story
    var id: Self { self }

    var name: String {
        switch self {
        case .photo: "Photo"
        case .white: "White"
        case .black: "Black"
        case .film: "35mm"
        case .post: "Post"
        case .story: "Story"
        }
    }
    var spoken: String {
        switch self {
        case .photo: "The photo as it is"
        case .white, .black: "\(name) border"
        case .film: "35 mm film border"
        case .post: "Instagram post, 4 to 5"
        case .story: "Instagram story, 9 to 16"
        }
    }
    var border: FrameStyle {
        switch self {
        case .white: .white
        case .black: .black
        case .film: .film
        default: .none
        }
    }
    var social: SocialPrint.Format? { self == .post ? .post : self == .story ? .story : nil }

    /// One that has a border already doesn't get a second. The borders carry the film's name, so they need the film.
    static func choices(border: FrameStyle, hasFilm: Bool) -> [ShareStyle] {
        allCases.filter { $0.border == .none || (border == .none && hasFilm) }
    }
}

/// A photo, ready to be made into any of them. `border`: what's round it already.
struct SharedPhoto {
    let url: URL, base: String
    let film: FilmStock?
    let border: FrameStyle, date: Date

    /// `print`: the photo itself, or a small one of it for a picture on screen.
    func picture(_ style: ShareStyle, of print: CGImage) -> CGImage? {
        if let format = style.social { return SocialPrint.image(print, format: format, border: border, stock: film?.displayName ?? "").cgImage }
        guard style.border != .none else { return print }
        guard let film else { return nil }
        var o = DevelopOptions()
        o.frame = style.border; o.date = date           // the date also decides where the scratches on the film are
        return Finisher.finish(print, stock: film, options: o)
    }

    /// The file to share. As it is, that's the print itself.
    func file(_ style: ShareStyle) throws -> URL {
        guard style != .photo else { return url }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let print = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let made = picture(style, of: print) else { throw DarkroomError.encode }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("Caramel \(style.name) \(base).jpg")
        try JPEGEncoder.encode(made, metadata: JPEGEncoder.metadata(of: url)).write(to: out, options: .atomic)
        return out
    }
}

/// Before the system's share sheet: the photo as it is, in a border, or laid out for Instagram.
struct SharePhotoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: RollItem
    /// What came of saving it, for the photo's own page to say.
    let saved: (_ said: String, _ ok: Bool) -> Void

    private struct Ready: Identifiable { let id = UUID(); let url: URL }
    @State private var style = ShareStyle.photo
    @State private var pictures: [ShareStyle: UIImage] = [:]
    @State private var busy = false
    @State private var failed = false
    @State private var ready: Ready?

    var body: some View {
        let recipe = model.roll.recipe(for: item)
        let photo = SharedPhoto(url: item.url, base: item.base, film: model.stock(for: item), border: recipe.frame, date: recipe.date)
        VStack(spacing: Space.l) {
            ZStack {
                if let picture = pictures[style] ?? pictures[.photo] {
                    Image(uiImage: picture).resizable().scaledToFit()
                        // A black border would run into the sheet.
                        .overlay { Rectangle().strokeBorder(Theme.cream.opacity(0.14), lineWidth: 0.5) }
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
                        .id(pictures[style] == nil ? .photo : style)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Motion.fade, value: style)
            .animation(Motion.fade, value: pictures.count)
            .accessibilityElement()
            .accessibilityLabel(style.spoken)
            .accessibilityAddTraits(.isImage)
            HStack(spacing: 6) {
                ForEach(ShareStyle.choices(border: photo.border, hasFilm: photo.film != nil)) { s in
                    PictureChip(title: s.name, on: s == style) { style = s; failed = false } picture: {
                        if let format = s.social { SocialPicture(tall: format.size.height / format.size.width) } else { BorderPicture(border: s.border) }
                    }
                    .accessibilityLabel(s.spoken)
                }
            }
            .frame(height: 66)
            VStack(spacing: Space.xs) {
                if failed {
                    Text("Couldn't prepare the picture. The photo itself is fine.").font(Theme.note).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                }
                PrimaryButton("Share", busy: busy) { share(photo) }
                if model.roll.photosID(for: item) == nil, style == .photo {
                    Button(action: save) { Text("Save to Photos").font(Theme.button).foregroundStyle(Theme.label).frame(maxWidth: .infinity).fingertip() }
                        .buttonStyle(.press)
                }
            }
        }
        .deckType()
        .padding(.horizontal, Space.edge).padding(.top, Space.xxl).padding(.bottom, Space.s)
        .presentationDetents([.fraction(0.78)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.body)                 // not glass: the photo is judged on it
        .presentationCornerRadius(Radius.sheet)
        .preferredColorScheme(.dark)
        .task(id: item) {
            guard let small = await model.roll.thumbnail(for: item, maxPixel: 1000) else { return }
            pictures[.photo] = small
            guard let print = small.cgImage else { return }
            for s in ShareStyle.choices(border: photo.border, hasFilm: photo.film != nil) where s != .photo {
                guard !Task.isCancelled else { return }
                let made = await Task.detached(priority: .userInitiated) { photo.picture(s, of: print) }.value
                if let made { pictures[s] = UIImage(cgImage: made) }
            }
        }
        .sheet(item: $ready) { one in
            ShareSheet(items: [one.url]) { if $0 { dismiss() } }.presentationDetents([.medium, .large])
        }
        #if DEBUG
        .task { if let s = UserDefaults.standard.string(forKey: "share").flatMap(ShareStyle.init) { style = s } }       // "-share white"
        #endif
    }

    private func share(_ photo: SharedPhoto) {
        Feedback.selection()
        busy = true; failed = false
        let style = style
        Task {
            let url = await Task.detached(priority: .userInitiated) { try? photo.file(style) }.value
            busy = false
            if let url { ready = Ready(url: url) } else { failed = true; Feedback.refused() }
        }
    }

    private func save() {
        let item = item, model = model, saved = saved
        dismiss()
        Task {
            do { saved(try await model.saveToPhotos(item), true) } catch { saved(error.localizedDescription, false) }
        }
    }
}

/// A photo on a card as tall as Instagram's.
private struct SocialPicture: View {
    let tall: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let h = size.height, w = h / tall, card = CGRect(x: (size.width - w) / 2, y: 0, width: w, height: h)
            ctx.fill(Path(roundedRect: card, cornerRadius: 1.5), with: .color(Color(white: 0.96)))
            let photo = CGRect(x: card.minX + 2, y: card.midY - w * 0.56, width: w - 4, height: w * 0.98)
            ctx.fill(Path(photo), with: .linearGradient(Gradient(colors: [Color(red: 0.45, green: 0.60, blue: 0.72), Color(red: 0.80, green: 0.76, blue: 0.66)]),
                                                        startPoint: CGPoint(x: 0, y: photo.minY), endPoint: CGPoint(x: 0, y: photo.maxY)))
        }
    }
}

/// The system share sheet (Instagram, AirDrop, Messages…) for files made on the spot.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    /// Whether it was shared, or just closed.
    var done: (Bool) -> Void = { _ in }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, shared, _, _ in done(shared) }
        return sheet
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

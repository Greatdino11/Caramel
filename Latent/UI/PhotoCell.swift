import SwiftUI
import UIKit

/// One photo on the roll.
final class PhotoCell: UICollectionViewCell {
    private let photo = UIImageView()
    private let ring = UIImageView()
    private var coming: UIView?                 // the print coming up, while it does
    private var loading: Task<Void, Never>?
    private var shown: (item: RollItem, maxPixel: Int)?
    private var mark: Bool?

    var name: () -> String = { "Photo" }
    var tapped: () -> Void = {}
    var actions: () -> [(String, () -> Void)] = { [] }
    /// The photo is elsewhere: open, or in the air.
    var away = false { didSet { photo.isHidden = away; ring.isHidden = away || mark == nil } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(Theme.panel)
        contentView.clipsToBounds = true
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerCurve = .continuous
        ring.layer.shadowOpacity = 0.35; ring.layer.shadowRadius = 2; ring.layer.shadowOffset = .zero
        contentView.addSubview(photo)
        contentView.addSubview(ring)
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // By its middle: it may be drawn smaller than it is.
        photo.bounds.size = contentView.bounds.size
        photo.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        coming?.frame = contentView.bounds
        let r: CGFloat = min(26, contentView.bounds.width * 0.3)
        ring.frame = CGRect(x: contentView.bounds.maxX - r - 5, y: contentView.bounds.maxY - r - 5, width: r, height: r)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel(); loading = nil
        shown = nil
        photo.image = nil
        photo.layer.removeAllAnimations()
        coming?.removeFromSuperview(); coming = nil
    }

    func show(_ item: RollItem, from pictures: PrintPictures, maxPixel: Int) {
        if let shown, shown.item == item, shown.maxPixel == maxPixel, photo.image != nil { return }
        let same = shown?.item == item && photo.image != nil
        shown = (item, maxPixel)
        loading?.cancel(); loading = nil
        if let ready = pictures.now(item, maxPixel) { photo.image = ready; return }
        // Any size that's at hand, until the right one is.
        if !same, let near = [PrintPictures.grid, 400, 1000].lazy.compactMap({ pictures.now(item, $0) }).first { photo.image = near }
        loading = Task { [weak self] in
            guard let image = await pictures.picture(item, maxPixel), let self, !Task.isCancelled, self.shown?.item == item else { return }
            if self.photo.image == nil, self.window != nil {
                let soft = CATransition()
                soft.type = .fade; soft.duration = 0.18
                self.photo.layer.add(soft, forKey: "soft")
            }
            self.photo.image = image
        }
    }

    // MARK: choosing

    private static let off = UIImage(systemName: "circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        .applying(UIImage.SymbolConfiguration(paletteColors: [UIColor(Theme.cream)])))
    private static let on = UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
        .applying(UIImage.SymbolConfiguration(paletteColors: [UIColor(Theme.cocoa), UIColor(Theme.caramel)])))

    /// Nil: nothing's being chosen.
    func set(mark new: Bool?, animated: Bool) {
        guard new != mark || !animated else { return }
        let picked = new == true && mark == false
        mark = new
        ring.image = new == true ? Self.on : Self.off
        ring.isHidden = new == nil || away
        rest(animated)
        // The tick is stamped on it: from above, and hard.
        if picked, animated, window != nil, !Motion.isReduced {
            ring.transform = CGAffineTransform(scaleX: 1.9, y: 1.9); ring.alpha = 0
            UIView.animate(withDuration: 0.11, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseIn]) { self.ring.transform = .identity; self.ring.alpha = 1 }
        }
    }

    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { rest(true) } } }

    /// It goes back a little under the finger, stiff as a print is, and a chosen one stays further back.
    private func rest(_ animated: Bool) {
        let scale: CGFloat = (mark == true ? 0.84 : 1) * (isHighlighted ? 0.96 : 1)
        let set = {
            self.photo.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.photo.layer.cornerRadius = self.mark == true ? Radius.s : 0
            self.photo.alpha = self.isHighlighted ? 0.85 : 1
        }
        guard animated, window != nil, !Motion.isReduced else { set(); return }
        UIView.animate(springDuration: isHighlighted ? 0.12 : 0.24, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: set)
    }

    /// It has just been developed: it comes up here as it would in the tray.
    func develop() {
        guard let image = photo.image, !Motion.isReduced else { return }
        let view = UIHostingConfiguration { PrintComingUp(image: image) }.margins(.all, 0).makeContentView()
        view.frame = contentView.bounds
        view.isUserInteractionEnabled = false
        contentView.insertSubview(view, aboveSubview: photo)
        coming = view
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self, weak view] in
            view?.removeFromSuperview()
            if self?.coming === view { self?.coming = nil }
        }
    }

    // MARK: VoiceOver

    override var accessibilityLabel: String? { get { name() } set {} }
    override var accessibilityTraits: UIAccessibilityTraits {
        get { mark == true ? [.button, .image, .selected] : [.button, .image] }
        set {}
    }
    override var accessibilityHint: String? { get { mark == nil ? "Opens it" : mark == true ? "Lets it go" : "Chooses it" } set {} }
    override func accessibilityActivate() -> Bool { tapped(); return true }
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { actions().map { title, act in UIAccessibilityCustomAction(name: title) { _ in act(); return true } } }
        set {}
    }
}

private struct PrintComingUp: View {
    let image: UIImage
    @State private var progress = 0.0

    var body: some View {
        Color.black
            .overlay { Image(uiImage: image).resizable().scaledToFill().develop(progress) }
            .clipped()
            .onAppear { withAnimation(Motion.develop) { progress = 1 } }
    }
}

/// The newest photo's place while it's still in the tray, under the safelight.
struct DevelopingCell: View {
    let count: Int
    @State private var glowing = false

    var body: some View {
        Theme.panel
            .overlay {
                RadialGradient(colors: [Theme.safelight, Theme.safelight.opacity(0.35), .clear], center: .init(x: 0.5, y: 0.42), startRadius: 0, endRadius: 90)
                    .opacity(glowing ? 0.95 : 0.55)
            }
            .overlay {
                VStack(spacing: Space.xs) {
                    if count > 1 { Text("\(count)").font(Theme.title).foregroundStyle(Theme.label) }
                    Text("Developing").font(Theme.small).foregroundStyle(Theme.label).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(Space.s)
            }
            .clipped()
            .onAppear {
                guard !Motion.isReduced else { return }
                withAnimation(.easeInOut(duration: 1.3).repeatForever()) { glowing = true }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count > 1 ? "\(count) photos developing" : "Photo developing")
    }
}

/// A day on the roll, and how many photos it has. While choosing, all of them can be chosen at once.
struct DayHeader: View {
    @Environment(AppModel.self) private var model
    let day: RollDay
    let choice: RollChoice
    let isPinched: () -> Bool

    var body: some View {
        let given = model.prefs.dayNames[day.key]          // from when days could be named
        let ids = day.items.map(\.id), all = !ids.isEmpty && choice.ids.isSuperset(of: ids)
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(given ?? day.said()).font(Theme.heading).foregroundStyle(Theme.label).layoutPriority(1)
            Text(day.items.isEmpty ? "Developing" : "\(day.items.count)").font(Theme.value).foregroundStyle(Theme.soft)
                .contentTransition(.numericText(value: Double(day.items.count)))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((given.map { $0 + ", " } ?? "") + (day.items.first?.date.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? day.title) + ", " + RollWords.photos(day.items.count))
        .accessibilityAddTraits(.isHeader)
        .overlay(alignment: .trailing) {
            if choice.on, !ids.isEmpty {
                Button {
                    guard !isPinched() else { return }
                    Feedback.selection()
                    if all { choice.ids.subtract(ids) } else { choice.ids.formUnion(ids) }
                } label: {
                    // The ticks its photos have. In words it was the same button as the one for the whole roll.
                    Image(systemName: all ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(all ? Theme.caramel : Theme.soft).contentTransition(.symbolEffect(.replace)).padding(.horizontal, Space.s).fingertip()
                }
                .buttonStyle(.press)
                .accessibilityLabel(all ? "Choose none of this day" : "Choose all of this day")
            }
        }
        .padding(.leading, Space.edge).padding(.trailing, Space.s)
        .frame(maxHeight: .infinity)
    }
}

enum RollWords {
    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }
    static func deleted(_ n: Int) -> String { n == 1 ? "Photo deleted" : "\(n) photos deleted" }
}

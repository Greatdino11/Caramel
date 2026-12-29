import SwiftUI
import UIKit

/// The roll's photos. UIKit's collection view, because only it can scroll hundreds of them at 120 pictures a second, be pinched, and be slid across.
struct PhotoGrid: UIViewRepresentable {
    @Environment(AppModel.self) private var model
    let days: [RollDay]
    /// Goes up when `days` changes, so that they needn't be compared.
    let revision: Int
    let columns: Int
    let choice: RollChoice
    /// Read here, so that a change to them arrives.
    let selecting: Bool, chosen: Set<String>
    let viewing: String?
    /// How much is covered at the top and the bottom by what floats there. The photos pass under it.
    let top: CGFloat, covered: CGFloat
    let act: PhotoGridView.Actions

    func makeUIView(context: Context) -> PhotoGridView { PhotoGridView(model: model, choice: choice) }

    func updateUIView(_ v: PhotoGridView, context: Context) {
        v.act = act
        v.show(days, revision: revision, columns: columns, selecting: selecting, chosen: chosen, viewing: viewing, top: top, covered: covered)
    }
}

/// What's being chosen on the roll.
@Observable
final class RollChoice {
    var on = false
    var ids: Set<String> = []
}

final class PhotoGridView: UIView {
    struct Actions {
        var open: (String) -> Void = { _ in }
        var choose: (Set<String>) -> Void = { _ in }
        /// A photo was held: choosing starts with it.
        var start: (String) -> Void = { _ in }
        var delete: (String) -> Void = { _ in }
        var resize: (Int) -> Void = { _ in }
    }
    var act = Actions()

    private let model: AppModel, choice: RollChoice
    private let layout = RollLayout()
    private let grid: UICollectionView
    private var source: UICollectionViewDiffableDataSource<String, String>!
    private let handle = ScrubHandle()
    /// Between the photos and the day that stays at the top: the photos go into the shade under it.
    private let shade = TopShade()

    private var days: [RollDay] = []
    private var items: [String: RollItem] = [:]
    private var ids: [String] = []                  // in order
    private var revision = -1
    private var selecting = false
    private var chosen: Set<String> = []

    /// The photo open on top, and the one that was tapped to open it: the viewer may have gone on from there.
    private var viewing: String?, opened: String?
    /// Photos in the air: their places are empty.
    private var away: Set<String> = []
    /// A photo that has just landed comes up in its place.
    private var fresh: String?
    /// The newest photo that was told to have been seen here.
    private var noted: String?
    /// Pictures being read ahead of the scrolling.
    private var coming: [String: Task<Void, Never>] = [:]

    init(model: AppModel, choice: RollChoice) {
        self.model = model; self.choice = choice
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        clipsToBounds = true
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.showsVerticalScrollIndicator = false
        grid.alwaysBounceVertical = true
        grid.delegate = self
        grid.prefetchDataSource = self
        shade.layer.zPosition = 5
        grid.addSubview(shade)
        addSubview(grid)
        addSubview(handle)
        handle.moved = { [weak self] in self?.scrub(to: $0) }
        handle.stepped = { [weak self] in self?.scrub(days: $0) }
        makeSource()
        addGestures()
        setHeader()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (v: PhotoGridView, _: UITraitCollection) in v.setHeader() }
        model.stage.grid = self
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if grid.bounds.width == bounds.width, grid.bounds.height != bounds.height {
            // The tray came or went. Left alone, the roll would move by half its height to keep its middle.
            let y = grid.contentOffset.y
            grid.frame = bounds
            if grid.contentOffset.y != y { grid.contentOffset.y = clamp(y) }
        } else { grid.frame = bounds }
        placeShade()
        placeHandle()
    }

    /// Room for a day's name, at the text size that's set.
    private func setHeader() {
        func line(_ style: UIFont.TextStyle) -> CGFloat { UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection).lineHeight }
        layout.header = max(48, (line(.subheadline) + 28).rounded(.up))
        layout.invalidateLayout()
        setNeedsLayout()
    }

    /// The first photo's day is at rest this far down.
    private var top: CGFloat { grid.contentInset.top }
    /// At rest it ends above the first photos; once they pass under it, a little lower, so that all of the day's name is on it.
    private func placeShade() {
        let y = grid.contentOffset.y
        shade.frame = CGRect(x: 0, y: y, width: bounds.width, height: top + layout.header + min(12, max(0, y + top)))
    }

    // MARK: what's on it

    private func makeSource() {
        let photo = UICollectionView.CellRegistration<PhotoCell, String> { [weak self] cell, _, id in self?.fill(cell, id) }
        let tray = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { DevelopingCell(count: self?.days.first { $0.developing > 0 }?.developing ?? 1) }.margins(.all, 0)
        }
        source = .init(collectionView: grid) { grid, path, id in
            id == RollView.developingID ? grid.dequeueConfiguredReusableCell(using: tray, for: path, item: id)
                : grid.dequeueConfiguredReusableCell(using: photo, for: path, item: id)
        }
        let name = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, path in
            self?.fill(header: cell, path.section)
        }
        source.supplementaryViewProvider = { grid, _, path in grid.dequeueConfiguredReusableSupplementary(using: name, for: path) }
    }

    private func fill(header cell: UICollectionViewCell, _ section: Int) {
        guard days.indices.contains(section) else { return }
        cell.layer.zPosition = 10                       // over the shade
        let day = days[section]
        cell.contentConfiguration = UIHostingConfiguration {
            DayHeader(day: day, choice: choice, isPinched: { [weak self] in self?.isPinched ?? false })
                .environment(model)
        }.margins(.all, 0)
    }

    private func fill(_ cell: PhotoCell, _ id: String) {
        guard let item = items[id] else { return }
        cell.show(item, from: model.roll.pictures, maxPixel: maxPixel)
        cell.set(mark: selecting ? chosen.contains(id) : nil, animated: false)
        cell.away = isAway(id)
        cell.name = { [weak self] in self?.name(of: item) ?? "Photo" }
        cell.tapped = { [weak self] in self?.tapped(id) }
        cell.actions = { [weak self] in
            guard let self, !self.selecting else { return [] }
            return [("Select", { [weak self] in self?.act.start(id) }), ("Delete", { [weak self] in self?.act.delete(id) })]
        }
        if fresh == id { fresh = nil; cell.develop() }
    }

    private func name(of item: RollItem) -> String {
        let film = model.stock(for: item)?.displayName
        return "Photo" + (film.map { " on \($0)" } ?? "") + ", " + item.date.formatted(.dateTime.day().month(.wide)) + ", " + item.date.formatted(date: .omitted, time: .shortened)
    }

    /// Enough for the short side of a photo to fill its place on this screen.
    private var maxPixel: Int {
        let need = layout.geometry.side * max(1, traitCollection.displayScale) * 1.5
        return need <= 400 ? 400 : need <= 680 ? PrintPictures.grid : 1000
    }

    func show(_ days: [RollDay], revision: Int, columns: Int, selecting: Bool, chosen: Set<String>, viewing: String?, top: CGFloat = 0, covered: CGFloat) {
        if columns != layout.columns, step == nil { resize(to: columns) }
        if self.top != top {
            let scrolled = grid.contentOffset.y + self.top
            grid.contentInset.top = top
            grid.contentOffset.y = scrolled - top
            layout.invalidateLayout()
            setNeedsLayout()
        }
        if grid.contentInset.bottom != covered {
            UIView.animate(springDuration: 0.28, bounce: 0) {
                self.grid.contentInset.bottom = covered
                self.layout.invalidateLayout()
                self.grid.layoutIfNeeded()
            }
            setNeedsLayout()
        }
        let was = (self.viewing, self.selecting, self.chosen)
        (self.viewing, self.selecting, self.chosen) = (viewing, selecting, chosen)
        slide.isEnabled = selecting
        if revision != self.revision { self.revision = revision; put(days) }
        if was.1 != selecting || was.2 != chosen {
            each { cell, id in cell.set(mark: selecting ? chosen.contains(id) : nil, animated: true) }
        }
        if was.0 != viewing {
            if was.0 == nil { opened = viewing }
            // One that has left the roll may still be in the grid for a moment: there's nothing to go to.
            if viewing == nil, let last = was.0, last == RollView.developingID || model.roll.item(id: last) != nil { bring(last) }
            // One that doesn't fly up (Reduce Motion) is faded over: its place is only emptied once that's done, or there'd be a hole first.
            let late = viewing.flatMap { away.contains($0) ? nil : $0 }
            each { cell, id in if id != late { cell.away = isAway(id) } }
            if late != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.each { cell, id in cell.away = self?.isAway(id) == true } } }
        }
        noteSeen()
    }

    /// The newest photo has been seen, if its place is on the screen with nothing over it.
    private func noteSeen() {
        guard window != nil, viewing == nil, let newest = model.lastDeveloped?.id, items[newest] != nil, newest != noted,
              let path = source.indexPath(for: newest), let place = grid.layoutAttributesForItem(at: path)?.frame,
              place.intersects(grid.bounds.inset(by: grid.contentInset)) else { return }
        noted = newest
        Task { model.sawInRoll(newest) }                // not in the middle of SwiftUI's update
    }

    private func each(_ change: (PhotoCell, String) -> Void) {
        for path in grid.indexPathsForVisibleItems {
            if let cell = grid.cellForItem(at: path) as? PhotoCell, let id = source.itemIdentifier(for: path) { change(cell, id) }
        }
    }

    private func put(_ new: [RollDay]) {
        endSlide()
        if let step { endStep(done: step.progress > 0.5, later: true) }
        let first = ids.isEmpty, before = items, last = Set(ids)
        days = new
        items = Dictionary(new.flatMap { $0.items.map { ($0.id, $0) } }) { a, _ in a }
        ids = new.flatMap(\.ids)

        var next = NSDiffableDataSourceSnapshot<String, String>()
        next.appendSections(new.map(\.key))
        for day in new { next.appendItems(day.ids, toSection: day.key) }
        next.reconfigureItems(ids.filter { id in last.contains(id) && (id == RollView.developingID || before[id] != items[id]) })

        let seen = window != nil && viewing == nil && !first
        if seen, let newest = model.lastDeveloped?.id, items[newest] != nil, !last.contains(newest) { fresh = newest }

        // Scrolled down the roll, what you're looking at stays put when photos come or go above it.
        let start = grid.contentOffset.y + top + layout.header
        let anchor: (id: String, y: CGFloat)? = grid.contentOffset.y + top > 1 ? grid.indexPathsForVisibleItems.sorted()
            .compactMap { path in
                guard path.section < layout.geometry.counts.count, let id = source.itemIdentifier(for: path), items[id] != nil else { return nil }
                let f = layout.geometry.frame(day: path.section, index: path.item)
                return f.maxY > start ? (id, f.minY - grid.contentOffset.y) : nil
            }.first : nil
        let place = { [weak self] () -> CGFloat? in
            guard let self, let anchor, let path = self.source.indexPath(for: anchor.id), path.section < self.layout.geometry.counts.count else { return nil }
            return self.clamp(self.layout.geometry.frame(day: path.section, index: path.item).minY - anchor.y)
        }
        layout.keep = place
        source.apply(next, animatingDifferences: seen) { [weak self] in self?.layout.keep = nil }
        if !seen, !first {
            grid.layoutIfNeeded()
            if let y = place(), abs(y - grid.contentOffset.y) > 0.5 { grid.contentOffset.y = y }
            layout.keep = nil
        }
        for path in grid.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            if let cell = grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? UICollectionViewCell { fill(header: cell, path.section) }
        }
        placeHandle()
    }

    private func clamp(_ y: CGFloat) -> CGFloat {
        min(max(-top, y), max(-top, layout.geometry.height + grid.contentInset.bottom - grid.bounds.height))
    }

    // MARK: photos leaving and coming back

    private func isAway(_ id: String) -> Bool { id == viewing || away.contains(id) }

    /// Empties a photo's place while it's in the air, and fills it when it's back. `PhotoStage` sees to it.
    func set(_ id: String, away gone: Bool) {
        if gone { away.insert(id) } else { away.remove(id) }
        each { cell, other in if other == id { cell.away = isAway(id) } }
    }

    /// Where a photo is on the screen; nil if it's out of sight.
    func place(of id: String) -> CGRect? {
        guard let path = source.indexPath(for: id), window != nil else { return nil }
        grid.layoutIfNeeded()
        let f = layout.geometry.frame(day: path.section, index: path.item)
        return f.intersects(grid.bounds) ? grid.convert(f, to: nil) : nil
    }

    var scrolled: CGFloat { grid.contentOffset.y }

    var inSight: [String: CGRect] {
        var all: [String: CGRect] = [:]
        for path in grid.indexPathsForVisibleItems { if let id = source.itemIdentifier(for: path) { all[id] = place(of: id) } }
        return all
    }

    /// Makes sure a photo that's coming back has somewhere to go. The roll is where it was if that shows it, and only moves for one swiped to out of sight.
    @discardableResult
    func bring(_ id: String) -> CGRect? {
        guard let path = source.indexPath(for: id) else { return nil }
        grid.layoutIfNeeded()
        let f = layout.geometry.frame(day: path.section, index: path.item)
        let covered = top + layout.header, start = grid.contentOffset.y + covered, end = grid.contentOffset.y + grid.bounds.height, bottom = end - grid.contentInset.bottom
        if f.minY < start - 1 || f.maxY > bottom + 1 {
            // One that was opened from under the buttons can go back there.
            if f.maxY <= start || f.minY >= (id == opened ? end : bottom) {
                grid.contentOffset.y = clamp(f.midY - covered - (bottom - start) / 2)
            } else if id != opened {
                grid.contentOffset.y = clamp(f.minY < start ? f.minY - covered - RollGeometry.gap : f.maxY - (bottom - grid.contentOffset.y))
            }
            grid.layoutIfNeeded()
        }
        return place(of: id)
    }

    /// Back to the newest photo.
    func toTop() { grid.setContentOffset(CGPoint(x: 0, y: -top), animated: !Motion.isReduced) }

    // MARK: fingers

    private let slide = UIPanGestureRecognizer()
    private var sliding: SlideChoice?, slideAt = CGPoint.zero
    private var link: CADisplayLink?

    private func addGestures() {
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = 0.35
        grid.addGestureRecognizer(hold)
        slide.addTarget(self, action: #selector(slid))
        slide.maximumNumberOfTouches = 1
        slide.delegate = self
        slide.isEnabled = false
        grid.addGestureRecognizer(slide)
        grid.panGestureRecognizer.require(toFail: slide)
        pinch.addTarget(self, action: #selector(pinched))
        pinch.delegate = self
        grid.addGestureRecognizer(pinch)
    }

    private func tapped(_ id: String) {
        guard selecting else { act.open(id); return }
        guard id != RollView.developingID else { Feedback.refused(); return }
        Feedback.selection()
        act.choose(chosen.symmetricDifference([id]))
    }

    /// Hold a photo to start choosing; keep the finger down and slide to take in more.
    @objc private func held(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard let path = grid.indexPathForItem(at: g.location(in: grid)), let id = source.itemIdentifier(for: path), id != RollView.developingID,
                  let start = ids.firstIndex(of: id) else { return }
            Feedback.lift()
            if selecting { beginSlide(start, at: g.location(in: self)) } else {
                sliding = SlideChoice(start: start, ids: ids, chosen: [])
                slideAt = g.location(in: self)
                act.start(id)
                runLink()
            }
        case .changed: slideAt = g.location(in: self); slideOn()
        default: endSlide()
        }
    }

    @objc private func slid(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            let p = g.location(in: grid), t = g.translation(in: grid)
            guard let path = layout.geometry.nearest(to: CGPoint(x: p.x - t.x, y: p.y - t.y)), let id = source.itemIdentifier(for: path),
                  let start = ids.firstIndex(of: id) else { return }
            beginSlide(start, at: g.location(in: self))
        case .changed: slideAt = g.location(in: self); slideOn()
        default: endSlide()
        }
    }

    private func beginSlide(_ start: Int, at p: CGPoint) {
        sliding = SlideChoice(start: start, ids: ids, chosen: chosen)
        slideAt = p
        slideOn()
        runLink()
    }

    private func slideOn() {
        guard let sliding, let path = layout.geometry.nearest(to: convert(slideAt, to: grid)), let id = source.itemIdentifier(for: path),
              let end = ids.firstIndex(of: id) else { return }
        let now = sliding.chosen(to: end, ids: ids)
        guard now != chosen else { return }
        Feedback.selection()
        act.choose(now)
    }

    private func endSlide() {
        sliding = nil
        if step?.landing == nil { link?.invalidate(); link = nil }
    }

    private func runLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        if sliding != nil {
            // Near the top or bottom the roll moves along, faster towards the edge.
            let edge: CGFloat = 90, low = bounds.height - grid.contentInset.bottom
            let push = slideAt.y < top + edge ? (slideAt.y - top - edge) / edge : slideAt.y > low - edge ? (slideAt.y - low + edge) / edge : 0
            if push != 0 {
                let y = clamp(grid.contentOffset.y + max(-1.4, min(1.4, push)) * 900 * CGFloat(l.targetTimestamp - l.timestamp))
                if y != grid.contentOffset.y { grid.contentOffset.y = y; slideOn() }
            }
        }
        settleStep()
        if sliding == nil, step?.landing == nil { l.invalidate(); link = nil }
    }

    // MARK: larger and smaller

    /// Between one number of photos across and the next: a picture of the roll as it was, growing or shrinking under the fingers, and the new one coming
    /// through on top of it, both about the photo that's held.
    private struct Step {
        let from: Int, to: Int
        /// How much larger a photo is when it's done.
        let ratio: CGFloat
        let old: UIView, oldOffset: CGFloat
        /// The held photo's middle on the screen before and after.
        let start: CGPoint, end: CGPoint
        var progress: CGFloat = 0
        /// Let go: settling from here.
        var landing: (from: CGFloat, to: CGFloat, speed: CGFloat, began: CFTimeInterval)?
    }
    private var step: Step?
    private var pinchBase: CGFloat = 1

    private func resize(to columns: Int) {
        guard window != nil, !ids.isEmpty, viewing == nil, bounds.height > 0 else {
            layout.columns = columns
            layout.invalidateLayout()
            refill()
            return
        }
        // By button there's no finger to say which photo stays: the newest when it's in sight, or the middle one, and the same one until the roll is scrolled.
        if steady == nil || source.indexPath(for: steady ?? "") == nil {
            grid.layoutIfNeeded()
            steady = grid.contentOffset.y + top < 1 ? ids.first
                : layout.geometry.nearest(to: CGPoint(x: bounds.midX, y: grid.contentOffset.y + bounds.midY)).flatMap(source.itemIdentifier)
        }
        guard beginStep(to: columns, at: steady.flatMap(source.indexPath)) else { return }
        guard !Motion.isReduced else {
            UIView.transition(with: grid, duration: 0.2, options: .transitionCrossDissolve) { self.endStep(done: true) }
            return
        }
        land(at: 1, speed: 0)
    }

    /// The photo that stays in place when the size is changed by button.
    private var steady: String?

    private func beginStep(to columns: Int, at path: IndexPath?) -> Bool {
        grid.layoutIfNeeded()
        guard step == nil, let path, let old = grid.snapshotView(afterScreenUpdates: false) else { return false }
        let from = layout.columns, side = layout.geometry.side, offset = grid.contentOffset.y
        let a = layout.geometry.frame(day: path.section, index: path.item)
        layout.columns = columns
        layout.invalidateLayout()
        layout.prepare()
        let b = layout.geometry.frame(day: path.section, index: path.item)
        let y = clamp(b.midY - (a.midY - offset))
        step = Step(from: from, to: columns, ratio: layout.geometry.side / side, old: old, oldOffset: offset,
                    start: CGPoint(x: a.midX, y: a.midY - offset), end: CGPoint(x: b.midX, y: b.midY - y))
        heldAt = CGPoint(x: b.midX, y: b.midY)
        grid.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        old.layer.zPosition = -1
        grid.insertSubview(old, at: 0)
        draw()
        grid.layoutIfNeeded()
        refill()
        return true
    }
    private var heldAt = CGPoint.zero

    private func draw() {
        guard let step else { return }
        let p = step.progress, y = grid.contentOffset.y, scale = pow(step.ratio, p)
        let at = CGPoint(x: step.start.x + (step.end.x - step.start.x) * p, y: step.start.y + (step.end.y - step.start.y) * p)
        layout.zoom = .init(scale: scale / step.ratio, held: heldAt, shown: CGPoint(x: at.x, y: at.y + y), alpha: min(1, max(0, (p - 0.08) / 0.6)))
        layout.invalidateLayout(with: UICollectionViewLayoutInvalidationContext())
        step.old.transform = CGAffineTransform(scaleX: scale, y: scale)
        step.old.center = CGPoint(x: at.x + (bounds.midX - step.start.x) * scale, y: y + at.y + (bounds.midY - step.start.y) * scale)
    }

    /// `later`: the roll is being brought up to date, so what's kept of it can't change this instant.
    private func endStep(done: Bool, later: Bool = false) {
        guard let ended = step else { return }
        step = nil
        ended.old.removeFromSuperview()
        layout.zoom = nil
        if !done { layout.columns = ended.from }
        layout.invalidateLayout()
        if !done { grid.contentOffset.y = ended.oldOffset }
        grid.layoutIfNeeded()
        refill()
        if done { if later { DispatchQueue.main.async { [act] in act.resize(ended.to) } } else { act.resize(ended.to) } }
        placeHandle()
    }

    /// Pictures of the right sharpness for the new size.
    private func refill() { each { cell, id in if let item = items[id] { cell.show(item, from: model.roll.pictures, maxPixel: maxPixel) } } }

    private func land(at end: CGFloat, speed: CGFloat) {
        guard let step else { return }
        self.step?.landing = (step.progress, end, speed, CACurrentMediaTime())
        runLink()
    }

    private func settleStep() {
        guard let to = step?.landing else { return }
        let t = CACurrentMediaTime() - to.began, spring = Spring(duration: 0.34, bounce: 0)
        guard t < 0.5 else { step?.progress = to.to; draw(); endStep(done: to.to == 1); return }
        step?.progress = CGFloat(spring.value(fromValue: Double(to.from), toValue: Double(to.to), initialVelocity: Double(to.speed), time: t))
        draw()
    }

    private let pinch = UIPinchGestureRecognizer()
    private var lastPinch: CFTimeInterval = -1
    /// Fingers that are pinching, or only just let go, may rest on a day's buttons: they're not pressing them.
    private var isPinched: Bool { CACurrentMediaTime() - lastPinch < 0.4 }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        lastPinch = CACurrentMediaTime()
        switch g.state {
        case .began:
            steady = nil
            grid.panGestureRecognizer.isEnabled = false             // these fingers are pinching, not scrolling
            grid.panGestureRecognizer.isEnabled = true
            // Caught while it settles: carry on from there.
            if let step { self.step?.landing = nil; pinchBase = 1 / pow(step.ratio, step.progress) } else { pinchBase = 1 }
        case .changed:
            let s = g.scale / pinchBase
            guard let step else {
                let i = RollLayout.sizes.firstIndex(of: layout.columns) ?? 1, next = s > 1 ? i - 1 : i + 1
                guard g.numberOfTouches >= 2 else { return }
                if RollLayout.sizes.indices.contains(next) {
                    if abs(log(s)) > 0.03, beginStep(to: RollLayout.sizes[next], at: layout.geometry.nearest(to: g.location(in: grid))) { pinched(g) }
                } else { stretch(s, at: g.location(in: grid)) }
                return
            }
            let p = log(s) / log(step.ratio)
            if p >= 1 {
                Feedback.selection()
                endStep(done: true)
                pinchBase *= step.ratio
            } else if p <= 0 { endStep(done: false) } else { self.step?.progress = p; draw() }
        default:
            if let step {
                let speed = max(-6, min(6, g.velocity / max(0.05, g.scale / pinchBase) / log(step.ratio)))
                let there = step.progress + speed * 0.12 > 0.5
                if there { Feedback.selection() }
                land(at: there ? 1 : 0, speed: speed)
            } else if layout.zoom != nil {
                UIView.animate(springDuration: 0.34, bounce: 0.1) { self.stretch(1, at: .zero); self.grid.layoutIfNeeded() } completion: { _ in
                    if self.step == nil { self.layout.zoom = nil; self.layout.invalidateLayout() }
                }
            }
        }
    }

    /// As large or as small as they go: it gives a little and springs back.
    private func stretch(_ s: CGFloat, at p: CGPoint) {
        let p = p == .zero ? (layout.zoom?.held ?? p) : p
        layout.zoom = .init(scale: 1 + Motion.rubber(s - 1, limit: 0.12), held: p, shown: p)
        layout.invalidateLayout(with: UICollectionViewLayoutInvalidationContext())
    }

    // MARK: the handle at the side

    private var reach: ClosedRange<CGFloat> {
        let low = top + layout.header + Space.s
        return low...max(low + 1, bounds.height - grid.contentInset.bottom - Space.s - ScrubHandle.size.height)
    }
    private var travel: CGFloat { max(0, top + layout.geometry.height + grid.contentInset.bottom - grid.bounds.height) }

    private func placeHandle() {
        handle.needed = layout.geometry.height > bounds.height * 3 && bounds.height > 0
        guard handle.needed, !layout.geometry.counts.isEmpty else { return }
        let part = travel > 0 ? min(1, max(0, (grid.contentOffset.y + top) / travel)) : 0
        if !handle.held { handle.place(y: reach.lowerBound + (reach.upperBound - reach.lowerBound) * part, in: bounds) }
        let day = days.indices.contains(topDay) ? days[topDay] : nil
        handle.say(day?.title ?? "", name: day.flatMap { model.prefs.dayNames[$0.key] })
    }
    private var topDay: Int { layout.geometry.day(at: grid.contentOffset.y + top + layout.header) }

    private func scrub(to y: CGFloat) {
        steady = nil
        let y = min(reach.upperBound, max(reach.lowerBound, y)), before = topDay
        handle.place(y: y, in: bounds)
        grid.setContentOffset(CGPoint(x: 0, y: travel * (y - reach.lowerBound) / (reach.upperBound - reach.lowerBound) - top), animated: false)
        if topDay != before { Feedback.selection() }
    }

    private func scrub(days n: Int) {
        let day = min(layout.geometry.counts.count - 1, max(0, topDay + n))
        grid.setContentOffset(CGPoint(x: 0, y: clamp(layout.geometry.tops[day] - top)), animated: false)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { link?.invalidate(); link = nil } else { handle.show(for: 2) }
    }
}

extension PhotoGridView: UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate {
    /// Taps are the cells' own: nothing is ever "selected" in UIKit's sense.
    func collectionView(_ v: UICollectionView, shouldSelectItemAt path: IndexPath) -> Bool {
        if step == nil, !isPinched, let id = source.itemIdentifier(for: path) { tapped(id) }
        return false
    }

    func collectionView(_ v: UICollectionView, didHighlightItemAt path: IndexPath) {
        // The large picture is on its way from the moment the finger's down.
        guard !selecting, let id = source.itemIdentifier(for: path), let item = items[id] else { return }
        Task { _ = await model.roll.thumbnail(for: item, maxPixel: 2400) }
    }

    /// A cell kept ready off screen comes back as it was left, and its photo may have been opened or put back since.
    func collectionView(_ v: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt path: IndexPath) {
        guard let cell = cell as? PhotoCell, let id = source.itemIdentifier(for: path) else { return }
        cell.away = isAway(id)
    }

    func scrollViewDidScroll(_ v: UIScrollView) {
        model.stage.scrolled(to: v.contentOffset.y)
        placeShade()
        placeHandle()
        noteSeen()
        if v.isDragging { handle.show(for: 1.6) }
    }
    func scrollViewWillBeginDragging(_ v: UIScrollView) { steady = nil }
    func scrollViewDidEndDecelerating(_ v: UIScrollView) { handle.show(for: 1.6) }

    func collectionView(_ v: UICollectionView, prefetchItemsAt paths: [IndexPath]) {
        let px = maxPixel
        for path in paths {
            guard let id = source.itemIdentifier(for: path), let item = items[id], model.roll.pictures.now(item, px) == nil else { continue }
            coming[id] = Task { [weak self] in _ = await self?.model.roll.thumbnail(for: item, maxPixel: px); self?.coming[id] = nil }
        }
    }
    func collectionView(_ v: UICollectionView, cancelPrefetchingForItemsAt paths: [IndexPath]) {
        for path in paths { if let id = source.itemIdentifier(for: path) { coming.removeValue(forKey: id)?.cancel() } }
    }

    /// A day's buttons have gestures of their own, which would keep a pinch that starts on them from ever starting.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g === pinch && other.view !== grid
    }
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === slide else { return true }
        let v = slide.velocity(in: self)
        return selecting && step == nil && abs(v.x) > abs(v.y) * 1.3       // across chooses, up and down scrolls
    }
}

/// The body's colour, nearly solid behind the roll's name and the day's, and gone just under them.
private final class TopShade: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    private var gradient: CAGradientLayer { layer as! CAGradientLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        gradient.colors = [0.92, 0.84, 0.45, 0].map { UIColor(Theme.body).withAlphaComponent($0).cgColor }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = max(1, bounds.height)
        gradient.locations = [0, max(0, h - 15) / h, max(0, h - 7) / h, 1].map { NSNumber(value: Double($0)) }
    }
}

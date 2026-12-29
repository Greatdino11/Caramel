import SwiftUI

/// The photos either side of the open one, small, under a finger: drag to run through the roll, a click for each, or tap one.
/// They run through a frame that stays where it is, like film through the gate: what's in it is what's open, also while they run past.
struct PhotoStrip: View {
    static let height: CGFloat = 52
    @Environment(AppModel.self) private var model
    let viewing: Viewing
    let open: String

    var body: some View {
        Holder(viewing: viewing, roll: model.roll, items: model.roll.items, tray: open == PhotoPages.tray || model.isDeveloping, open: open)
            .frame(height: Self.height)
            // It runs out softly at both ends. Laid over it, not a mask: that would be made again for every frame that moves.
            .overlay(alignment: .leading) { Self.end(.leading) }
            .overlay(alignment: .trailing) { Self.end(.trailing) }
            .accessibilityHidden(true)          // the photo itself steps through them
    }

    private static func end(_ edge: UnitPoint) -> some View {
        LinearGradient(colors: [Theme.surround, Theme.surround.opacity(0)], startPoint: edge, endPoint: edge == .leading ? .trailing : .leading).frame(width: 26).allowsHitTesting(false)
    }

    private struct Holder: UIViewRepresentable {
        let viewing: Viewing, roll: RollStore, items: [RollItem], tray: Bool, open: String
        func makeUIView(context: Context) -> PhotoStripView { PhotoStripView(viewing: viewing, roll: roll) }
        func updateUIView(_ v: PhotoStripView, context: Context) { v.update(items: items, tray: tray, open: open) }
    }
}

final class PhotoStripView: UIView, UIScrollViewDelegate {
    private final class Cell: UIImageView {
        var work: Task<Void, Never>?
        var shown: RollItem?
        /// How bright it should be, once its picture has come in.
        var light: CGFloat = 1
        static let empty = UIColor(Theme.panel), developing = UIColor(Theme.safelight)
        override init(frame: CGRect) {
            super.init(frame: frame)
            contentMode = .scaleAspectFill; clipsToBounds = true
            backgroundColor = Self.empty; layer.cornerRadius = 4; layer.cornerCurve = .continuous
            layer.minificationFilter = .trilinear
        }
        required init?(coder: NSCoder) { nil }
    }

    private let viewing: Viewing, roll: RollStore
    private let scroller = UIScrollView()
    private var cells: [String: Cell] = [:], spare: [Cell] = []
    private var items: [RollItem] = [], hasTray = false
    private(set) var current = 0
    /// 1: at rest, the open photo in its own shape. 0: running past, when they all have one shape and the others go into the shade.
    private var apart: CGFloat = 1
    private var quiet = false
    /// The frame in the middle. It never jumps from photo to photo; they do the moving.
    private let gate = UIView()
    /// Pictures asked for before they come into sight.
    private var ahead: [String: Task<Void, Never>] = [:]
    private var middleAhead = -1

    /// Large enough for the strip on the sharpest iPhone, and quick to read and to draw.
    static let pixels = 200
    private static let size = CGSize(width: 30, height: 42)
    private static let pitch: CGFloat = 32
    /// The one in the middle while they run past.
    private static let running = CGSize(width: 36, height: 50)

    init(viewing: Viewing, roll: RollStore) {
        self.viewing = viewing; self.roll = roll
        super.init(frame: .zero)
        viewing.strip = self
        scroller.showsHorizontalScrollIndicator = false; scroller.scrollsToTop = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.delaysContentTouches = false
        scroller.delegate = self
        addSubview(scroller)
        gate.isUserInteractionEnabled = false
        gate.layer.borderWidth = 2; gate.layer.borderColor = UIColor(Theme.caramel).cgColor
        gate.layer.cornerRadius = 5; gate.layer.cornerCurve = .continuous
        addSubview(gate)
        scroller.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { nil }

    private var count: Int { items.count + (hasTray ? 1 : 0) }
    private func item(at i: Int) -> RollItem? { let n = i - (hasTray ? 1 : 0); return items.indices.contains(n) ? items[n] : nil }
    private func id(at i: Int) -> String { item(at: i)?.id ?? PhotoPages.tray }

    func update(items new: [RollItem], tray: Bool, open: String) {
        let changed = items != new || hasTray != tray
        items = new; hasTray = tray
        let i = open == PhotoPages.tray ? 0 : items.firstIndex { $0.id == open }.map { $0 + (hasTray ? 1 : 0) } ?? current
        guard changed || (i != current && !isDriving && viewing.pages?.isMoving != true) else { return }
        let near = !changed && abs(i - current) < 8 && window != nil && !Motion.isReduced
        current = i
        let work = { self.quietly { self.measure(); self.scroller.contentOffset.x = self.offset(CGFloat(i)) }; self.fill() }
        near ? PhotoPage.move(work) : UIView.performWithoutAnimation(work)
    }

    private var isDriving: Bool { scroller.isTracking || scroller.isDragging || scroller.isDecelerating }
    private func quietly(_ work: () -> Void) { quiet = true; work(); quiet = false }
    private func offset(_ at: CGFloat) -> CGFloat { at * Self.pitch - scroller.contentInset.left }
    private var at: CGFloat { (scroller.contentOffset.x + scroller.contentInset.left) / Self.pitch }

    private func measure() {
        scroller.contentSize = CGSize(width: CGFloat(count) * Self.pitch, height: bounds.height)
        let side = (bounds.width - Self.pitch) / 2
        scroller.contentInset = UIEdgeInsets(top: 0, left: side, bottom: 0, right: side)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard scroller.frame != bounds else { return }
        quietly {
            scroller.frame = bounds
            measure()
            scroller.contentOffset.x = offset(CGFloat(current))
        }
        fill()
    }

    /// The pages are being swiped: along with them.
    func follow(_ at: CGFloat) {
        guard !isDriving, bounds.width > 0 else { return }
        quietly { scroller.contentOffset.x = offset(at) }
        current = min(max(Int(at.rounded()), 0), max(count - 1, 0))
        fill()
    }

    // MARK: cells

    private func fill() {
        guard bounds.width > 0, count > 0 else { return }
        let at = at, reach = Int(bounds.width / Self.pitch / 2) + 2, middle = Int(at.rounded())
        let shown = max(0, middle - reach)...max(0, min(count - 1, middle + reach))
        var kept: Set<String> = []
        for i in shown {
            let id = self.id(at: i)
            kept.insert(id)
            let fresh = cells[id] == nil, cell = cells[id] ?? spare.popLast() ?? Cell(frame: .zero)
            cells[id] = cell
            load(cell, item(at: i))
            if fresh { UIView.performWithoutAnimation { scroller.addSubview(cell) } }
        }
        for i in shown {
            guard let cell = cells[self.id(at: i)] else { continue }
            let fresh = cell.frame == .zero
            if fresh { UIView.performWithoutAnimation { cell.frame = frame(of: i, at) } } else { cell.frame = frame(of: i, at) }
            // While they run past, all but the one in the gate are in the shade, and come out of it as they get there.
            cell.layer.zPosition = max(0, 1 - abs(CGFloat(i) - at))
            cell.light = 1 - 0.45 * (1 - apart) * min(1, abs(CGFloat(i) - at))
            if cell.image != nil || cell.shown == nil { cell.alpha = cell.light }
        }
        for (id, cell) in cells where !kept.contains(id) {
            cell.work?.cancel(); cell.work = nil; cell.shown = nil; cell.image = nil; cell.frame = .zero
            cell.removeFromSuperview()
            cells[id] = nil; spare.append(cell)
        }
        let open = CGSize(width: middleWidth(at), height: Self.size.height + 4 * apart + (Self.running.height - Self.size.height) * (1 - apart))
        gate.frame = CGRect(x: (bounds.width - open.width) / 2, y: (bounds.height - open.height) / 2, width: open.width, height: open.height)
        if middle != middleAhead { middleAhead = middle; lookAhead(from: shown) }
    }

    /// The ones just out of sight, so that they come in with their picture, not as an empty box.
    private func lookAhead(from shown: ClosedRange<Int>) {
        var wanted: [String: RollItem] = [:]
        for i in Array(max(0, shown.lowerBound - 14)..<shown.lowerBound) + Array((shown.upperBound + 1)..<max(shown.upperBound + 1, min(count, shown.upperBound + 15))) {
            if let item = item(at: i), roll.picture(at: item, Self.pixels) == nil { wanted[item.id] = item }
        }
        for (id, task) in ahead where wanted[id] == nil { task.cancel(); ahead[id] = nil }
        for (id, item) in wanted where ahead[id] == nil {
            ahead[id] = Task { [weak self, roll] in _ = await roll.thumbnail(for: item, maxPixel: Self.pixels); if !Task.isCancelled { self?.ahead[id] = nil } }
        }
    }

    /// Around the middle they make room for the open photo, in proportion to how near they are to it, so that it's handed on smoothly.
    private func frame(of i: Int, _ at: CGFloat) -> CGRect {
        let away = CGFloat(i) - at, near = max(0, 1 - abs(away)), h = Self.size.height
        // At rest the open photo stands apart from the others. Running, they're as close as frames on a film, and the one in the gate only swells.
        let extra = ((middleWidth(at) - Self.size.width) / 2 + 7) * apart
        let width = Self.size.width + (width(i) - Self.size.width) * near
        let x = (CGFloat(i) + 0.5) * Self.pitch + min(max(away, -1), 1) * extra
        let grown = h + (4 * apart + (Self.running.height - h) * (1 - apart)) * near
        return CGRect(x: x - width / 2, y: (bounds.height - grown) / 2, width: width, height: grown)
    }

    /// How wide the gate is: between the photos on either side of it.
    private func middleWidth(_ at: CGFloat) -> CGFloat {
        let low = at.rounded(.down), a = width(Int(low))
        return a + (width(Int(low) + 1) - a) * (at - low)
    }

    /// How wide a photo is in the middle: its own shape at rest, the same for all while they run past, or everything would shake.
    private func width(_ i: Int) -> CGFloat {
        var own = Self.size.width
        if (0..<count).contains(i), let size = cells[id(at: i)]?.image?.size, size.height > 0 { own = min(max(size.width / size.height * Self.size.height, 26), 62) }
        return own * apart + Self.running.width * (1 - apart)
    }

    private func load(_ cell: Cell, _ item: RollItem?) {
        guard let item else {
            cell.image = nil; cell.shown = nil
            cell.backgroundColor = Cell.developing
            return
        }
        guard cell.shown != item else { return }
        cell.backgroundColor = Cell.empty
        cell.shown = item
        cell.work?.cancel()
        if let ready = roll.picture(at: item, Self.pixels) { cell.image = ready; return }
        cell.work = Task { [weak self, weak cell, roll] in
            let image = await roll.thumbnail(for: item, maxPixel: Self.pixels)
            guard !Task.isCancelled, let self, let cell, cell.shown == item else { return }
            let first = cell.image == nil
            cell.image = image
            if first { cell.alpha = 0; UIView.animate(withDuration: 0.12) { cell.alpha = cell.light } }
            if item.id == self.id(at: self.current), !self.isDriving { self.fill() }
        }
    }

    // MARK: under a finger

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { spread(0) }

    private func spread(_ to: CGFloat) {
        guard apart != to else { return }
        // As soon as it moves, the photos close up.
        PhotoPage.move(in: to == 0 ? 0.14 : nil) { self.apart = to; self.fill() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !quiet else { return }
        let i = min(max(Int(at.rounded()), 0), max(count - 1, 0))
        if i != current, isDriving {
            current = i
            Feedback.selection()
            viewing.pages?.scrub(to: i)
        }
        fill()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let to = ((targetContentOffset.pointee.x + scroller.contentInset.left) / Self.pitch).rounded()
        targetContentOffset.pointee.x = offset(min(max(to, 0), CGFloat(max(count - 1, 0))))
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) { if !willDecelerate { rest() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rest() }

    private func rest() {
        viewing.pages?.scrubbed()
        spread(1)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let x = g.location(in: scroller).x
        guard let i = (0..<count).first(where: { frame(of: $0, at).insetBy(dx: -2, dy: 0).contains(CGPoint(x: x, y: bounds.midY)) }), i != current else { return }
        Feedback.selection()
        current = i
        viewing.pages?.scrub(to: i); viewing.pages?.scrubbed()
        PhotoPage.move { self.quietly { self.scroller.contentOffset.x = self.offset(CGFloat(i)) }; self.fill() }
    }
}

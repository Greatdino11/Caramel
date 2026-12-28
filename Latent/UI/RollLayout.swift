import UIKit

/// Where everything on the roll is, worked out from the number of photos on each day: any photo's place is known without having been drawn.
struct RollGeometry: Equatable {
    static let gap: CGFloat = 2
    let width: CGFloat, columns: Int, header: CGFloat, counts: [Int]
    let side: CGFloat
    /// Where each day starts, and where the last one ends.
    let tops: [CGFloat]

    init(width: CGFloat, columns: Int, header: CGFloat, counts: [Int]) {
        self.width = width; self.columns = max(1, columns); self.header = header; self.counts = counts
        side = max(1, (width - CGFloat(self.columns - 1) * Self.gap) / CGFloat(self.columns))
        var y: CGFloat = 0, tops: [CGFloat] = []
        for n in counts {
            tops.append(y)
            y += header + Self.gap + CGFloat((n + self.columns - 1) / self.columns) * (side + Self.gap)
        }
        self.tops = tops + [y]
    }

    var height: CGFloat { max(0, (tops.last ?? 0) - (counts.isEmpty ? 0 : Self.gap)) }

    func frame(day: Int, index: Int) -> CGRect {
        let step = side + Self.gap
        return CGRect(x: CGFloat(index % columns) * step, y: tops[day] + header + Self.gap + CGFloat(index / columns) * step, width: side, height: side)
    }

    /// The day at a height; above the first it's the first, below the last the last.
    func day(at y: CGFloat) -> Int {
        var low = 0, high = max(0, counts.count - 1)
        while low < high {
            let mid = (low + high + 1) / 2
            if tops[mid] <= y { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// A day's name stays at the top until the next one pushes it out.
    func headerFrame(day: Int, pinnedAt y: CGFloat) -> CGRect {
        CGRect(x: 0, y: max(tops[day], min(y, tops[day + 1] - header - Self.gap)), width: width, height: header)
    }

    /// The days and photos between two heights.
    func things(from top: CGFloat, to bottom: CGFloat) -> [(day: Int, photos: Range<Int>)] {
        guard !counts.isEmpty, bottom >= top else { return [] }
        return (day(at: top)...day(at: bottom)).map { d in
            let start = tops[d] + header + Self.gap, step = side + Self.gap
            let first = max(0, Int(((top - start) / step).rounded(.down))), last = Int(((bottom - start) / step).rounded(.down))
            let low = min(counts[d], first * columns)
            return (d, low..<max(low, min(counts[d], (last + 1) * columns)))
        }
    }

    /// The photo at a point, or the nearest one to it: a finger sliding over a day's name or past the end of a row still means something.
    func nearest(to p: CGPoint) -> IndexPath? {
        guard !counts.isEmpty else { return nil }
        let d = day(at: p.y), step = side + Self.gap
        let row = Int(((p.y - tops[d] - header) / step).rounded(.down)), column = min(columns - 1, max(0, Int(p.x / step)))
        return IndexPath(item: min(counts[d] - 1, row < 0 ? 0 : row * columns + column), section: d)
    }
}

/// Lays the roll out, and holds it part-way between two sizes while fingers pinch it.
final class RollLayout: UICollectionViewLayout {
    /// How many photos can go across, from large to small.
    static let sizes = [2, 3, 5]

    var columns = 3 { didSet { if columns != oldValue { stale = true } } }
    var header: CGFloat = 56 { didSet { if header != oldValue { stale = true } } }

    /// Everything drawn at `scale` about the point `held` (where it belongs in this layout), which is shown at `shown`.
    struct Zoom { var scale: CGFloat = 1, held = CGPoint.zero, shown = CGPoint.zero, alpha: CGFloat = 1 }
    var zoom: Zoom?

    /// What must stay where it is on the screen when photos come and go above it.
    var keep: (() -> CGFloat?)?

    private(set) var geometry = RollGeometry(width: 1, columns: 3, header: 56, counts: [])
    private var stale = true

    override func prepare() {
        guard let grid = collectionView, stale || geometry.width != grid.bounds.width else { return }
        geometry = RollGeometry(width: grid.bounds.width, columns: columns, header: header, counts: (0..<grid.numberOfSections).map(grid.numberOfItems))
        stale = false
    }

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        if context.invalidateEverything || context.invalidateDataSourceCounts { stale = true }
        super.invalidateLayout(with: context)
    }

    override var collectionViewContentSize: CGSize { CGSize(width: geometry.width, height: geometry.height) }

    private func place(_ f: CGRect, _ a: UICollectionViewLayoutAttributes) {
        guard let zoom else { a.frame = f; return }
        a.frame = f
        a.center = CGPoint(x: zoom.shown.x + (f.midX - zoom.held.x) * zoom.scale, y: zoom.shown.y + (f.midY - zoom.held.y) * zoom.scale)
        a.transform = CGAffineTransform(scaleX: zoom.scale, y: zoom.scale)
        a.alpha = zoom.alpha
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var top = rect.minY, bottom = rect.maxY
        if let zoom {
            top = zoom.held.y + (rect.minY - zoom.shown.y) / zoom.scale
            bottom = zoom.held.y + (rect.maxY - zoom.shown.y) / zoom.scale
        }
        var all: [UICollectionViewLayoutAttributes] = []
        for (day, photos) in geometry.things(from: top, to: bottom) {
            if let a = layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: day)) { all.append(a) }
            for i in photos { if let a = layoutAttributesForItem(at: IndexPath(item: i, section: day)) { all.append(a) } }
        }
        return all
    }

    override func layoutAttributesForItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard path.section < geometry.counts.count, path.item < geometry.counts[path.section] else { return nil }
        let a = UICollectionViewLayoutAttributes(forCellWith: path)
        place(geometry.frame(day: path.section, index: path.item), a)
        return a
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard path.section < geometry.counts.count, let grid = collectionView else { return nil }
        let a = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: path)
        let y = grid.contentOffset.y + grid.adjustedContentInset.top
        if let zoom {
            // Names keep their size while the photos under them grow and shrink.
            func at(_ y: CGFloat) -> CGFloat { zoom.shown.y + (y - zoom.held.y) * zoom.scale }
            let next = at(geometry.tops[path.section + 1]) - geometry.header * zoom.scale
            a.frame = CGRect(x: 0, y: max(at(geometry.tops[path.section]), min(y, next)), width: geometry.width, height: geometry.header)
            a.alpha = zoom.alpha
        } else { a.frame = geometry.headerFrame(day: path.section, pinnedAt: y) }
        // Pushed out by the next one, it's gone before it runs into the roll's own name above.
        a.alpha *= min(1, max(0, 1 - (y - a.frame.minY) / 26))
        // And it's gone under the buttons at the bottom, which have names of their own.
        let low = grid.contentOffset.y + grid.bounds.height - grid.contentInset.bottom
        a.alpha *= min(1, max(0, 1 - (a.frame.maxY - low) / geometry.header))
        a.zIndex = 10
        return a
    }

    // Scrolling only moves the names.
    override func shouldInvalidateLayout(forBoundsChange new: CGRect) -> Bool { true }
    override func invalidationContext(forBoundsChange new: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: new)
        if new.width == geometry.width, !geometry.counts.isEmpty {
            let days = geometry.day(at: new.minY)...geometry.day(at: new.maxY)
            context.invalidateSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader, at: days.map { IndexPath(item: 0, section: $0) })
        } else { stale = true }
        return context
    }

    override func targetContentOffset(forProposedContentOffset proposed: CGPoint) -> CGPoint {
        guard let y = keep?() else { return proposed }
        return CGPoint(x: proposed.x, y: y)
    }

    // A photo that's deleted sinks back; one that lands comes up from there.
    override func initialLayoutAttributesForAppearingItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? { sunk(super.initialLayoutAttributesForAppearingItem(at: path)) }
    override func finalLayoutAttributesForDisappearingItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? { sunk(super.finalLayoutAttributesForDisappearingItem(at: path)) }
    private func sunk(_ a: UICollectionViewLayoutAttributes?) -> UICollectionViewLayoutAttributes? {
        guard let a = a?.copy() as? UICollectionViewLayoutAttributes else { return nil }
        if a.alpha == 0, !UIAccessibility.isReduceMotionEnabled { a.transform = CGAffineTransform(scaleX: 0.8, y: 0.8) }
        return a
    }
}

/// Which photos a finger has chosen by sliding from one to another, in the roll's order. Going back over them lets them go again, down to what was chosen before.
struct SlideChoice {
    let start: Int
    let before: Set<String>
    /// Starting on a photo that's already chosen takes away instead.
    let adding: Bool

    init(start: Int, ids: [String], chosen: Set<String>) {
        self.start = start; before = chosen
        adding = !chosen.contains(ids[start])
    }

    func chosen(to end: Int, ids: [String]) -> Set<String> {
        let run = Set(ids[min(start, end)...max(start, end)].filter { $0 != RollView.developingID })
        return adding ? before.union(run) : before.subtracting(run)
    }
}

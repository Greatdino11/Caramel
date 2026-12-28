import Foundation

/// Deleted photos that were put back on the roll a moment ago, so that it can be undone.
struct PutBack: Equatable {
    /// Their names on the roll, and which of them had been deleted from Photos as well.
    let names: Set<String>, goneFromPhotos: Set<String>
}

extension AppModel {
    func putBack(_ bases: [String]) -> PutBack {
        let linked = Set(roll.trashedPhotoLinks().map(\.base)), before = Set(roll.items.map(\.base))
        restore(bases)
        let new = Set(roll.items.map(\.base)).subtracting(before)
        return PutBack(names: new, goneFromPhotos: new.intersection(linked).intersection(bases))
    }

    /// Back among the deleted, each as it was: one whose photo is gone too still comes back if the photo does.
    func undo(_ back: PutBack) {
        let items = roll.items.filter { back.names.contains($0.base) }
        roll.trash(items.filter { back.goneFromPhotos.contains($0.base) }, photoToo: true)
        roll.trash(items.filter { !back.goneFromPhotos.contains($0.base) }, photoToo: false)
    }
}

/// Deleted photos of one day, by when they were deleted.
struct DeletedDay: Identifiable {
    typealias Frame = (item: RollItem, removed: Date?)
    let title: String
    let frames: [Frame]
    var id: String { title }

    /// `frames` come last deleted first, and stay in that order.
    static func group(_ frames: [Frame], now: Date = Date(), calendar: Calendar = .current) -> [DeletedDay] {
        var days: [(String, [Frame])] = []
        for f in frames {
            let title = name(f.removed, now: now, calendar: calendar)
            if days.last?.0 == title { days[days.count - 1].1.append(f) } else { days.append((title, [f])) }
        }
        return days.map { DeletedDay(title: $0.0, frames: $0.1) }
    }

    private static func name(_ day: Date?, now: Date, calendar: Calendar) -> String {
        guard let day else { return "Earlier" }
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: before) { return "Yesterday" }
        let year = calendar.isDate(day, equalTo: now, toGranularity: .year)
        return day.formatted(year ? .dateTime.weekday(.abbreviated).day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}

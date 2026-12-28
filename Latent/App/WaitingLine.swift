import Foundation

/// A line where so many are served at a time, in the order they joined, even if a later one is ready first.
@MainActor
final class WaitingLine {
    var width: Int { didSet { call() } }
    private var line: [String] = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

    init(width: Int = 1) { self.width = width }

    func join(_ id: String) { line.append(id) }
    func isServed(_ id: String) -> Bool { line.prefix(width).contains(id) }
    func hasAnyone(after id: String) -> Bool { line.last != id && line.contains(id) }

    /// Returns when it's this one's turn. Whoever joins has to leave, or nobody after it is served.
    func turn(_ id: String) async {
        guard line.contains(id), !isServed(id) else { return }
        await withCheckedContinuation { waiting[id] = $0 }
    }

    func leave(_ id: String) {
        line.removeAll { $0 == id }
        call()
    }

    private func call() {
        for id in line.prefix(width) { waiting.removeValue(forKey: id)?.resume() }
    }
}

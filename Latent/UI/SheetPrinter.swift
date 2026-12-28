import SwiftUI

/// Prints contact sheets. It belongs to the app, not to the roll's screen, so leaving the roll doesn't lose one.
@MainActor @Observable
final class SheetPrinter {
    /// What it's doing, in words; nil when it isn't.
    private(set) var progress: String?
    /// How far it is, 0 to 1.
    private(set) var part = 0.0
    /// Finished, and not looked at yet.
    var ready: URL?
    /// Said with the finished sheet: that it holds only the first photos of many.
    private(set) var note: String?
    /// Why the last one couldn't be made.
    private(set) var problem: String?
    @ObservationIgnored private var work: Task<Void, Never>?

    func print(_ items: [RollItem], name: String?, app: AppModel) {
        guard progress == nil, !items.isEmpty else { return }
        progress = "Printing contact sheet"; part = 0; problem = nil
        work = Task {
            do {
                let sheet = try await app.contactSheet(items, name: name) { i, n in
                    progress = "Printing contact sheet, \(i) of \(n)"
                    part = Double(i) / Double(n + 1)                // the last part is the sheet itself
                }
                note = items.count > ContactSheet.maxFrames ? "The first \(ContactSheet.maxFrames) of \(items.count) photos: a sheet holds no more." : nil
                ready = sheet
            } catch is CancellationError {} catch {
                problem = error.localizedDescription
                app.show("The contact sheet couldn't be printed. \(error.localizedDescription)")
            }
            progress = nil
        }
    }

    func stop() { work?.cancel() }
}

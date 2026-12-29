import SwiftUI

extension Darkroom {
    /// What `redevelop` would print, from a small scene.
    func quickPrint(_ scene: CIImage, depth: CIImage?, stock: FilmStock, options: DevelopOptions) throws -> CGImage {
        try Task.checkCancellation()
        var clock = Stopwatch("quick print \(stock.id)")
        defer { clock.done() }
        return try printImage(scene, stock: stock, options: options, depth: depth, sample: true, clock: &clock)
    }
}

extension FrameEdit {
    /// The film a frame would be printed on with these settings.
    func film(for item: RollItem, recipe: DevelopOptions) -> FilmStock? {
        stockID == item.stockID ? DevelopOptions.resolveStock(stockID: stockID, recipe: recipe) : FilmStock.with(id: stockID)
    }
}

/// A picture to make quickly: a frame, and how it would be developed.
struct QuickPrint {
    let frame: String
    let edit: FrameEdit
    let options: DevelopOptions
    let stock: FilmStock
    let negative: URL
    let depth: URL?

    init(_ edit: FrameEdit, of item: RollItem, recipe: DevelopOptions, stock: FilmStock) {
        var o = recipe
        edit.write(to: &o)
        frame = item.id; self.edit = edit; options = o; self.stock = stock
        negative = item.negativeURL; depth = item.hasDepth ? item.depthURL : nil
    }
}

/// The open frame as the tools now have it, small and quick, while a slider or the dial is still moving. The real print follows when it's let go.
@MainActor @Observable
final class EditPreview {
    /// The picture, and the frame it's of. Nil: show the print.
    private(set) var image: UIImage?
    private(set) var frame: String?
    /// The settings it shows.
    private(set) var edit: FrameEdit?

    @ObservationIgnored private var wanted: String?
    @ObservationIgnored private var waiting: QuickPrint?
    @ObservationIgnored private var working = false
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private let develop: (QuickPrint) async throws -> UIImage

    init(develop: @escaping (QuickPrint) async throws -> UIImage = { try await QuickRoom.print($0) }) { self.develop = develop }

    /// Shows the frame with these settings as soon as it can. While one is being made only the newest waits; the ones between are skipped.
    func show(_ edit: FrameEdit, of item: RollItem, recipe: DevelopOptions, stock: FilmStock) {
        guard item.hasNegative, !OnScreen.shared.away else { return }
        if wanted != item.id { clear(); wanted = item.id }
        waiting = QuickPrint(edit, of: item, recipe: recipe, stock: stock)
        guard !working else { return }
        working = true
        Task {
            while let next = waiting {
                waiting = nil
                let mine = turn
                // Off screen, iOS may hand back a blank picture without an error.
                guard let made = try? await develop(next), mine == turn, !OnScreen.shared.away else { continue }
                image = made; frame = next.frame; self.edit = next.edit
            }
            working = false
        }
    }

    func clear() {
        turn += 1; waiting = nil; wanted = nil
        if image != nil { image = nil; frame = nil; edit = nil }
    }
}

/// Where quick prints are made. It has a darkroom of its own, so that they never wait for a real print, nor it for them.
@MainActor
enum QuickRoom {
    /// The longest side of a quick print, in pixels: about what the screen shows of a photo.
    static let size: CGFloat = 1200
    private static let room = Darkroom()
    /// The open frame's negative, small: one at a time.
    private static var small: (negative: URL, scene: Task<CIImage, Error>)?

    /// Gets a frame's negative ready, so that the first touch of a slider shows at once.
    static func scene(_ negative: URL, format: Int?) async throws -> CIImage {
        if let small, small.negative == negative { return try await small.scene.value }
        let scene = Task { try await room.sampleScene(negative: negative, format: format, maxPixel: size) }
        small = (negative, scene)
        if close?.negative != negative { close = nil }
        do { return try await scene.value } catch {
            if small?.negative == negative { small = nil }
            throw error
        }
    }

    /// Cut close, a photo needs more of its negative to be sharp.
    private static func scene(_ p: QuickPrint) async throws -> CIImage {
        guard let zoom = p.options.crop?.zoom, zoom > 1.25 else { return try await scene(p.negative, format: p.options.negativeFormat) }
        if let close, close.negative == p.negative { return try await close.scene.value }
        let scene = Task { try await room.sampleScene(negative: p.negative, format: p.options.negativeFormat, maxPixel: size * 2) }
        close = (p.negative, scene)
        do { return try await scene.value } catch {
            if close?.negative == p.negative { close = nil }
            throw error
        }
    }
    private static var close: (negative: URL, scene: Task<CIImage, Error>)?

    static func letGo() { small = nil; close = nil }

    static func print(_ p: QuickPrint) async throws -> UIImage {
        let scene = try await scene(p)
        let depth = p.options.portraitLens == nil ? nil : p.depth.flatMap { CIImage(contentsOf: $0, options: [.colorSpace: NSNull()]) }
        return UIImage(cgImage: try await room.quickPrint(scene, depth: depth, stock: p.stock, options: p.options))
    }

    /// The same, for a button that shows what it does.
    static func thumbnail(_ p: QuickPrint, side: CGFloat = 330) async -> UIImage? {
        guard !OnScreen.shared.away, let image = try? await print(p), !Task.isCancelled else { return nil }
        let k = side / min(image.size.width, image.size.height)
        return await image.byPreparingThumbnail(ofSize: CGSize(width: image.size.width * k, height: image.size.height * k))
    }
}

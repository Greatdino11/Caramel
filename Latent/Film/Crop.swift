import CoreImage

/// How a photo is cut from its negative when it's more than a shape slid one way: closer, level, turned. Without one it's printed as it always was.
struct FreeCrop: Codable, Equatable, Sendable {
    /// Where its middle lies in the room it has on the negative, each −1…1: +1 is the right, and the top.
    var x = 0.0, y = 0.0
    /// 1: as much of the negative as the shape and the tilt allow.
    var zoom = 1.0
    /// Degrees clockwise the picture is turned to make it level.
    var tilt = 0.0
    /// Quarter turns clockwise, on top of that.
    var turns = 0
    /// The shape stands across the photo: upright in a wide one, wide in an upright one.
    var sideways = false

    /// Closer than this there's too little left of the negative for a good print.
    static let closest = 4.0
    static let steepest = 45.0

    /// The same with its middle here, in the negative's own pixels from the middle, down being plus: as near to it as there's room for.
    func placed(at centre: CGPoint, on negative: CGSize, aspect: AspectRatio?) -> FreeCrop {
        var c = self
        let room = CropGeometry(negative: negative, aspect: aspect, crop: c).room
        func share(_ v: CGFloat, _ room: CGFloat) -> Double { room < 0.5 ? 0 : Double(v / room).clamped(-1, 1) + 0 }
        c.x = share(centre.x, room.width); c.y = share(-centre.y, room.height)
        return c
    }

    /// Changed, but still about the same spot of the photo.
    func keepingPlace(on negative: CGSize?, from old: AspectRatio?, to new: AspectRatio?, _ change: (inout FreeCrop) -> Void) -> FreeCrop {
        var c = self
        change(&c)
        guard let negative else { return c }
        return c.placed(at: CropGeometry(negative: negative, aspect: old, crop: self).centre, on: negative, aspect: new)
    }

    /// Sliders and fingers leave tiny differences behind.
    var tidied: FreeCrop {
        func round(_ v: Double, _ k: Double) -> Double { (v * k).rounded() / k + 0 }            // + 0: no minus zero
        return FreeCrop(x: round(x, 1000), y: round(y, 1000), zoom: round(zoom, 1000), tilt: round(tilt, 100), turns: ((turns % 4) + 4) % 4, sideways: sideways)
    }
}

/// Where a crop lies on its negative. The print, the preview and the frame on the screen are all cut by this, so they can't disagree.
struct CropGeometry: Equatable {
    let negative: CGSize
    /// What's cut out, in the negative's pixels, before the quarter turns.
    let size: CGSize
    /// How far its middle can be from the negative's, each way: further, and a corner would be off it.
    let room: CGSize
    /// Where its middle is, from the negative's. Down is plus.
    let centre: CGPoint
    let tilt: Double, turns: Int

    init(negative: CGSize, aspect: AspectRatio?, crop: FreeCrop) {
        self.negative = negative
        tilt = crop.tilt; turns = ((crop.turns % 4) + 4) % 4
        guard negative.width > 0, negative.height > 0 else { size = .zero; room = .zero; centre = .zero; return }
        var shape = negative.width / negative.height
        if let aspect {
            shape = negative.height > negative.width ? 1 / aspect.longOverShort : aspect.longOverShort
            if crop.sideways { shape = 1 / shape }
        }
        // A tilted frame needs this much more of the negative than its own size.
        let c = abs(cos(tilt * .pi / 180)), s = abs(sin(tilt * .pi / 180))
        let h = min(negative.width / (shape * c + s), negative.height / (shape * s + c)) / max(1, crop.zoom)
        size = CGSize(width: h * shape, height: h)
        let across = size.width * c + size.height * s, down = size.width * s + size.height * c
        room = CGSize(width: max(0, (negative.width - across) / 2), height: max(0, (negative.height - down) / 2))
        centre = CGPoint(x: crop.x.clamped(-1, 1) * room.width, y: -crop.y.clamped(-1, 1) * room.height)
    }

    /// As it's seen, quarter turns and all.
    var seenSize: CGSize { turns % 2 == 0 ? size : CGSize(width: size.height, height: size.width) }

    /// The part of the negative (or of something that lies over it, such as its depth), turned and upright, from the corner (0, 0).
    func cut(_ image: CIImage) -> CIImage {
        let e = image.extent, kx = e.width / negative.width, ky = e.height / negative.height
        let w = max(1, (size.width * kx + 0.001).rounded(.down)), h = max(1, (size.height * ky + 0.001).rounded(.down))
        let mid = CGPoint(x: e.midX + centre.x * kx, y: e.midY - centre.y * ky)              // Core Image counts up from the bottom
        var out: CIImage
        if tilt == 0 {
            // Whole pixels, just as they are.
            let x = (mid.x - w / 2).rounded().clamped(e.minX.rounded(.up), max(e.minX.rounded(.up), e.maxX - w)), y = (mid.y - h / 2).rounded().clamped(e.minY.rounded(.up), max(e.minY.rounded(.up), e.maxY - h))
            out = image.cropped(to: CGRect(x: x, y: y, width: w, height: h))
        } else {
            let turn = CGAffineTransform(translationX: -mid.x, y: -mid.y)
                .concatenating(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
                .concatenating(CGAffineTransform(translationX: w / 2, y: h / 2))
            out = image.clampedToExtent().transformed(by: turn).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        if turns != 0 { out = out.oriented([.up, .right, .down, .left][turns]) }
        return out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
    }
}

extension CGPoint {
    /// Turned clockwise, as seen on the screen, about (0, 0).
    func turned(_ degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: x * cos(a) - y * sin(a), y: x * sin(a) + y * cos(a))
    }
}

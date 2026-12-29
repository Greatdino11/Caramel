import SwiftUI

/// How large a photo that has just been developed gets, in the corner beside the shutter.
@MainActor enum FreshSize {
    /// Clear of the shutter, whatever its shape; tall enough for an upright one to be seen across the film boxes.
    static func room(on screen: CGFloat) -> CGSize { CGSize(width: min(146, screen / 2 - ShutterButton.size / 2 - Space.edge - Space.s), height: 180) }
    /// How long it stays: the picture is up a little before that.
    static let stays = 3.3

    /// The photo in that room, as it's seen: its own shape, unless it's a very long one.
    static func fit(_ photo: CGSize, on screen: CGFloat = UIScreen.main.bounds.width) -> CGSize {
        guard photo.width > 0, photo.height > 0 else { return CGSize(width: RollThumb.side, height: RollThumb.side) }
        let room = room(on: screen), k = min(room.width / photo.width, room.height / photo.height)
        return CGSize(width: max(RollThumb.side, (photo.width * k).rounded()), height: max(RollThumb.side, (photo.height * k).rounded()))
    }
}

/// The newest photo, swelling out of its slot as its picture comes up. It grows up and to the side from the slot's lower corner, so that it's never
/// over the shutter.
struct FreshPrint: View {
    let image: UIImage
    /// How it's held up for a phone that lies on its side.
    let turn: Angle
    let isLarge: Bool
    @State private var progress = 0.0

    var body: some View {
        let still = Motion.isReduced, wide = abs(abs(turn.degrees) - 90) < 1
        let seen = wide ? CGSize(width: image.size.height, height: image.size.width) : image.size, large = FreshSize.fit(seen)
        let size = isLarge || still ? large : CGSize(width: RollThumb.side, height: RollThumb.side), shape = RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: wide ? size.height : size.width, height: wide ? size.width : size.height)
            .develop(progress)
            .clipped()
            .rotationEffect(turn)
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.cream.opacity(isLarge ? 0.4 : 0.22), lineWidth: 1))
            .contentShape(shape)
            .shadow(color: .black.opacity(isLarge ? 0.55 : 0), radius: 16, y: 6)
            .opacity(still && !isLarge ? 0 : 1)
            .onAppear { withAnimation(Motion.develop) { progress = 1 } }
    }
}

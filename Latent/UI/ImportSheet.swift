import Photos
import PhotosUI
import SwiftUI

/// Between picking photos and developing them: on which film, and whether they get what the camera adds to its own.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let picks: [PhotosPickerItem]
    /// The film (its id) and the extras.
    let done: (String, AppModel.ImportExtras) -> Void

    @State private var film: String?
    @State private var extras: AppModel.ImportExtras = []
    @State private var choosing = false
    @State private var pictures: [String: UIImage] = [:]

    private var chosen: String { film ?? model.prefs.film.id }

    @State private var tall: CGFloat = 0
    @State private var foot: CGFloat = 0

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            PrimaryButton("Develop \(RollWords.photos(picks.count))") { Feedback.selection(); done(chosen, extras) }
                .padding(.horizontal, Space.edge).padding(.top, Space.s).padding(.bottom, Space.m)
                .background(Theme.body)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foot = $0 }
        }
        .background(Theme.body.ignoresSafeArea())
        .presentationDetents([tall > 0 ? .height(tall + foot) : .medium])       // as tall as what's in it; it scrolls only where the screen is too short
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.body)
        .presentationCornerRadius(Radius.sheet)
        .sheet(isPresented: $choosing) { FilmPicker(current: chosen) { film = $0 } }
        .task { await look() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack {
                Text("Import").font(Theme.title).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Text("Cancel").font(Theme.button).foregroundStyle(Theme.soft).fingertip() }.buttonStyle(.press)
            }
            fan
            Button { choosing = true } label: { filmRow }
                .buttonStyle(.press(0.98))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Film: \(name)")
                .accessibilityHint("Chooses another film")
                .accessibilityAddTraits(.isButton)
            if !model.cameraExtras.isEmpty { extrasRow }
        }
        .padding(.horizontal, Space.edge).padding(.top, Space.xl).padding(.bottom, Space.s)
    }

    /// The photos, like prints in a hand.
    private var fan: some View {
        let ids = picks.compactMap(\.itemIdentifier), few = Array(ids.prefix(5)), n = max(1, min(5, picks.count))
        return HStack(spacing: -26) {
            ForEach(0..<n, id: \.self) { i in
                let turn = Double(i) - Double(n - 1) / 2
                Rectangle().fill(Theme.raised)
                    .overlay {
                        if few.indices.contains(i), let p = pictures[few[i]] { Image(uiImage: p).resizable().scaledToFill().transition(.opacity) }
                        else { Image(systemName: "photo").foregroundStyle(Theme.dim) }
                    }
                    .frame(width: 76, height: 76)
                    .clipped()
                    .padding(4)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
                    .rotationEffect(.degrees(turn * 5))
                    .offset(y: turn * turn * 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RollWords.photos(picks.count))
    }

    private var stock: FilmStock { FilmStock.with(id: chosen) ?? model.prefs.film }
    private var name: String { stock.displayName }

    private var filmRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.l) { FilmLabel(film: stock); words; Spacer(minLength: 0); change }
            VStack(alignment: .leading, spacing: Space.m) { FilmLabel(film: stock); words; change }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.m)
        .background(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).fill(Theme.panel.shadow(Theme.rim)))
        .contentShape(Rectangle())
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("On film").font(Theme.small).foregroundStyle(Theme.dim)
            Text(name).font(Theme.heading).foregroundStyle(Theme.label).lineLimit(2).minimumScaleFactor(0.8)
        }
    }
    private var change: some View { Text("Change").font(Theme.button).foregroundStyle(Theme.caramel).lineLimit(1).fixedSize() }

    /// Only what the camera has on now can be added.
    private var extrasRow: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Also add, as the camera does").font(Theme.small).foregroundStyle(Theme.dim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    let on = model.cameraExtras
                    if on.contains(.border) { chip("\(model.prefs.frameStyle.label) border", .border) }
                    if on.contains(.date) { chip("Date", .date) }
                    if on.contains(.leak) { chip("Light leak", .leak) }
                    if on.contains(.dust) { chip("Dust", .dust) }
                }
            }
            .scrollClipDisabled()
        }
    }
    private func chip(_ title: String, _ extra: AppModel.ImportExtras) -> some View {
        LookChip(title: title, on: extras.contains(extra)) { extras.formSymmetricDifference(extra) }
    }

    /// Small pictures of what was picked, if Caramel may see the library.
    private func look() async {
        let ids = Array(picks.compactMap(\.itemIdentifier).prefix(5))
        guard !ids.isEmpty, [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else { return }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        let how = PHImageRequestOptions()
        how.isNetworkAccessAllowed = true; how.deliveryMode = .opportunistic; how.resizeMode = .fast
        found.enumerateObjects { asset, _, _ in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 260, height: 260), contentMode: .aspectFill, options: how) { image, _ in
                guard let image else { return }
                withAnimation(Motion.fade) { pictures[asset.localIdentifier] = image }
            }
        }
    }
}

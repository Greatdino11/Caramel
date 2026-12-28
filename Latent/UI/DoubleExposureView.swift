import SwiftUI

/// Sets up a double exposure: which photo is underneath (it gives the shape, film and settings) and which goes on top, and how the light is shared
/// between them.
struct DoubleExposureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var base: RollItem
    @State var top: RollItem
    var done: (RollItem) -> Void

    @State private var balance = 0.5
    @State private var preview: UIImage?
    @State private var rendering = false
    @State private var exposing = false
    @State private var error: String?
    @State private var thumbs: [String: UIImage] = [:]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Double exposure").font(Theme.title).foregroundStyle(Theme.label).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Text("Cancel").font(Theme.button).foregroundStyle(Theme.soft).padding(.leading, Space.m).fingertip() }
                    .buttonStyle(.press)
                    .disabled(exposing)
            }
            .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.s)

            picture.layoutPriority(-1)

            VStack(spacing: Space.l) {
                light
                HStack(spacing: Space.s) {
                    card(base, role: "Under", note: "Its film and shape")
                    Button {
                        Feedback.selection()
                        withAnimation(Motion.move) { (base, top) = (top, base) }
                        balance = 1 - balance
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.caramel)
                            .frame(width: Space.target, height: Space.target).background(Theme.raised, in: Circle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Swap them")
                    card(top, role: "On top", note: "Laid over it")
                }
                .fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(Theme.note).foregroundStyle(Theme.label).multilineTextAlignment(.center) }
                PrimaryButton(exposing ? "Exposing" : "Make the photo", busy: exposing, action: expose)
            }
            .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.m)
        }
        .background(Theme.body.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.body)
        .presentationCornerRadius(Radius.sheet)
        .interactiveDismissDisabled(exposing)
        .task(id: "\(base.id)|\(top.id)|\(balance)") { await render() }
        .task { for item in [base, top] { thumbs[item.id] = await model.roll.thumbnail(for: item, maxPixel: PrintPictures.grid) } }
    }

    /// The real thing as soon as it's ready; until then, the two prints laid over each other.
    private var picture: some View {
        ZStack {
            Theme.surround
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .id(ObjectIdentifier(preview)).transition(.opacity)
            } else if let a = thumbs[base.id], let b = thumbs[top.id] {
                Image(uiImage: a).resizable().scaledToFit().brightness(-balance * 0.4)
                    .overlay { Image(uiImage: b).resizable().scaledToFill().brightness(-(1 - balance) * 0.4).blendMode(.screen) }
                    .clipped()
                    .transition(.opacity)
            }
        }
        .animation(Motion.fade, value: preview)
        .overlay(alignment: .bottom) {
            // A line of light goes along the bottom while the real print is on its way.
            if rendering { Working().transition(.opacity) }
        }
        .animation(Motion.fade, value: rendering)
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .padding(.horizontal, Space.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The two photos together")
        .accessibilityAddTraits(.isImage)
    }

    private var light: some View {
        LookSlider(title: "On top", value: $balance, range: 0.15...0.85, step: 0.05, neutral: 0.5, name: "Light from the photo on top",
                   label: { "\(Int(($0 * 100).rounded()))%" })
    }

    private func card(_ item: RollItem, role: String, note: String) -> some View {
        let picture = Group {
            if let t = thumbs[item.id] { Image(uiImage: t).resizable().scaledToFill() } else { Theme.raised }
        }
        .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: Radius.l - Space.s, style: .continuous))
        return Group {
            if type.isAccessibilitySize {
                VStack(spacing: Space.s) { picture; Text(role).font(Theme.small).foregroundStyle(Theme.label) }
            } else {
                HStack(spacing: Space.s) {
                    picture
                    VStack(alignment: .leading, spacing: 2) {
                        Text(role).font(Theme.small).foregroundStyle(Theme.label)
                        Text(note).font(.caption).foregroundStyle(Theme.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).fill(Theme.panel))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(role == "Under" ? "Underneath" : "On top"): photo of \(item.date.formatted(date: .abbreviated, time: .shortened))")
    }

    private func render() async {
        try? await Task.sleep(for: .milliseconds(preview == nil ? 0 : 150))   // settle while sliding
        guard !Task.isCancelled else { return }
        let (under, over, share) = (base, top, balance)
        rendering = true
        defer { if !Task.isCancelled { rendering = false } }
        let files = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: under.negativeURL), try? Data(contentsOf: over.negativeURL)) }.value
        guard !Task.isCancelled else { return }
        guard let na = files.0, let nb = files.1 else { error = "The negatives couldn't be read."; return }
        guard let stock = model.stock(for: under) else { error = "The film of the photo underneath was deleted. Swap them, or develop it on another film first."; return }
        error = nil
        if let cg = try? await Darkroom.shared.doubleExposurePreview(na, model.roll.recipe(for: under), nb, model.roll.recipe(for: over), balance: share,
                                                                       stock: stock, options: model.doubleExposureOptions(base: under)),
           !Task.isCancelled {
            preview = UIImage(cgImage: cg)
        }
    }

    private func expose() {
        exposing = true; error = nil
        Task {
            do { done(try await model.doubleExposure(base, top, balance: balance)) }
            catch { self.error = "The photo couldn't be made. \(error.localizedDescription) Both photos are as they were." }
            exposing = false
        }
    }
}

/// Something's being made: light running along a line.
private struct Working: View {
    @State private var there = false
    var body: some View {
        GeometryReader { g in
            if Motion.isReduced { Capsule().fill(Theme.caramel).opacity(there ? 1 : 0.3) } else {
                Capsule().fill(Theme.caramel).frame(width: g.size.width * 0.3)
                    .offset(x: there ? g.size.width : -g.size.width * 0.3)
            }
        }
        .frame(height: 3)
        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { there = true } }
        .accessibilityHidden(true)
    }
}

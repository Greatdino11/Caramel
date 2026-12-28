import SwiftUI

/// The finished contact sheet: it comes up in the tray, then it can be looked at closely, saved to Photos or shared.
struct ContactSheetView: View {
    let url: URL
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var progress = 0.0
    /// All the way up, so it can be zoomed.
    @State private var up = false
    @State private var zoomed = false
    @State private var saving = Saving.not
    @State private var problem: String?

    private enum Saving { case not, busy, done }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Contact sheet").font(Theme.title).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Text("Done").font(Theme.button).foregroundStyle(Theme.caramel).padding(.leading, Space.m).fingertip() }
                    .buttonStyle(.press)
            }
            .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.s)

            ZStack {
                Theme.body
                if let image {
                    if up { ZoomableImage(image: image, zoomed: $zoomed) }
                    else { Image(uiImage: image).resizable().scaledToFit().develop(progress) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Contact sheet")
            .accessibilityAddTraits(.isImage)
            .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .padding(.horizontal, Space.m)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { if !up { come(Motion.snap) } })

            if let line = problem ?? model.sheets.note {
                Text(line).font(Theme.note).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
                    .padding(.horizontal, Space.edge).padding(.top, Space.m)
            }
            HStack(spacing: Space.m) {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up").font(Theme.heading).foregroundStyle(Theme.label)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.panel.shadow(Theme.rim), in: Capsule())
                }
                .buttonStyle(.press(0.97))
                Button(action: save) {
                    HStack(spacing: Space.s) {
                        if saving == .busy { ProgressView().tint(Theme.cocoa) } else {
                            Image(systemName: saving == .done ? "checkmark" : "square.and.arrow.down").contentTransition(.symbolEffect(.replace))
                        }
                        Text(saving == .done ? "Saved" : "Save")
                    }
                    .font(Theme.heading)
                    .foregroundStyle(saving == .done ? Theme.caramel : Theme.cocoa)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background {
                        if saving == .done { Capsule().fill(Theme.panel.shadow(Theme.rim)) } else {
                            Capsule().fill(Theme.candy.shadow(.inner(color: .white.opacity(0.45), radius: 1, y: 1.5)).shadow(.inner(color: Theme.cocoa.opacity(0.25), radius: 3, y: -2)))
                        }
                    }
                }
                .buttonStyle(.press(0.97))
                .disabled(saving != .not)
                .accessibilityLabel(saving == .done ? "Saved to Photos" : "Save to Photos")
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, Space.edge).padding(.top, Space.l).padding(.bottom, Space.m)
        }
        .animation(Motion.snap, value: saving)
        .background(Theme.body.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.body)
        .presentationCornerRadius(Radius.sheet)
        .interactiveDismissDisabled(zoomed)             // moving round the sheet mustn't put it away
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .userInitiated) { RollStore.downsample(url, maxPixel: 4000) }.value
            guard image != nil else { problem = "The sheet couldn't be opened. Please print it again."; return }
            come(Motion.isReduced ? Motion.fade : Motion.develop)
        }
    }

    private func come(_ how: Animation) { withAnimation(how) { progress = 1 } completion: { up = true } }

    private func save() {
        saving = .busy; problem = nil
        Task {
            do {
                let sheet = try Data(contentsOf: url)
                _ = try await PhotoLibrary.create(print: sheet, original: nil, recipe: Data(), location: nil, date: Date())
                saving = .done
                Feedback.success()
            } catch { saving = .not; problem = "Not saved. \(error.localizedDescription)" }
        }
    }
}

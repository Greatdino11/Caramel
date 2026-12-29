import SwiftUI

// The tools under the open photo. They're all the same height, so that the photo stays where it is whichever is out.

/// The tools' names, with a plate that slides to the chosen one and a dot on those that changed something.
struct ToolNames: View {
    @Binding var tool: DevelopTool
    let tools: [DevelopTool]
    let changed: Set<DevelopTool>
    let putBack: (DevelopTool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tools) { t in
                let on = tool == t, dot = changed.contains(t)
                Button {
                    if !on { Feedback.selection() }
                    withAnimation(Motion.quiet) { tool = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol(on))
                            .font(.system(size: 15, weight: .semibold))
                            .frame(height: 19)
                            .overlay(alignment: .topTrailing) {
                                Circle().fill(Theme.caramel).frame(width: 6, height: 6).offset(x: 8, y: -1)
                                    .scaleEffect(dot ? 1 : 0.01).opacity(dot ? 1 : 0)
                            }
                        Text(t.name).font(Theme.small).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(on ? Theme.caramel : Theme.soft)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, minHeight: Space.target + 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(t.name)
                .accessibilityValue(dot ? "Changed" : "")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityActions { if dot { Button("Reset") { putBack(t) } } }
                .accessibilityShowsLargeContentViewer { Label(t.name, systemImage: t.symbol(on)) }
            }
        }
        .background {
            Plate(at: tools.firstIndex(of: tool), of: tools.count) {
                LookPiece(radius: Radius.m - 2, raised: true).padding(.horizontal, 2)          // the key of `LookChoice`
            }
        }
        .animation(Motion.quiet, value: changed)
        .padding(.horizontal, Space.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tools")
    }
}

/// The room every tool gets, whatever it needs of it.
struct ToolSpace<Tool: View>: View {
    @ViewBuilder var tool: Tool
    @ScaledMetric(relativeTo: .caption2) private var text = 26.0

    var body: some View {
        tool.frame(maxWidth: .infinity).frame(height: 114 + text)
    }
}

/// Puts back what this tool changed. It's there only when there is something to put back, always at the right.
private struct ResetButton: View {
    let action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .bold)).frame(height: 15)
                    Text("Reset").font(Theme.small).lineLimit(1)
                }
                .foregroundStyle(Theme.caramel)
                .fingertip()
            }
            .buttonStyle(.press)
            .accessibilityLabel("Reset this tool")
            .accessibilityHint("Puts it back to how the photo was taken")
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

// MARK: - Film

struct FilmTool: View {
    let item: RollItem
    @Binding var edit: FrameEdit
    let rested: Bool
    let recipe: DevelopOptions?
    /// The film it was taken on.
    let first: String?
    let use: (String) -> Void
    let apply: () -> Void
    let reset: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.xs) {
            PhotoFilmStrip(item: item, on: edit.stockID, rested: rested, recipe: recipe, first: first, use: use)
            HStack(spacing: Space.m) {
                LookSlider(title: "Strength", value: $edit.strength, range: 0...1, label: LookLabels.percent) { apply() }
                ResetButton(action: reset)
            }
            .frame(height: Space.target)
            .padding(.horizontal, Space.edge)
            .animation(Motion.quiet, value: reset == nil)
        }
    }
}

/// This photo on every film in the camera, and on the ones it has been on. The pictures come once the page has come to rest, one at a time, only for the films in sight.
struct PhotoFilmStrip: View {
    @Environment(AppModel.self) private var model
    let item: RollItem
    let on: String
    let rested: Bool
    let recipe: DevelopOptions?
    /// The film it was taken on.
    let first: String?
    let use: (String) -> Void

    @State private var samples = FilmSamples()
    @State private var inSight: Set<String> = []
    @ScaledMetric(relativeTo: .caption2) private var type = 1.0
    @State private var row: CGFloat = 0

    /// The camera's films fit side by side. With large type they can't: then each is wide enough to read, and two and a half are in sight.
    static func tile(in row: CGFloat, type: CGFloat) -> CGFloat {
        let n = CGFloat(FilmStock.camera.count), share = ((row - 2 * Space.edge - (n - 1) * Space.s) / n).rounded(.down)
        return share >= 58 * max(1, type) ? min(share, 100 * max(1, type)) : min(100 * type, max(100, row / 2.6))
    }

    private struct Wanted: Equatable { let photo: RollItem?, films: Set<String>, busy: Bool }

    var body: some View {
        let films = FilmStock.choices(also: [first, item.stockID, on].compactMap(\.self)), width = Self.tile(in: row, type: type)
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Space.s) {
                    ForEach(films) { film in
                        tile(film, width: width)
                            .id(film.id)
                            .onAppear { inSight.insert(film.id) }
                            .onDisappear { inSight.remove(film.id) }
                    }
                }
                .padding(.horizontal, Space.edge)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled()                               // a box that hops isn't cut off
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { row = $0 }
            .onAppear { proxy.scrollTo(on, anchor: .center) }
            .onChange(of: item.id) { proxy.scrollTo(on, anchor: .center) }
            .onChange(of: on) { was, _ in
                // From nothing, as the photo is opened, it's simply there.
                withAnimation(films.contains { $0.id == was } ? Motion.glide : nil) { proxy.scrollTo(on, anchor: .center) }
            }
        }
        .task(id: item.id) {
            // Swiped on while editing: this photo at once, and then on each film. Never the last one's pictures, nor the boxes.
            guard item.hasNegative, let small = await model.roll.thumbnail(for: item), !Task.isCancelled else { return }
            samples.wait(for: item, plain: small)
        }
        .task(id: Wanted(photo: rested ? item : nil, films: inSight, busy: model.isDeveloping(item.id))) {
            // Never in the way of the photo itself.
            guard rested, let recipe, item.hasNegative, !model.isDeveloping(item.id) else { return }
            let sight = films.filter { inSight.contains($0.id) }
            for film in sight.filter({ $0.id == on }) + sight.filter({ $0.id != on }) {
                if Task.isCancelled { return }
                await samples.print(film, on: item, recipe: recipe, strength: 1)
            }
        }
    }

    private func tile(_ film: FilmStock, width: CGFloat) -> some View {
        let chosen = film.id == on
        return Button {
            Feedback.selection()
            use(film.id)
        } label: {
            // The same tile from the start: only what's in it comes in later.
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .overlay { FilmPicture(film: film, samples: samples) }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .chosenRing(chosen, radius: Radius.s)
                Text(film.name).font(Theme.small).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(chosen ? Theme.caramel : Theme.label)
            }
            .frame(width: width)
            .padding(.top, 4)                                   // room for the frame round the chosen one
            .padding(.bottom, 2)
            .animation(Motion.quiet, value: chosen)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press(.print))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(film.displayName)
        .accessibilityHint(film.blurb)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { use(film.id) }
    }
}

// MARK: - Light

struct LightTool: View {
    @Binding var push: Double
    let reset: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.xs) {
            VStack(spacing: 1) {
                Text(Self.title(push)).font(Theme.heading).foregroundStyle(push == 0 ? Theme.label : Theme.caramel)
                Text(Self.note(push)).font(Theme.note).foregroundStyle(Theme.soft)
            }
            .lineLimit(1)
            .contentTransition(.identity).animation(nil, value: push)          // the words go with the wheel: faded, a quick turn left them in a smear
            .frame(maxWidth: .infinity, minHeight: Space.target)
            .accessibilityHidden(true)                          // the dial says it
            .overlay(alignment: .trailing) {
                ResetButton(action: reset).animation(Motion.quiet, value: reset == nil)
            }
            .padding(.horizontal, Space.edge)
            ExposureDial(value: $push).frame(maxHeight: 76)
        }
    }

    static func title(_ push: Double) -> String {
        abs(push) < 0.01 ? "As shot" : push > 0 ? "Brighter +\(stops(push))" : "Darker −\(stops(push))"
    }
    static func note(_ push: Double) -> String {
        abs(push) < 0.01 ? "Slide for more or less light" : "\(push > 0 ? "Pushed" : "Pulled") \(stops(push)) stop\(abs(push) > 1.01 ? "s" : "")"
    }
    /// Thirds of a stop, as on a camera: 1⅓.
    static func stops(_ v: Double) -> String {
        let thirds = Int((abs(v) * 3).rounded()), whole = thirds / 3
        let part = ["", "⅓", "⅔"][thirds % 3]
        return whole == 0 && thirds > 0 ? part : part.isEmpty ? "\(whole)" : "\(whole)\u{200A}\(part)"   // a hair space: they touch otherwise
    }
}

// MARK: - Effects

/// Grain, flare and what's put on this photo (new photos take grain and flare from the camera's options).
struct EffectsTool: View {
    @Binding var edit: FrameEdit
    let apply: () -> Void
    let reset: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.xs) {
            LookSlider(title: "Grain", value: $edit.grain, range: 0...2, step: 0.25, label: LookLabels.grain) { apply() }
                .frame(height: Space.target)
                .padding(.horizontal, Space.edge)
            LookSlider(title: "Flare", value: $edit.flare, range: 0...1.5, step: 0.1, label: LookLabels.flare) { apply() }
                .frame(height: Space.target)
                .padding(.horizontal, Space.edge)
            HStack(spacing: Space.xs) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        LookChip(title: "Halation", on: edit.halation) { edit.halation.toggle(); apply() }
                        LookChip(title: "Dust", on: edit.dust) { edit.dust.toggle(); apply() }
                        LookChip(title: edit.leak == 0 ? "Leak" : edit.leak < 0.75 ? "Soft leak" : "Strong leak", on: edit.leak > 0) {
                            edit.leak = edit.leak == 0 ? 0.5 : edit.leak < 0.75 ? 1 : 0; apply()
                        }
                        .accessibilityLabel("Light leak").accessibilityValue(edit.leak == 0 ? "Off" : edit.leak < 0.75 ? "Soft" : "Strong")
                        LookChip(title: "Date", on: edit.dateStamp) { edit.dateStamp.toggle(); apply() }.accessibilityLabel("Date stamp")
                    }
                    .padding(.leading, Space.edge).padding(.trailing, reset == nil ? Space.edge : Space.xs)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                if reset != nil { ResetButton(action: reset).padding(.trailing, Space.edge) }
            }
            .frame(height: Space.target)
            .animation(Motion.quiet, value: reset == nil)
        }
    }
}

// MARK: - Lab

/// The scanner, shown on this photo, and how old the film was.
struct LabTool: View {
    let item: RollItem
    @Binding var edit: FrameEdit
    let rested: Bool
    /// The settings the photo is printed with: what the scanners' pictures start from.
    let print: FrameEdit?
    let recipe: DevelopOptions?
    let apply: () -> Void
    let reset: (() -> Void)?

    @Environment(AppModel.self) private var model
    @State private var pictures: [ScannerLook?: UIImage] = [:]
    /// The photo as it is, shown dimly until the scanners' pictures are ready.
    @State private var asIs: UIImage?
    private struct Wanted: Equatable { let photo: RollItem? }

    var body: some View {
        VStack(spacing: Space.xs) {
            HStack(alignment: .top, spacing: Space.s) {
                ForEach([nil] + ScannerLook.allCases.map(Optional.some), id: \.self) { s in tile(s) }
            }
            .padding(.top, 3)
            HStack(spacing: Space.m) {
                LookSlider(title: "Expired", value: $edit.expired, range: 0...1, label: { $0 < 0.01 ? "Fresh" : LookLabels.percent($0) }) { apply() }
                ResetButton(action: reset)
            }
            .frame(height: Space.target)
            .animation(Motion.quiet, value: reset == nil)
        }
        .padding(.horizontal, Space.edge)
        .onChange(of: item.id) { pictures = [:]; asIs = nil }
        .task(id: item) { asIs = await model.roll.thumbnail(for: item, maxPixel: 330) }
        .task(id: Wanted(photo: rested ? item : nil)) {
            guard rested, let recipe, var e = print, item.hasNegative, let film = e.film(for: item, recipe: recipe) else { return }
            e.border = .none; e.dateStamp = false
            for s in [nil] + ScannerLook.allCases.map(Optional.some) {
                e.scanner = s
                guard let made = await QuickRoom.thumbnail(QuickPrint(e, of: item, recipe: recipe, stock: film)) else { return }
                pictures[s] = made
            }
        }
    }

    private func tile(_ s: ScannerLook?) -> some View {
        let on = edit.scanner == s
        return Button {
            Feedback.selection(); edit.scanner = s; apply()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Theme.panel
                    .overlay {
                        if let p = pictures[s] { Image(uiImage: p).resizable().scaledToFill().transition(.opacity) }
                        else if let asIs { Image(uiImage: asIs).resizable().scaledToFill().opacity(0.3).transition(.opacity) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .chosenRing(on, radius: Radius.s)
                    .animation(Motion.fade, value: pictures[s] == nil)
                Text(s?.label ?? "Plain scan").font(Theme.small).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Theme.caramel : Theme.label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.map { "\($0.label) scanner" } ?? "Plain scan")
        .accessibilityHint(s == .frontier ? "Punchier and warmer" : s == .noritsu ? "Softer and cooler" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { edit.scanner = s; apply() }
    }
}

// MARK: - Lens

/// Portrait blur, for frames with a depth map: lens character, how much blur, and where focus sits.
struct LensTool: View {
    @Binding var edit: FrameEdit
    /// The lens that comes on when blur or focus is moved without one.
    let standard: PortraitLens
    let focusByItself: () -> Void
    let apply: () -> Void
    let reset: (() -> Void)?

    /// Moving a slider puts a lens on: without one it wouldn't do anything.
    private func with(_ path: WritableKeyPath<FrameEdit, Double>) -> Binding<Double> {
        Binding(get: { edit[keyPath: path] }, set: { v in
            var e = edit
            e[keyPath: path] = v; e.lens = e.lens ?? standard
            edit = e
        })
    }

    var body: some View {
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.s) {
                ForEach([nil] + PortraitLens.allCases.map(Optional.some), id: \.self) { l in
                    PictureChip(title: l?.label ?? "Off", on: edit.lens == l, wide: true) { edit.lens = l; apply() } picture: { BlurPicture(lens: l) }
                        .accessibilityLabel(l.map { "\($0.label) lens" } ?? "No blur")
                }
                ResetButton(action: reset)
            }
            .frame(height: Space.target)
            .animation(Motion.quiet, value: reset == nil)
            LookSlider(title: "Blur", value: with(\.blur), range: 0.1...1, label: { edit.lens == nil ? "Off" : LookLabels.percent($0) }) { apply() }
                .frame(height: Space.target)
            HStack(spacing: Space.m) {
                LookSlider(title: "Focus", value: with(\.focus), range: 0...1, label: Self.distance) { apply() }
                LookChip(title: "Auto", on: false, action: focusByItself)
                    .accessibilityLabel("Focus by itself")
            }
            .frame(height: Space.target)
        }
        .padding(.horizontal, Space.edge)
    }

    static func distance(_ focus: Double) -> String { focus < 0.2 ? "Far" : focus < 0.45 ? "Behind" : focus < 0.7 ? "Middle" : "Near" }
}

// MARK: - Crop

/// What's cut from the negative: its shape, which way up it is, and that it's level. Where and how close is chosen on the photo itself (`CropOverlay`).
struct CropTool: View {
    @Binding var edit: FrameEdit
    let negativeSize: CGSize?
    /// It has, or had, a border of its own: that can be taken off here. New ones go round a copy, when a photo is shared.
    let bordered: Bool
    let apply: () -> Void
    let reset: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.xs) {
            shapes.frame(maxHeight: 76)
            HStack(spacing: Space.s) {
                Button {
                    Feedback.click(.whole)
                    edit.framing.turns = (edit.framing.turns + 3) % 4
                    apply()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "rotate.left").font(.system(size: 15, weight: .bold)).frame(height: 17)
                        Text("Turn").font(Theme.small).lineLimit(1)
                    }
                    .foregroundStyle(Theme.label)
                    .fingertip()
                }
                .buttonStyle(.press)
                .accessibilityLabel("Turn the photo")
                .accessibilityHint("A quarter turn to the left")
                .accessibilityValue(["Upright", "On its right side", "Upside down", "On its left side"][((edit.framing.turns % 4) + 4) % 4])
                .frame(width: 48)
                TiltDial(value: tilt).frame(maxWidth: .infinity)
                // Its place is kept: the middle of the wheel stays the middle of the screen.
                ZStack { ResetButton(action: reset) }.frame(width: 48)
            }
            .frame(height: 52)
            .padding(.horizontal, Space.edge)
            .animation(Motion.quiet, value: reset == nil)
        }
    }

    @ViewBuilder private var shapes: some View {
        let all = [nil] + AspectRatio.allCases.map(Optional.some)
        if bordered {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(all, id: \.self) { shape($0).frame(width: 58) }
                    Rectangle().fill(Theme.dim.opacity(0.5)).frame(width: 1, height: 36).padding(.horizontal, 2)
                    ForEach(FrameStyle.allCases) { f in
                        PictureChip(title: f == .none ? "Plain" : f.label, on: edit.border == f) { edit.border = f; apply() } picture: { BorderPicture(border: f) }
                            .frame(width: 58)
                            .accessibilityLabel(f == .none ? "No border" : "\(f.label) border")
                    }
                }
                .padding(.horizontal, Space.edge)
            }
        } else {
            HStack(spacing: 6) { ForEach(all, id: \.self) { shape($0) } }.padding(.horizontal, Space.edge)
        }
    }

    /// Pressed again, a shape that isn't square lies down, or stands up.
    private func shape(_ a: AspectRatio?) -> some View {
        let on = edit.aspect == a, stands = a != nil && a != .r1x1, crop = on ? edit.framing : FreeCrop(turns: edit.framing.turns)
        return PictureChip(title: a.map { $0 == .pano ? "XPan" : $0.label } ?? "Full", on: on) {
            let old = edit.aspect
            if on && !stands && (a != nil || edit.framing.zoom == 1) { return }
            var e = edit
            e.framing = edit.framing.keepingPlace(on: negativeSize, from: old, to: a) { c in
                if on, stands { c.sideways.toggle() } else if a == nil { c.sideways = false; c.zoom = 1; c.x = 0; c.y = 0 }
            }
            e.aspect = a
            edit = e; apply()
        } picture: {
            CropPicture(negative: negativeSize ?? CGSize(width: 3, height: 4), aspect: a, crop: crop, on: on)
        }
        .overlay(alignment: .topTrailing) {
            if on, stands {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.caramel).padding(5)
                    .allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
            }
        }
        .animation(Motion.fade, value: on)
        .accessibilityLabel(a.map { "Crop \($0 == .pano ? "XPan, very wide" : $0.rawValue.replacingOccurrences(of: ":", with: " to "))" } ?? "Whole negative")
        .accessibilityHint(on && stands ? "Turns the shape on its side" : "")
    }

    private var tilt: Binding<Double> {
        Binding { edit.framing.tilt } set: { new in
            edit.framing = edit.framing.keepingPlace(on: negativeSize, from: edit.aspect, to: edit.aspect) { $0.tilt = new }
        }
    }
}

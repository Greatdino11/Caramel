import SwiftUI

/// The gestures worth knowing, each with a small moving drawing of itself.
enum LatentGesture: String, CaseIterable, Identifiable {
    case volume, flip, lock, split, pinch, dial, compare, plain, close
    var id: Self { self }

    static let camera: [LatentGesture] = [.volume, .flip, .lock, .split, .pinch, .dial, .compare]
    static let photos: [LatentGesture] = [.plain, .close]

    /// What you get, then how.
    var title: String {
        switch self {
        case .volume: "Take a photo"
        case .flip: "Switch cameras"
        case .lock: "Lock focus and light"
        case .split: "Split focus and light"
        case .pinch: "Change lens"
        case .dial: "Brighter or darker"
        case .compare: "Compare the films"
        case .plain: "See it without the film"
        case .close: "Put the photo away"
        }
    }
    var how: String {
        switch self {
        case .volume: "Press a volume button"
        case .flip: "Double-tap the view"
        case .lock: "Hold the view. Tap to let go"
        case .split: "Tap with two fingers, then drag either mark"
        case .pinch: "Pinch the view"
        case .dial: "Press Exposure, then turn the dial"
        case .compare: "Swipe up on the films"
        case .plain: "Hold the photo"
        case .close: "Pull it down"
        }
    }

    /// The moment that says the most when it isn't moving, and where it starts and ends when it is.
    var still: Double {
        switch self {
        case .volume: 0.33
        case .flip: 0.31
        case .lock: 0.52
        case .split: 0.72
        case .pinch: 0.55
        case .dial: 0.60
        case .compare: 0.60
        case .plain: 0.42
        case .close: 0.40
        }
    }
    static let seconds = 3.2
}

/// One gesture, drawn. Moves while `playing`, from its still picture round to it again.
struct GestureDrawing: View {
    let gesture: LatentGesture
    var playing = false
    @State private var began = Date.distantPast

    var body: some View {
        TimelineView(.animation(paused: !playing)) { time in
            let gone = playing ? max(0, time.date.timeIntervalSince(began)) : 0
            let t = (gesture.still + gone / LatentGesture.seconds).truncatingRemainder(dividingBy: 1)
            Canvas { ctx, size in GestureArt.draw(gesture, ctx, size, t) }
        }
        .onChange(of: playing, initial: true) { if playing { began = .now } }
        .accessibilityHidden(true)
    }
}

/// A dark phone, cream fingers, and on the screen what the app shows there.
enum GestureArt {
    /// The phone's edge, where the light catches it, and its buttons.
    private static let edge = Color(red: 0.33, green: 0.31, blue: 0.292), key = Color(red: 0.47, green: 0.44, blue: 0.415)

    /// 0 up to `a`, 1 from `b`, eased between.
    private static func ease(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = min(1, max(0, (t - a) / (b - a)))
        return x * x * (3 - 2 * x)
    }
    /// Up between `a` and `b`, down between `c` and `d`.
    private static func during(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { ease(t, a, b) * (1 - ease(t, c, d)) }

    /// Every drawing starts and ends (t 0 and 1) with nothing happening, so it can go round.
    static func draw(_ gesture: LatentGesture, _ context: GraphicsContext, _ size: CGSize, _ t: Double) {
        var ctx = context
        // Drawn 112 high, whatever the size.
        let k = size.height / 112, w = size.width / k, mid = w / 2
        ctx.scaleBy(x: k, y: k)
        let view = CGRect(x: mid - 40, y: 3, width: 80, height: 106)
        switch gesture {
        case .volume:
            let press = during(t, 0.22, 0.30, 0.40, 0.48)
            phone(ctx, mid, pressed: press)
            SceneArt.draw(ctx, in: view)
            ctx.fill(Path(view), with: .color(.black.opacity(during(t, 0.36, 0.375, 0.40, 0.46))))
            finger(ctx, CGPoint(x: mid - 66 + 5 * press - 14 * (1 - during(t, 0.08, 0.22, 0.52, 0.7)), y: 40), during(t, 0.08, 0.2, 0.55, 0.7), pressed: press)

        case .flip:
            phone(ctx, mid)
            let one = during(t, 0.14, 0.18, 0.21, 0.25), two = during(t, 0.27, 0.31, 0.34, 0.40)
            let turn = ease(t, 0.38, 0.58), back = during(t, 0.90, 0.95, 0.96, 1)
            let width = abs(cos(turn * .pi))
            var side = ctx
            side.translateBy(x: mid, y: 0); side.scaleBy(x: max(0.02, width), y: 1); side.translateBy(x: -mid, y: 0)
            if turn < 0.5 || t > 0.955 { SceneArt.draw(side, in: view) } else { face(side, view) }
            side.fill(Path(view), with: .color(.black.opacity(max(sin(turn * .pi) * 0.6, back))))
            ripple(ctx, CGPoint(x: mid + 10, y: 66), ease(t, 0.18, 0.36)); ripple(ctx, CGPoint(x: mid + 10, y: 66), ease(t, 0.31, 0.50))
            finger(ctx, CGPoint(x: mid + 10, y: 66), max(during(t, 0.06, 0.14, 0.40, 0.50), 0), pressed: max(one, two))

        case .lock:
            phone(ctx, mid)
            SceneArt.draw(ctx, in: view)
            let at = CGPoint(x: mid + 8, y: 60), there = during(t, 0.18, 0.24, 0.92, 0.98), size = 46 - 16 * ease(t, 0.18, 0.34)
            reticle(ctx, at, size, there)
            tag(ctx, "Locked", CGPoint(x: mid, y: 16), during(t, 0.40, 0.46, 0.92, 0.98))
            finger(ctx, at, during(t, 0.06, 0.16, 0.58, 0.68), pressed: during(t, 0.12, 0.18, 0.56, 0.62))

        case .split:
            phone(ctx, mid)
            SceneArt.draw(ctx, in: view)
            let apart = ease(t, 0.26, 0.40), drag = ease(t, 0.54, 0.72), there = during(t, 0.22, 0.30, 0.92, 0.98)
            let focus = CGPoint(x: mid - 6 - 13 * apart, y: 68 + 4 * apart), light = CGPoint(x: mid + 6 + 11 * apart, y: 68 - 6 * apart - 20 * drag)
            ctx.fill(Path(view), with: .color(.black.opacity(0.28 * drag * (1 - ease(t, 0.92, 0.98)))))
            reticle(ctx, focus, 26, there)
            sun(ctx, light, there)
            let two = during(t, 0.06, 0.14, 0.26, 0.36), pressed = during(t, 0.12, 0.17, 0.24, 0.30)
            finger(ctx, CGPoint(x: mid - 14, y: 70), two, pressed: pressed); finger(ctx, CGPoint(x: mid + 16, y: 66), two, pressed: pressed)
            finger(ctx, CGPoint(x: light.x + 3, y: light.y + 5), during(t, 0.46, 0.54, 0.80, 0.88), pressed: during(t, 0.50, 0.54, 0.76, 0.82))

        case .pinch:
            phone(ctx, mid)
            let zoom = 1 + 0.9 * during(t, 0.20, 0.55, 0.90, 1), spread = 11 + 21 * ease(t, 0.20, 0.55)
            var close = ctx
            close.clip(to: Path(view))
            close.translateBy(x: mid - 8, y: 64); close.scaleBy(x: zoom, y: zoom); close.translateBy(x: -(mid - 8), y: -64)
            SceneArt.draw(close, in: view)
            tag(ctx, zoom > 1.45 ? "2×" : "1×", CGPoint(x: mid, y: 97), 1, on: false)
            let down = during(t, 0.06, 0.16, 0.66, 0.78), pressed = during(t, 0.12, 0.18, 0.62, 0.68)
            finger(ctx, CGPoint(x: mid - spread * 0.7, y: 56 + spread * 0.7), down, pressed: pressed)
            finger(ctx, CGPoint(x: mid + spread * 0.7, y: 56 - spread * 0.7), down, pressed: pressed)

        case .dial:
            let turned = during(t, 0.22, 0.58, 0.88, 0.98), top = CGRect(x: mid - 50, y: -58, width: 100, height: 126)
            body(ctx, mid)
            SceneArt.draw(ctx, in: top)
            ctx.fill(Path(top), with: .color(.white.opacity(0.26 * turned)))
            let wheel = CGRect(x: mid - 46, y: 77, width: 92, height: 27), round = Path(roundedRect: wheel, cornerRadius: 9, style: .continuous)
            ctx.fill(round, with: .linearGradient(Gradient(colors: [Theme.panel, Theme.raised, Theme.panel]), startPoint: CGPoint(x: wheel.minX, y: 0), endPoint: CGPoint(x: wheel.maxX, y: 0)))
            ctx.stroke(round, with: .color(Theme.line), lineWidth: 0.8)
            var dial = ctx
            dial.clip(to: round)
            for i in -14...14 {
                let x = Double(i) * 6.5 - turned * 39, whole = i % 3 == 0, fade = max(0, 1 - pow(abs(x) / 47, 2))
                dial.fill(Path(roundedRect: CGRect(x: mid + x - 0.6, y: 104 - (whole ? 15 : 9), width: 1.3, height: whole ? 11 : 5), cornerRadius: 0.65), with: .color(Theme.cream.opacity((whole ? 0.85 : 0.45) * fade)))
            }
            var mark = Path(); mark.move(to: CGPoint(x: mid - 4, y: 70.5)); mark.addLine(to: CGPoint(x: mid + 4, y: 70.5)); mark.addLine(to: CGPoint(x: mid, y: 75.5)); mark.closeSubpath()
            ctx.fill(mark, with: .color(Theme.caramel))
            finger(ctx, CGPoint(x: mid + 26 - 46 * ease(t, 0.22, 0.58), y: 92), during(t, 0.08, 0.18, 0.66, 0.76), pressed: during(t, 0.14, 0.20, 0.62, 0.68))

        case .compare:
            let up = during(t, 0.24, 0.52, 0.86, 0.98)
            body(ctx, mid)
            SceneArt.draw(ctx, in: CGRect(x: mid - 50, y: -62, width: 100, height: 126))
            chips(ctx, mid, 72)
            // The page: the photo on each film.
            let y = 116 - 98 * up, drawer = CGRect(x: mid - 50, y: y, width: 100, height: 120)
            ctx.fill(Path(roundedRect: drawer, cornerRadius: 12, style: .continuous), with: .color(Theme.panel))
            ctx.fill(Path(roundedRect: CGRect(x: mid - 8, y: y + 5, width: 16, height: 2), cornerRadius: 1), with: .color(Theme.dim))
            let looks: [(film: Double, tint: Color)] = [(1, Color(red: 0.92, green: 0.66, blue: 0.24)), (0.6, Color(red: 0.36, green: 0.62, blue: 0.70)),
                                                        (0.3, Color(red: 0.16, green: 0.36, blue: 0.28)), (0.1, .clear)]
            for (i, look) in looks.enumerated() {
                let r = CGRect(x: mid - 43 + Double(i % 2) * 45, y: y + 13 + Double(i / 2) * 45, width: 41, height: 41), box = Path(roundedRect: r, cornerRadius: 6, style: .continuous)
                var inside = ctx
                inside.clip(to: box)
                SceneArt.draw(inside, in: r, film: look.film)
                inside.fill(box, with: .color(look.tint.opacity(0.3)))
                if i == 0 { ctx.stroke(box, with: .color(Theme.caramel), lineWidth: 1.6) }
            }
            let swipe = ease(t, 0.18, 0.46)
            trail(ctx, from: CGPoint(x: mid + 14, y: 88), to: CGPoint(x: mid + 14, y: 88 - 46 * swipe), during(t, 0.18, 0.28, 0.46, 0.58))
            finger(ctx, CGPoint(x: mid + 14, y: 88 - 46 * swipe), during(t, 0.06, 0.14, 0.46, 0.56), pressed: during(t, 0.12, 0.17, 0.44, 0.50))

        case .plain:
            let bare = during(t, 0.20, 0.32, 0.62, 0.74), at = CGPoint(x: mid + 6, y: 70)
            body(ctx, mid)
            SceneArt.draw(ctx, in: view.insetBy(dx: -4, dy: 0), film: 1 - bare)
            finger(ctx, at, during(t, 0.06, 0.16, 0.64, 0.74), pressed: during(t, 0.13, 0.19, 0.60, 0.66))

        case .close:
            body(ctx, mid)
            // The roll behind: the photo goes back to its place.
            let pull = ease(t, 0.18, 0.46), land = ease(t, 0.52, 0.68), open = ease(t, 0.88, 0.99)
            let cell = CGRect(x: mid - 16, y: 40, width: 32, height: 32), full = view.insetBy(dx: -4, dy: 0)
            for row in 0..<4 { for col in 0..<3 {
                let r = CGRect(x: mid - 50 + Double(col) * 34, y: -28 + Double(row) * 34 + 0, width: 32, height: 32)
                guard !(row == 2 && col == 1) else { continue }
                ctx.fill(Path(r), with: .color(Theme.cream.opacity(0.08 + 0.05 * Double((row * 2 + col) % 3))))
            } }
            var veil = ctx; veil.opacity = 1
            veil.fill(Path(CGRect(x: mid - 52, y: -2, width: 104, height: 116)), with: .color(Theme.surround.opacity(max(1 - pull * 0.65 - land, open) )))
            let held = CGRect(x: full.minX + 13 * pull + 4 * pull, y: full.minY + 34 * pull, width: full.width * (1 - 0.32 * pull), height: full.height * (1 - 0.32 * pull))
            var now = lerp(held, cell, land)
            now = lerp(now, full, open)
            // Cut to a square by the time it lands, as the roll shows it.
            var photo = ctx
            photo.clip(to: Path(roundedRect: now, cornerRadius: 2 + 3 * pull * (1 - land)))
            let tall = CGRect(x: now.minX, y: now.midY - now.width * full.height / full.width / 2, width: now.width, height: now.width * full.height / full.width)
            SceneArt.draw(photo, in: tall, film: 1)
            let from = CGPoint(x: mid + 6, y: 42), to = CGPoint(x: mid + 6, y: 42 + 36 * pull)
            trail(ctx, from: from, to: to, during(t, 0.18, 0.28, 0.48, 0.58))
            finger(ctx, to, during(t, 0.06, 0.14, 0.48, 0.58), pressed: during(t, 0.12, 0.17, 0.46, 0.52))
        }
    }

    // MARK: pieces

    private static func lerp(_ a: CGRect, _ b: CGRect, _ k: Double) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * k, y: a.minY + (b.minY - a.minY) * k, width: a.width + (b.width - a.width) * k, height: a.height + (b.height - a.height) * k)
    }

    /// The phone round the view, seen close up: only its sides show.
    private static func phone(_ ctx: GraphicsContext, _ mid: Double, pressed: Double = 0) {
        for (y, h) in [(30.0, 19.0), (54, 19)] {
            let on = y == 30 ? pressed : 0
            ctx.fill(Path(roundedRect: CGRect(x: mid - 50.5 + 2 * on, y: y, width: 4, height: h), cornerRadius: 1.8), with: .color(on > 0.05 ? Theme.caramel : key))
        }
        ctx.fill(Path(CGRect(x: mid - 47, y: -10, width: 94, height: 140)), with: .color(edge))
        ctx.fill(Path(CGRect(x: mid - 45.5, y: -10, width: 91, height: 140)), with: .color(Theme.slot))
    }

    /// The same without its buttons, for what's lower on the screen.
    private static func body(_ ctx: GraphicsContext, _ mid: Double) {
        ctx.fill(Path(CGRect(x: mid - 53.5, y: -10, width: 107, height: 140)), with: .color(edge))
        ctx.fill(Path(CGRect(x: mid - 52, y: -10, width: 104, height: 140)), with: .color(Theme.body))
    }

    /// `there`: 0 away, 1 over the glass. `pressed`: 1 touching it.
    private static func finger(_ ctx: GraphicsContext, _ p: CGPoint, _ there: Double, pressed: Double) {
        guard there > 0.01 else { return }
        let r = 13.5 - 3 * pressed
        var ctx = ctx
        ctx.opacity = there
        let disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.drawLayer { shade in
            shade.addFilter(.shadow(color: .black.opacity(0.45), radius: 4 - 2 * pressed, y: 2 - pressed))
            shade.fill(disc, with: .color(Theme.cream.opacity(0.45 + 0.43 * pressed)))
        }
        ctx.stroke(disc, with: .color(Theme.cream), lineWidth: 1.3)
    }

    private static func ripple(_ ctx: GraphicsContext, _ p: CGPoint, _ k: Double) {
        guard k > 0, k < 1 else { return }
        let r = 11 + 15 * k
        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(Theme.cream.opacity(0.8 * (1 - k))), lineWidth: 1.4)
    }

    private static func trail(_ ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, _ there: Double) {
        guard there > 0.01, abs(a.y - b.y) > 1 else { return }
        var line = Path(); line.move(to: a); line.addLine(to: b)
        ctx.stroke(line, with: .linearGradient(Gradient(colors: [Theme.cream.opacity(0), Theme.cream.opacity(0.55 * there)]), startPoint: a, endPoint: b), style: StrokeStyle(lineWidth: 9, lineCap: .round))
    }

    private static func reticle(_ ctx: GraphicsContext, _ p: CGPoint, _ side: Double, _ there: Double) {
        ctx.stroke(Path(roundedRect: CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side), cornerRadius: 2.5), with: .color(Theme.caramel.opacity(there)), lineWidth: 1.6)
    }

    private static func sun(_ ctx: GraphicsContext, _ p: CGPoint, _ there: Double) {
        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24)), with: .color(Theme.caramel.opacity(there)), lineWidth: 1.6)
        var ctx = ctx; ctx.opacity = there
        ctx.draw(ctx.resolve(Text(Image(systemName: "sun.max.fill")).font(.system(size: 10, weight: .bold)).foregroundColor(Theme.caramel)), at: p)
    }

    private static func tag(_ ctx: GraphicsContext, _ text: String, _ p: CGPoint, _ there: Double, on: Bool = true) {
        guard there > 0.01 else { return }
        var ctx = ctx; ctx.opacity = there
        let words = ctx.resolve(Text(text).font(Theme.mono(7.5, .bold)).foregroundColor(on ? Theme.cocoa : Theme.cream)), size = words.measure(in: CGSize(width: 80, height: 20))
        ctx.fill(Path(roundedRect: CGRect(x: p.x - size.width / 2 - 5, y: p.y - 6.5, width: size.width + 10, height: 13), cornerRadius: 6.5), with: .color(on ? Theme.caramel : Theme.body.opacity(0.78)))
        ctx.draw(words, at: p)
    }

    /// The strip of films, each in its box.
    private static func chips(_ ctx: GraphicsContext, _ mid: Double, _ y: Double) {
        let boxes: [(ground: Color, art: [Color], speed: String)] = [
            (Color(red: 0.90, green: 0.73, blue: 0.38), [Color(red: 0.99, green: 0.88, blue: 0.62), Color(red: 0.56, green: 0.66, blue: 0.62), Color(red: 0.80, green: 0.42, blue: 0.30)], "200"),
            (Color(red: 0.42, green: 0.66, blue: 0.67), [Color(red: 0.80, green: 0.88, blue: 0.80), Color(red: 0.94, green: 0.70, blue: 0.44), Color(red: 0.24, green: 0.42, blue: 0.46)], "400"),
            (Color(red: 0.38, green: 0.52, blue: 0.42), [Color(red: 0.62, green: 0.74, blue: 0.76), Color(red: 0.86, green: 0.72, blue: 0.44), Color(red: 0.74, green: 0.36, blue: 0.30)], "400"),
            (Color(red: 0.72, green: 0.71, blue: 0.68), [Color(red: 0.42, green: 0.62, blue: 0.80), Color(red: 0.52, green: 0.62, blue: 0.34), Color(red: 0.86, green: 0.72, blue: 0.34)], "100")]
        for (i, film) in boxes.enumerated() {
            let r = CGRect(x: mid - 47.5 + Double(i) * 24.3, y: y, width: 22, height: 28)
            let box = Path(roundedRect: r, cornerRadius: 5, style: .continuous)
            var inside = ctx
            inside.clip(to: box)
            inside.fill(box, with: .color(film.ground))
            for (j, colour) in film.art.enumerated() {
                let q = r.width * (0.56 - 0.17 * Double(j))
                inside.fill(Path(ellipseIn: CGRect(x: r.maxX - q, y: r.maxY - q, width: 2 * q, height: 2 * q)), with: .color(colour))
            }
            inside.fill(Path(roundedRect: CGRect(x: r.minX + 4, y: r.minY + 5, width: 13, height: 2.4), cornerRadius: 1.2), with: .color(Theme.cocoa.opacity(0.7)))
            inside.draw(Text(film.speed).font(Theme.mono(8, .bold)).foregroundColor(Theme.cocoa), at: CGPoint(x: r.minX + 3.5, y: r.minY + 14), anchor: .leading)
        }
    }

    /// The other camera: whoever's holding it.
    private static func face(_ ctx: GraphicsContext, _ r: CGRect) {
        var ctx = ctx
        ctx.clip(to: Path(r))
        ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [Color(red: 0.56, green: 0.60, blue: 0.62), Color(red: 0.42, green: 0.44, blue: 0.46)]), startPoint: r.origin, endPoint: CGPoint(x: r.minX, y: r.maxY)))
        let skin = Color(red: 0.78, green: 0.62, blue: 0.52), hair = Color(red: 0.20, green: 0.16, blue: 0.14), c = r.midX
        ctx.fill(Path(ellipseIn: CGRect(x: c - 21, y: r.minY + 22, width: 42, height: 46)), with: .color(hair))
        ctx.fill(Path(roundedRect: CGRect(x: c - 7, y: r.minY + 62, width: 14, height: 20), cornerRadius: 5), with: .color(skin.opacity(0.9)))
        ctx.fill(Path(ellipseIn: CGRect(x: c - 34, y: r.minY + 76, width: 68, height: 60)), with: .color(Color(red: 0.24, green: 0.33, blue: 0.38)))
        ctx.fill(Path(ellipseIn: CGRect(x: c - 16, y: r.minY + 29, width: 32, height: 40)), with: .color(skin))
        for x in [-6.5, 6.5] { ctx.fill(Path(ellipseIn: CGRect(x: c + x - 1.5, y: r.minY + 46, width: 3, height: 3.6)), with: .color(hair)) }
        var smile = Path(); smile.move(to: CGPoint(x: c - 5, y: r.minY + 58)); smile.addQuadCurve(to: CGPoint(x: c + 5, y: r.minY + 58), control: CGPoint(x: c, y: r.minY + 62))
        ctx.stroke(smile, with: .color(hair.opacity(0.8)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    }
}

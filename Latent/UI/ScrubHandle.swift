import SwiftUI
import UIKit

/// The handle at the side of a long roll: drag it to run through the days, with the one you're at beside it. It's there while the roll moves.
final class ScrubHandle: UIView {
    static let size = CGSize(width: 44, height: 56)

    var moved: (CGFloat) -> Void = { _ in }
    var stepped: (Int) -> Void = { _ in }
    /// The roll is long enough to want it.
    var needed = false { didSet { if needed != oldValue { settle() } } }
    private(set) var held = false
    private var shown = false
    private var hiding: DispatchWorkItem?
    private var grabbedAt: CGFloat = 0
    private var day = ""

    private let grip = UIVisualEffectView(effect: ScrubHandle.glass())
    private let lines = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
    private let bubble = UIVisualEffectView(effect: ScrubHandle.glass())
    private let title = UILabel(), under = UILabel()

    /// Glass where the iPhone has it: photos go by underneath. Smoked enough for the words to be read over a white one, caramel while it's held.
    private static func glass(held: Bool = false) -> UIVisualEffect {
        guard #available(iOS 26, *) else { return UIBlurEffect(style: .systemThinMaterialDark) }
        let e = UIGlassEffect(style: .regular)
        e.tintColor = held ? UIColor(Theme.caramel).withAlphaComponent(0.9) : UIColor.black.withAlphaComponent(0.5)
        return e
    }

    private static func round(_ v: UIVisualEffectView, _ radius: CGFloat) {
        if #available(iOS 26, *) { v.cornerConfiguration = .corners(radius: .fixed(radius)) } else { v.layer.cornerRadius = radius }
    }

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        alpha = 0
        lines.tintColor = UIColor(Theme.label)
        lines.contentMode = .center
        for v in [grip, bubble] {
            if #unavailable(iOS 26) { v.clipsToBounds = true; v.layer.cornerCurve = .continuous; v.overrideUserInterfaceStyle = .dark }
            v.isUserInteractionEnabled = false; addSubview(v)
        }
        grip.contentView.addSubview(lines)
        for l in [title, under] { l.adjustsFontForContentSizeCategory = true; l.textAlignment = .right; bubble.contentView.addSubview(l) }
        title.font = Self.font(.subheadline, .bold); title.textColor = UIColor(Theme.label)
        under.font = Self.font(.caption2, .bold); under.textColor = UIColor(Theme.label)
        maximumContentSizeCategory = .accessibilityMedium
        bubble.alpha = 0
        let pan = UILongPressGestureRecognizer(target: self, action: #selector(dragged))
        pan.minimumPressDuration = 0
        addGestureRecognizer(pan)
        isAccessibilityElement = true
        accessibilityLabel = "Day"
        accessibilityTraits = .adjustable
        accessibilityHint = "Runs through the roll by day"
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        // Even digits, so that it doesn't twitch as the days go by.
        let digits = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight), round = digits.fontDescriptor.withDesign(.rounded)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: round.map { UIFont(descriptor: $0, size: size) } ?? digits)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w: CGFloat = held ? 34 : 26
        grip.frame = CGRect(x: bounds.maxX - w - 5, y: 4, width: w, height: bounds.height - 8)
        Self.round(grip, w / 2)
        lines.frame = grip.contentView.bounds
        let a = title.intrinsicContentSize, b = under.text == nil ? .zero : under.intrinsicContentSize
        let tw = min(240, max(a.width, b.width)), th = a.height + b.height + 20
        bubble.frame = CGRect(x: grip.frame.minX - tw - 40, y: bounds.midY - th / 2, width: tw + 28, height: th)
        Self.round(bubble, min(th / 2, 18))
        title.frame = CGRect(x: 14, y: 10, width: tw, height: a.height)
        under.frame = CGRect(x: 14, y: 10 + a.height, width: tw, height: b.height)
    }

    func place(y: CGFloat, in bounds: CGRect) {
        frame = CGRect(x: bounds.maxX - Self.size.width, y: y, width: Self.size.width, height: Self.size.height)
    }

    func say(_ day: String, name: String?) {
        let main = name ?? day, second = name == nil ? nil : day
        guard title.text != main || under.text != second else { return }
        self.day = [name, day].compactMap { $0 }.joined(separator: ", ")
        title.text = main; under.text = second
        setNeedsLayout()
    }

    func show(for seconds: Double) {
        hiding?.cancel()
        if !shown { shown = true; settle() }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.held else { return }
            self.shown = false; self.settle()
        }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func settle() {
        let visible = needed && (shown || UIAccessibility.isVoiceOverRunning)
        isUserInteractionEnabled = visible
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = visible ? 1 : 0 }
    }

    @objc private func dragged(_ g: UILongPressGestureRecognizer) {
        guard let board = superview else { return }
        let y = g.location(in: board).y
        switch g.state {
        case .began:
            held = true
            grabbedAt = y - frame.minY
            Feedback.lift()
            hold(true)
        case .changed: moved(y - grabbedAt)
        default:
            held = false
            Feedback.land()
            hold(false)
            show(for: 1.6)
        }
    }

    private func hold(_ on: Bool) {
        setNeedsLayout()
        UIView.animate(springDuration: Motion.isReduced ? 0.01 : 0.2, bounce: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = on ? 1 : 0
            if #available(iOS 26, *) { self.grip.effect = Self.glass(held: on) } else { self.grip.contentView.backgroundColor = on ? UIColor(Theme.caramel) : .clear }
            self.lines.tintColor = on ? UIColor(Theme.cocoa) : UIColor(Theme.label)
            self.layoutIfNeeded()
        }
    }

    override var accessibilityValue: String? { get { day } set {} }
    override var accessibilityFrame: CGRect { get { needed ? super.accessibilityFrame : .zero } set {} }
    override func accessibilityIncrement() { stepped(1) }
    override func accessibilityDecrement() { stepped(-1) }
}

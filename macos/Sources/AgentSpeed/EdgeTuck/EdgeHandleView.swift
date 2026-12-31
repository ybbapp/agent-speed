import AgentSpeedOrbModel
import AppKit
import SwiftUI

/// The handle of a tucked window (DESIGN 2, *Tuck into the edge*): a slim pill growing out of the screen edge, made of the
/// orb's own glass, with a live bar that still tells whether the agents run and how fast. Every part is a layer the
/// render server keeps and animates; the app draws no frames for it. To VoiceOver it is a button.
final class EdgeHandleView: NSView {
    /// Room for the shadow and the glow around the grown pill.
    static let margin: CGFloat = 12
    static let growDuration: TimeInterval = 0.12
    static let barLength: CGFloat = 28
    static let barWidth: CGFloat = 3
    private static let cornerRadius: CGFloat = 5
    /// The pill goes on this far past the edge, where its window ends and cuts it: only its inner corners show.
    private static let overhang: CGFloat = 8
    private static let tweenDuration: TimeInterval = 0.45

    var look = EdgeHandleLook() {
        didSet { if look != oldValue {
            applyLook()
            overlay.dark = look.dark
        } }
    }
    private(set) var reading = EdgeHandleReading.idle
    private(set) var isGrown = false
    var label: () -> String = { "" }
    /// A click on the handle.
    var onClick: (() -> Void)?
    /// The accessibility press.
    var onPress: (() -> Void)?
    /// The appearance turned dark (true) or light. The tucked window is off the screen and may not be told.
    var onAppearanceChange: ((Bool) -> Void)?

    private var edge = OrbDockedEdge.right
    /// The handle at rest, in the view.
    private var handle = CGRect.zero
    private let pill = CALayer()
    private let overlay = EdgeReadoutView()
    private let body = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let track = CALayer()
    private let fill = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let black = CGColor(gray: 0, alpha: 1)
        pill.shadowColor = black
        pill.shadowOffset = CGSize(width: 0, height: -1)
        pill.shadowRadius = 3
        for part in [body, rim] {
            part.startPoint = CGPoint(x: 0.5, y: 1)
            part.endPoint = CGPoint(x: 0.5, y: 0)
        }
        body.cornerRadius = Self.cornerRadius
        body.cornerCurve = .continuous
        body.masksToBounds = true
        rimMask.fillColor = nil
        rimMask.strokeColor = black
        rimMask.lineWidth = 1
        rimMask.contentsScale = 2
        rim.mask = rimMask
        pill.addSublayer(body)
        pill.addSublayer(rim)
        track.cornerRadius = Self.barWidth / 2
        fill.cornerRadius = Self.barWidth / 2
        fill.shadowOffset = .zero
        fill.shadowRadius = 4
        fill.opacity = 0
        for part in [pill, track, fill] { layer?.addSublayer(part) }
        addSubview(overlay)
        applyLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Place

    /// `handle` at rest, in the view, against `edge`.
    func place(_ handle: CGRect, at edge: OrbDockedEdge) {
        guard handle != self.handle || edge != self.edge else { return }
        self.handle = handle
        overlay.frame = handle
        overlay.edge = edge
        overlay.needsDisplay = true
        self.edge = edge
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bounds = CGRect(origin: .zero, size: pillFrame.size)
        body.frame = bounds
        rim.frame = bounds
        rimMask.frame = bounds
        rimMask.path = Self.outline(bounds.insetBy(dx: 0.5, dy: 0.5))
        pill.shadowPath = Self.outline(bounds)
        track.bounds = barBounds(length: Self.barLength)
        fill.removeAllAnimations()
        fill.bounds = barBounds(length: fillLength)
        arrange()
        CATransaction.commit()
    }

    /// Under the pointer the pill comes 4 pt further out, before the window does.
    func setGrown(_ grown: Bool, animated: Bool) {
        guard grown != isGrown else { return }
        isGrown = grown
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(Self.growDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        arrange()
        CATransaction.commit()
    }

    private func arrange() {
        pill.frame = pillFrame
        track.position = barCenter
        fill.position = barCenter
    }

    private var depth: CGFloat { isGrown ? EdgeTuckGeometry.grownDepth : EdgeTuckGeometry.depth }

    private var pillFrame: CGRect {
        let reach = EdgeTuckGeometry.grownDepth + Self.overhang
        return switch edge {
        case .left: CGRect(x: handle.minX + depth - reach, y: handle.minY, width: reach, height: handle.height)
        case .right: CGRect(x: handle.maxX - depth, y: handle.minY, width: reach, height: handle.height)
        case .top: CGRect(x: handle.minX, y: handle.maxY - depth, width: handle.width, height: reach)
        case .bottom: CGRect(x: handle.minX, y: handle.minY + depth - reach, width: handle.width, height: reach)
        }
    }

    private var barCenter: CGPoint {
        switch edge {
        case .left: CGPoint(x: handle.minX + depth / 2, y: handle.midY)
        case .right: CGPoint(x: handle.maxX - depth / 2, y: handle.midY)
        case .top: CGPoint(x: handle.midX, y: handle.maxY - depth / 2)
        case .bottom: CGPoint(x: handle.midX, y: handle.minY + depth / 2)
        }
    }

    private func barBounds(length: CGFloat) -> CGRect {
        edge.isVertical ? CGRect(x: 0, y: 0, width: Self.barWidth, height: length)
            : CGRect(x: 0, y: 0, width: length, height: Self.barWidth)
    }

    private static func outline(_ rect: CGRect) -> CGPath {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect).cgPath
    }

    // MARK: Look

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?(effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rimMask.contentsScale = window?.backingScaleFactor ?? 2
    }

    private func applyLook() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.colors = [look.bodyTop.cgColor, look.bodyBottom.cgColor]
        body.borderColor = look.outline.cgColor
        body.borderWidth = look.outlineWidth
        rim.colors = [look.rim.cgColor, look.rim.opacity(0).cgColor]
        rim.isHidden = look.increaseContrast
        pill.shadowOpacity = look.shadowOpacity
        CATransaction.commit()
        applyReading(animated: false)
    }

    // MARK: Live bar

    /// Shows a new reading; animated, the bar gets there in the render server, at most 30 frames a second.
    func show(_ reading: EdgeHandleReading, animated: Bool) {
        guard reading != self.reading else { return }
        self.reading = reading
        track.isHidden = reading.readout != nil
        fill.isHidden = reading.readout != nil
        overlay.readout = reading.readout
        applyReading(animated: animated)
    }

    /// The filled part, from the bar's centre outwards, in half points; a dot at least while the window is active.
    var fillLength: CGFloat {
        guard let heat = reading.heat else { return Self.barWidth }
        return max(Self.barWidth, (Self.barLength * CGFloat(heat) * 2).rounded() / 2)
    }

    private func applyReading(animated: Bool) {
        let active = reading.heat != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(track, "backgroundColor", (active ? look.track : look.idleBar).cgColor, animated: animated)
        set(fill, "opacity", active ? 1 : 0, animated: animated)
        set(fill, "bounds", NSValue(rect: barBounds(length: fillLength)), animated: animated)
        if let heat = reading.heat {
            let color = look.fill(heat).cgColor
            set(fill, "backgroundColor", color, animated: animated)
            fill.shadowColor = color
        }
        fill.shadowOpacity = reading.glows ? look.glowOpacity : 0
        CATransaction.commit()
    }

    private func set(_ layer: CALayer, _ key: String, _ value: Any, animated: Bool) {
        if animated {
            let tween = CABasicAnimation(keyPath: key)
            tween.fromValue = (layer.presentation() ?? layer).value(forKeyPath: key)
            tween.toValue = value
            tween.duration = Self.tweenDuration
            tween.timingFunction = CAMediaTimingFunction(name: .easeOut)
            tween.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
            layer.add(tween, forKey: key)
        } else {
            layer.removeAnimation(forKey: key)
        }
        layer.setValue(value, forKeyPath: key)
    }

    // MARK: Input and accessibility

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label() }
    override func accessibilityFrame() -> NSRect {
        window?.convertToScreen(convert(handle, to: nil)) ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}

private final class EdgeReadoutView: NSView {
    var edge = OrbDockedEdge.right
    var dark = true {
        didSet { needsDisplay = true }
    }
    var readout: EdgeTuck.Readout? {
        didSet { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var textColor: NSColor { dark ? .white : .black }

    override func draw(_ dirtyRect: NSRect) {
        guard let readout else { return }
        switch readout {
        case .value(let value):
            drawValue(value, in: bounds.insetBy(dx: 3, dy: 0))
        case .activity(let generating, let tools, _):
            let (left, right) = edge.isVertical
                ? bounds.divided(atDistance: bounds.height / 2, from: .maxYEdge)
                : bounds.divided(atDistance: bounds.width / 2, from: .minXEdge)
            drawCount(generating, symbol: "text.alignleft", color: dark ? .systemMint : .systemTeal, in: left)
            drawCount(tools, symbol: "wrench.fill", color: dark ? .systemYellow : .systemOrange, in: right)

        }
    }

    private func drawCount(_ count: Int, symbol: String, color: NSColor, in cell: CGRect) {
        let tint = count == 0 ? textColor.withAlphaComponent(0.65) : color
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [tint]))
        if edge.isVertical {
            icon?.draw(in: CGRect(x: cell.midX - 5, y: cell.midY + 3, width: 10, height: 10))
            drawValue(count > 99 ? "99+" : String(count), in: cell.insetBy(dx: 2, dy: 0).offsetBy(dx: 0, dy: -6))
            return
        }
        icon?.draw(in: CGRect(x: cell.minX + 5, y: cell.midY - 5, width: 10, height: 10))
        drawValue(count > 99 ? "99+" : String(count), in: cell.insetBy(dx: 2, dy: 0).divided(atDistance: 14, from: .minXEdge).remainder)
    }

    private func drawValue(_ value: String, in rect: CGRect) {
        let text = value as NSString
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: textColor,
        ]
        let width = max(1, rect.width)
        let natural = text.size(withAttributes: attributes).width
        if natural > width {
            attributes[.font] = NSFont.monospacedDigitSystemFont(ofSize: 12 * width / natural, weight: .semibold)
        }
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
    }
}

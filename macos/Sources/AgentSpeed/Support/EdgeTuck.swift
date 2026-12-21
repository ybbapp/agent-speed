import AgentSpeedOrbModel
import AppKit

/// Keeps the expanded window's placement independent of the small, screen-local edge handle.
@MainActor
final class EdgeTuck {
    static let foldDelay: TimeInterval = 1.5
    // AppKit may defer animation completion indefinitely on an offscreen window.
    static func duration(for panel: NSWindow, reduceMotion: Bool) -> TimeInterval {
        !reduceMotion && NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) ? 0.18 : 0
    }
    var readout = "–" {
        didSet {
            guard readout != oldValue else { return }
            (handle?.contentView as? EdgeHandleView)?.readout = readout
        }
    }
    var onChange: ((Bool) -> Void)?
    var containsContent: ((CGPoint) -> Bool)?
    private(set) var isFolded = false
    private(set) var handle: OrbPanel?
    private let tracker = OrbWindowPointerTracker()
    nonisolated(unsafe) private var wake: NSObjectProtocol?
    private var delay: Timer?
    private var bridge = CGRect.null
    private var overContent = false
    private var location: CGPoint = .zero
    var isBusy = false {
        didSet {
            if !isBusy { location = NSEvent.mouseLocation }
            update()
        }
    }

    private static func gap(_ edge: OrbDockedEdge, _ p: CGPoint, _ v: CGRect) -> CGFloat {
        switch edge {
        case .left: p.x - v.minX
        case .right: v.maxX - p.x
        case .top: v.maxY - p.y
        case .bottom: p.y - v.minY
        }
    }

    /// Prefer the closest edge before snapping, provided collision resolution kept it reachable.
    static func edge(raw: CGPoint, target: CGPoint, half: CGFloat, visible: CGRect) -> OrbDockedEdge? {
        let limit = half + OrbSnap.threshold
        return OrbDockedEdge.allCases.filter {
            gap($0, raw, visible) <= limit && gap($0, target, visible) <= limit
        }.min { gap($0, raw, visible) < gap($1, raw, visible) }
    }

    static func frame(edge: OrbDockedEdge, center: CGPoint, visible: CGRect) -> CGRect {
        let w = min(visible.width, 48)
        let h = min(visible.height, 22)
        var x = min(max(visible.minX, (center.x - w / 2).rounded()), visible.maxX - w)
        var y = min(max(visible.minY, (center.y - h / 2).rounded()), visible.maxY - h)
        switch edge {
        case .left: x = visible.minX
        case .right: x = visible.maxX - w
        case .top: y = visible.maxY - h
        case .bottom: y = visible.minY
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func configure(edge: OrbDockedEdge?, center: CGPoint, half: CGFloat, visible: CGRect,
                   panel: NSWindow, enabled: Bool) {
        guard enabled, let edge, !visible.isEmpty,
              Self.gap(edge, center, visible) <= half + OrbSnap.threshold else {
            cancelDelay()
            bridge = .null
            tracker.stop()
            setFolded(false)
            return
        }
        let tab = handle ?? OrbPanel()
        if handle == nil {
            handle = tab
            let view = EdgeHandleView()
            view.readout = readout
            tab.contentView = view
            tab.alphaValue = 1
            tab.ignoresMouseEvents = true
            tracker.onMove = { [weak self] point, plain in
                guard let self, plain else { return }
                self.pointer(at: point, overContent: !self.isFolded && (self.containsContent?(point) ?? self.overContent))
            }
            wake = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.bridge.isNull else { return }
                    self.cancelDelay()
                    let point = NSEvent.mouseLocation
                    self.pointer(at: point, overContent: !self.isFolded && (self.containsContent?(point) ?? self.overContent))
                }
            }
        }
        tab.level = panel.level
        tab.collectionBehavior = panel.collectionBehavior
        let frame = Self.frame(edge: edge, center: center, visible: visible)
        tab.setFrame(frame, display: true)
        // A hover corridor only: no transparent window between the handle and the body.
        bridge = frame.union(CGRect(x: center.x, y: center.y, width: 1, height: 1)).insetBy(dx: -3, dy: -3)
            .intersection(visible)
        location = NSEvent.mouseLocation
        update()
    }

    func pointer(at point: CGPoint, overContent: Bool) {
        location = point
        self.overContent = overContent
        update()
    }

    /// Draw towards the tab without moving the window, its hit region or its saved placement.
    func animate(host: NSView, center: CGPoint, folded: Bool, duration: TimeInterval) {
        guard let layer = host.layer else { return }
        guard duration > 0, let frame = handle?.frame, !bridge.isNull else {
            layer.removeAnimation(forKey: "tuck")
            return
        }
        let anchor = layer.anchorPoint
        let dx = frame.midX - center.x + (0.5 - anchor.x) * layer.bounds.width
        let dy = (frame.midY - center.y) * (host.isFlipped ? -1 : 1) + (0.5 - anchor.y) * layer.bounds.height
        let small = CATransform3DScale(CATransform3DMakeTranslation(dx * 0.88, dy * 0.88, 0), 0.12, 0.12, 1)
        let animation = CABasicAnimation(keyPath: "transform")
        let start = folded ? CATransform3DIdentity : small
        animation.fromValue = layer.animation(forKey: "tuck") == nil ? start : (layer.presentation()?.transform ?? start)
        animation.toValue = folded ? small : CATransform3DIdentity
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: folded ? .easeIn : .easeOut)
        layer.add(animation, forKey: "tuck")
    }

    private func update() {
        guard !bridge.isNull, !isBusy, let handle else { cancelDelay(); return }
        if isFolded {
            if handle.isOnActiveSpace && handle.frame.contains(location) { setFolded(false) }
            return
        }
        if bridge.contains(location) { tracker.start() } else { tracker.stop() }
        guard !overContent, !bridge.contains(location) else { cancelDelay(); return }
        guard delay == nil else { return }
        let timer = Timer(timeInterval: Self.foldDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.delay != nil else { return }
                self.delay = nil
                self.setFolded(true)
            }
        }
        delay = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    private func cancelDelay() {
        delay?.invalidate()
        delay = nil
    }

    private func setFolded(_ value: Bool) {
        guard value != isFolded else { return }
        isFolded = value
        if value {
            handle?.orderFrontRegardless()
            tracker.start()
        } else {
            tracker.stop()
            handle?.orderOut(nil)
        }
        onChange?(value)
        if !value { update() }
    }

    func close() {
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
        wake = nil
        cancelDelay()
        tracker.stop()
        bridge = .null
        handle?.close()
        handle = nil
        onChange = nil
        containsContent = nil
    }
}

private final class EdgeHandleView: NSView {
    var readout = "–" {
        didSet {
            setAccessibilityLabel(readout)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.12, green: 0.23, blue: 0.43, alpha: 1).setFill()
        capsule.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        capsule.stroke()
        let text = readout as NSString
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
        ]
        let width = max(1, bounds.width - 8)
        let natural = text.size(withAttributes: attributes).width
        if natural > width {
            attributes[.font] = NSFont.monospacedDigitSystemFont(ofSize: 12 * width / natural, weight: .semibold)
        }
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
    }
}

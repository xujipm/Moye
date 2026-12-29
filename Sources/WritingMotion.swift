import AppKit
import QuartzCore

@MainActor enum InkMotion {
    static var permitted: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    static var enabled: Bool { Prefs.writingMotion && permitted }

    static func fadeIn(_ view: NSView, duration: TimeInterval = 0.14) {
        guard enabled, let layer = view.layer, view.window?.isVisible == true else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.30
        fade.toValue = 1
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "moye.arrival")
    }
}

/// A click-through layer anchored to TextKit's true insertion point.
/// Only the tiny heel moves between characters. The bar remains exact.
@MainActor final class WritingMotion: NSView {
    private let nib = InkNib()
    private let tip = CAGradientLayer()
    private let wash = CAGradientLayer()
    private var previous: NSPoint?
    private var awaitingLayout = false
    private var heel: CGPoint?
    private var previousLength = 0
    private var lastInput = -Double.infinity
    private var generation = 0
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(false)
        isHidden = true
        layer = CALayer()
        wantsLayer = true
        wash.type = .radial
        wash.startPoint = CGPoint(x: 0.5, y: 0.5)
        wash.endPoint = CGPoint(x: 1, y: 1)
        wash.locations = [0, 0.48, 1]
        tip.startPoint = CGPoint(x: 0.5, y: 0)
        tip.endPoint = CGPoint(x: 0.5, y: 1)
        wash.opacity = 0
        tip.opacity = 0
        for item in [wash, nib.trail, tip, nib.mark] { layer?.addSublayer(item) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func cancel() {
        generation &+= 1
        previous = nil
        awaitingLayout = false
        suspend()
    }

    private func suspend() {
        nib.cancel()
        heel = nil
        tip.removeAllAnimations()
        wash.removeAllAnimations()
        lastInput = -.infinity
        isHidden = true
    }

    /// Selection changes can arrive before a line wrap has settled, or more
    /// than once for a single edit. Only the last one can leave an impression.
    func follow(_ writer: WritingView, after delay: TimeInterval = 0) {
        guard writer.window?.isKeyWindow == true, InkMotion.enabled,
            !writer.hasMarkedText(), writer.selectedRange().length == 0, writer.selectedRanges.count == 1
        else {
            cancel()
            return
        }
        generation &+= 1
        let ticket = generation
        awaitingLayout = false
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak writer] in
            guard let self, let writer, self.generation == ticket else { return }
            guard InkMotion.enabled, let window = writer.window, window.isKeyWindow,
                window.occlusionState.contains(.visible), !writer.isHiddenOrHasHiddenAncestor,
                !writer.inLiveResize, window.firstResponder === writer
            else {
                self.cancel()
                return
            }
            guard let rect = writer.insertionSite() else {
                self.cancel()
                self.awaitingLayout = true
                return
            }
            self.arrive(in: writer, at: rect, time: CACurrentMediaTime())
        }
    }

    // Offscreen text can have no firstRect at all. Keep the last document
    // point across scrolling, without invalidating a pending selection update.
    func viewportChanged(in writer: WritingView) {
        if let previous {
            if writer.visibleRect.contains(previous) {
                if isHidden { follow(writer) }
            } else if !isHidden {
                suspend()
            }
        } else if awaitingLayout {
            // Remeasure sparingly after an offscreen reflow or a chapter jump.
            follow(writer, after: 0.065)
        }
    }

    func realign(_ writer: WritingView) {
        cancel()
        if writer.window?.firstResponder === writer { follow(writer) }
    }

    func arrive(in writer: WritingView, at rect: NSRect, time: CFTimeInterval) {
        guard InkMotion.enabled, !writer.hasMarkedText(), writer.selectedRange().length == 0,
            writer.selectedRanges.count == 1, rect.height > 0
        else {
            cancel()
            return
        }
        let scale = writer.window?.backingScaleFactor ?? 2
        let x = (rect.minX * scale).rounded() / scale
        let point = NSPoint(x: x, y: rect.midY)
        let height = max(12, rect.height)
        let width = max(128, min(360, writer.fontSize * 17))
        let length = writer.textStorage?.length ?? 0
        let quiet = time - lastInput
        let rapidTyping = length != previousLength && quiet < 0.21
        previousLength = length
        if previous == point, !isHidden, bounds.size == CGSize(width: width, height: height * 2) { return }
        let newLine = previous.map { abs($0.y - point.y) > height * 0.55 } ?? true
        let landing = point.shifted(0, height * 0.5 - 0.75)
        // Key repeat can reverse a stroke before it lands. Pick up at
        // the displayed tip, not the destination of the unfinished glide.
        var prior = heel
        if prior != nil, nib.mark.animation(forKey: "glide") != nil,
            let live = nib.mark.presentation()?.position
        {
            let local = convertFromLayer(live)
            prior = CGPoint(x: frame.minX + local.x, y: frame.minY + local.y)
        }
        previous = point
        lastInput = time
        heel = landing
        if superview !== writer { writer.addSubview(self) }

        let p = writer.palette
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        frame = NSRect(x: x - width / 2, y: point.y - height, width: width, height: height * 2)
        isHidden = false
        let down: CGFloat = convertToLayer(NSPoint(x: 0, y: 1)).y > convertToLayer(NSPoint.zero).y ? 1 : -1
        let foot = convertToLayer(NSPoint(x: bounds.midX, y: landing.y - frame.minY))
        let delta = prior.map { CGPoint(x: $0.x - landing.x, y: ($0.y - landing.y) * down) }
        nib.place(at: foot, from: delta, palette: p, height: height, rapidTyping: rapidTyping, down: down)

        // Rapid input still moves the pen. Only the larger wash and pressure
        // accent are suppressed so that the text itself never flashes.
        tip.removeAllAnimations()
        wash.removeAllAnimations()
        if quiet < (newLine ? 0.075 : 0.21) { return }
        if newLine || quiet > 0.65 {
            let pigment = p.accent
            wash.frame = bounds
            wash.colors = [
                pigment.withAlphaComponent(p.dark ? 0.095 : 0.074).cgColor,
                pigment.withAlphaComponent(p.dark ? 0.052 : 0.038).cgColor,
                pigment.withAlphaComponent(0).cgColor,
            ]
            animate(wash, keys: [0, 1, 0], scale: "x", from: 0.38, to: 1, duration: 0.34)
        }
        tip.frame = NSRect(x: bounds.midX - 1.25, y: bounds.midY - height / 2, width: 2.5, height: height)
        tip.cornerRadius = 1.25
        let colors = [p.seal.withAlphaComponent(0.24).cgColor, p.seal.cgColor]
        tip.colors = down > 0 ? colors : Array(colors.reversed())
        animate(tip, keys: [0.62, 0.86, 0], scale: "y", from: 1.08, to: 0.94, duration: 0.165)
    }

    private func animate(
        _ target: CALayer, keys: [NSNumber], scale: String, from: CGFloat, to: CGFloat, duration: TimeInterval
    ) {
        let alpha = CAKeyframeAnimation(keyPath: "opacity")
        alpha.values = keys
        alpha.keyTimes = [0, 0.24, 1]
        alpha.duration = duration
        let size = CABasicAnimation(keyPath: "transform.scale." + scale)
        size.fromValue = from
        size.toValue = to
        size.duration = duration
        size.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let group = CAAnimationGroup()
        group.animations = [alpha, size]
        group.duration = duration
        target.add(group, forKey: "moye.ink")
    }

    #if INTEGRATION
        var attached: Bool {
            layer != nil && [tip, wash, nib.mark, nib.trail].allSatisfy { $0.superlayer === layer }
        }
        var pen: InkNib { nib }
        var animating: (tip: Bool, wash: Bool) {
            (tip.animation(forKey: "moye.ink") != nil, wash.animation(forKey: "moye.ink") != nil)
        }
    #endif
}

extension WritingView {
    func insertionSite() -> NSRect? {
        let range = selectedRange()
        guard let window, range.length == 0, range.location <= (textStorage?.length ?? 0),
            !hasMarkedText(), selectedRanges.count == 1
        else { return nil }
        let screen = firstRect(forCharacterRange: range, actualRange: nil)
        guard screen.height > 0, screen.height <= max(70, fontSize * 3) else { return nil }
        let rect = convert(window.convertFromScreen(screen), from: nil)
        return visibleRect.contains(NSPoint(x: rect.minX, y: rect.midY)) ? rect : nil
    }
}

extension Workspace {
    func motionPreferenceChanged() {
        writer.motion.realign(writer)
        outlineMotion.stop()
        sidebar.layoutScene()
        editorRail.reset()
        previewRail.reset()
        outlineRail.reset()
        scrollStyleChanged()
        for view in [sidebar, outlineSearch, syncButton, status] {
            view.layer?.removeAnimation(forKey: "moye.arrival")
        }
    }
}

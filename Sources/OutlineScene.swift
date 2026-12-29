import AppKit

/// The painting has one clock. Gestures temporarily steer its motion,
/// without rewinding the scenery or restarting it after a pause.
struct SceneDynamics {
    struct Touch {
        let position: CGPoint
        let start: CGFloat
        let force: CGFloat
        let seed: CGFloat
    }
    enum Input { case hover, tap, drag, leave }
    private(set) var time: CGFloat = 0
    private(set) var touches = [Touch]()
    private(set) var flights = [Touch]()
    private(set) var pond = Pond()
    private(set) var breeze: CGFloat = 0
    private(set) var pointer: CGPoint?
    private(set) var releaseGust: [CGFloat] = [0, 0, 0]
    static let dewRelease: CGFloat = 1.65
    func dewAge(_ index: Int) -> CGFloat {
        (time + 2.25 * CGFloat(index) + 0.14).truncatingRemainder(dividingBy: 6.75)
    }
    var leafGust: CGFloat {
        touches.reduce(breeze * 0.2) { air, touch in
            let age = time - touch.start
            let direction: CGFloat = touch.position.x < 210 ? -1 : 1
            return air + 0.58 * touch.force * sin(8.2 * age) * exp(-age * 1.9) * direction
        }
    }
    private var followUntil: CGFloat = 0
    private var seed: CGFloat = 0
    var responding: Bool { pointer != nil || !touches.isEmpty || !flights.isEmpty }

    mutating func interact(_ action: Input, at point: CGPoint) {
        if action == .leave {
            if let last = touches.last, last.force == 1, time - last.start < 0.35 { return }
            pointer = nil
            return
        }
        let waking = !responding
        pointer = point
        followUntil = time + (action == .tap ? 2.25 : 1.5)
        if let last = touches.last, action == .drag || action == .hover {
            let quick = time - last.start < (action == .drag ? 0.19 : 0.46)
            if quick || last.position.distance(to: point) < 29 { return }
        }
        let force: CGFloat = action == .tap ? 1 : action == .drag ? 0.64 : 0.31
        seed += 2.39996
        let touch = Touch(position: point, start: time, force: force, seed: seed)
        // A passing ripple must not restart a flock already in flight.
        if action == .tap || waking {
            if flights.last.map({ time - $0.start > 0.46 }) ?? true {
                flights.append(touch)
                if flights.count > 2 { flights.removeFirst() }
            }
        }
        touches.append(touch)
        if touches.count > 6 { touches.removeFirst() }
    }

    mutating func advance(by delta: CGFloat, theme: PageTheme) {
        var remaining = min(0.1, max(0, delta))
        while remaining > 0 {
            let step = min(remaining, 1.0 / 60.0)
            remaining -= step
            time += step
            if time >= followUntil { pointer = nil }
            let wind = pointer.map { ($0.x - 210) / 210 } ?? 0
            breeze += (wind - breeze) * (1 - exp(-step * 5))
            if theme == .jade {
                pond.advance(by: step, toward: pointer, time: time)
            } else if theme == .mono {
                // Once a bead leaves its tip, later gusts cannot pull it
                // sideways or move the ring it leaves on the water.
                for i in releaseGust.indices {
                    let falling = dewAge(i) - Self.dewRelease
                    if falling >= 0 && falling < step { releaseGust[i] = leafGust }
                }
            }
        }
        touches.removeAll { time - $0.start >= 2.8 }
        flights.removeAll { time - $0.start >= 2.8 }
    }
}

@MainActor final class OutlineScene: NSView {
    static let canvas = CGSize(width: 420, height: 192)
    private(set) var dynamics = SceneDynamics()
    private var animation: Task<Void, Never>?
    private(set) var coveredHeight: CGFloat = 0
    private var exposedPainting: CGRect {
        painting.intersection(
            CGRect(x: 0, y: coveredHeight, width: bounds.width, height: max(0, bounds.height - coveredHeight)))
    }
    // Reduce ink under the lettering without restarting the animation, changing the
    // canvas or placing a tinted rectangle behind each title.
    func setCoverage(_ height: CGFloat) {
        let covered = min(bounds.height, max(0, height))
        let mix = min(1, covered / max(1, bounds.height * 0.60))
        let density: CGFloat = palette.dark ? 0.60 : 0.68
        let opacity = 1 - density * mix * mix * (3 - 2 * mix)
        guard coveredHeight != covered || abs(alphaValue - opacity) > 0.002 else { return }
        coveredHeight = covered
        alphaValue = opacity
        if exposedPainting.isEmpty && dynamics.pointer != nil { leave() }
        window?.invalidateCursorRects(for: self)
    }
    private var palette = Palette(dark: false, style: "jade")
    private(set) var interactive = false
    private var lastFrame: CFTimeInterval = 0
    private var painting: CGRect {
        let scale = min(bounds.width / Self.canvas.width, bounds.height / Self.canvas.height)
        let w = Self.canvas.width * scale
        let h = Self.canvas.height * scale
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    var animating: Bool { animation != nil }

    init() {
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        setAccessibilityRole(.button)
        setAccessibilityElement(false)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [
                    .inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate,
                ], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(palette next: Palette, frame box: CGRect) {
        let hidden = box.isEmpty || !InkArt.visible
        let enabled = !hidden && InkMotion.enabled
        let changed = palette.theme != next.theme || palette.dark != next.dark
        guard changed || hidden != isHidden || enabled != interactive || box != frame else { return }
        let restart = changed || enabled != interactive || hidden != isHidden
        if restart { stop() }
        palette = next
        interactive = enabled
        if !hidden { frame = box }
        isHidden = hidden
        setAccessibilityElement(enabled)
        setAccessibilityLabel(next.theme.sceneName)
        setAccessibilityHelp(enabled ? next.theme.sceneHelp : nil)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        if restart && enabled { reveal() }
    }

    private var canAnimate: Bool {
        guard interactive, !isHiddenOrHasHiddenAncestor, let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized
            && (window.isKeyWindow || (window.isVisible && window.alphaValue > 0))
    }
    private var interval: UInt64 {
        if window?.isKeyWindow != true || ProcessInfo.processInfo.isLowPowerModeEnabled { return 83_333_333 }
        return dynamics.responding ? 33_333_333 : 41_666_667
    }
    func reveal() { startAnimation() }
    func leave() {
        dynamics.interact(.leave, at: .zero)
        if !canAnimate { pause() }
    }
    func pause() {
        animation?.cancel()
        animation = nil
        dynamics.interact(.leave, at: .zero)
    }
    func stop() {
        pause()
        dynamics = SceneDynamics()
        needsDisplay = true
    }

    func react(_ action: SceneDynamics.Input, at local: CGPoint) {
        let art = painting
        guard interactive, !isHiddenOrHasHiddenAncestor, !art.isEmpty else { return }
        let point = CGPoint(
            x: max(0, min(1, (local.x - art.minX) / art.width)) * Self.canvas.width,
            y: max(0, min(1, (local.y - art.minY) / art.height)) * Self.canvas.height)
        dynamics.interact(action, at: point)
        startAnimation()
    }
    private func startAnimation() {
        guard animation == nil, canAnimate else { return }
        needsDisplay = true
        lastFrame = CACurrentMediaTime()
        animation = Task { [weak self] in
            while !Task.isCancelled {
                // Keep the view weak across the suspension. A detached
                // sidebar must never keep a document or a clock alive.
                guard let delay = self?.interval else { return }
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled else { return }
                guard self.canAnimate else {
                    self.pause()
                    return
                }
                let now = CACurrentMediaTime()
                self.advance(by: now - self.lastFrame)
                self.lastFrame = now
            }
        }
    }

    func advance(by seconds: CGFloat) {
        guard interactive else { return }
        dynamics.advance(by: seconds, theme: palette.theme)
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactive, !isHidden, let superview else { return nil }
        return exposedPainting.contains(convert(point, from: superview)) ? self : nil
    }
    override func cursorUpdate(with event: NSEvent) {
        if interactive && exposedPainting.contains(convert(event.locationInWindow, from: nil)) {
            InkCursor.action.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }
    override func resetCursorRects() {
        if interactive && !exposedPainting.isEmpty { addCursorRect(exposedPainting, cursor: InkCursor.action) }
    }
    private func receive(_ event: NSEvent, _ action: SceneDynamics.Input) {
        let local = convert(event.locationInWindow, from: nil)
        guard exposedPainting.contains(local) else {
            if dynamics.pointer != nil { leave() }
            return
        }
        react(action, at: local)
    }
    override func mouseEntered(with event: NSEvent) { receive(event, .hover) }
    override func mouseMoved(with event: NSEvent) { receive(event, .hover) }
    override func mouseDown(with event: NSEvent) { receive(event, .tap) }
    override func mouseDragged(with event: NSEvent) { receive(event, .drag) }
    override func mouseExited(with event: NSEvent) { receive(event, .leave) }
    override func scrollWheel(with event: NSEvent) {
        (window?.windowController as? Workspace)?.outlineScroll.scrollWheel(with: event)
    }
    override func accessibilityPerformPress() -> Bool {
        guard interactive else { return false }
        react(.tap, at: CGPoint(x: bounds.midX, y: bounds.midY))
        return true
    }
    override func viewDidHide() {
        super.viewDidHide()
        stop()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        reveal()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { reveal() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden, let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = painting
        guard !rect.isEmpty else { return }
        if palette.theme != .jade || !interactive {
            InkArt.draw(in: rect, palette: palette, opacity: palette.theme == .mono ? 0.48 : 0.72)
        }
        guard interactive else { return }
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / Self.canvas.width, y: rect.height / Self.canvas.height)
        ScenePainting(c: context, palette: palette, state: dynamics).draw()
        context.restoreGState()
    }
}

extension PageTheme {
    var sceneName: String { "\(name) · \(sceneTitle)" }
    var sceneTitle: String {
        switch self {
        case .jade: return "游鱼"
        case .paper: return "疏梅"
        case .mono: return "风竹"
        case .ink: return "远山"
        }
    }
    var sceneHelp: String {
        switch self {
        case .jade: return "指尖引鱼，轻点水面泛起涟漪"
        case .paper: return "掠过梅枝，轻点落花"
        case .mono: return "拂过竹叶，轻点落露"
        case .ink: return "掠过湖面，轻点惊起飞鸟"
        }
    }
}

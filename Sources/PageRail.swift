import AppKit

/// The mark is independent of the hit area. All three panes retain their own
/// scroll engines, momentum, selection autoscroll and keyboard navigation.
@MainActor final class PageRail: NSView {
    static var useNative: Bool {
        NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    private let thumb = CAGradientLayer()
    private var pigment: NSColor?
    private final class Caption: NSView {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        var text = ""
        var palette: Palette?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let palette else { return }
            let paper = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            palette.preview.withAlphaComponent(0.97).setFill()
            paper.fill()
            palette.hairline.setStroke()
            paper.lineWidth = 0.75
            paper.stroke()
            ChromeText.draw(
                text, in: bounds.insetBy(dx: 8, dy: 0), font: font, color: palette.title, truncate: .middle)
        }
    }
    private let caption = Caption()
    private var hovered = false
    private var grab: CGFloat?
    private var origin: CGFloat = 0
    private var fraction: CGFloat = 1
    private var position: CGFloat = 0
    private var line = 0
    private var fading: DispatchWorkItem?
    private var hideAfter = DispatchTime.now()
    private var always = false
    private var pointerY: CGFloat = 0
    #if INTEGRATION
        var captionText: String? { caption.isHidden ? nil : caption.text }
        var markOpacity: Float { thumb.opacity }
        var markHasSoftEnds: Bool { thumb.colors?.count == 5 }
    #endif
    private weak var workspace: Workspace?
    override var isFlipped: Bool { true }
    var dragging: Bool { grab != nil }
    var thumbRect: NSRect {
        // Compress the range of lengths so a page slightly longer than the
        // window never leaves a near-full-height stripe beside the writing.
        let limit = min(onOutline ? 62 : 86, max(30, bounds.height * 0.17))
        let height = min(bounds.height, round(28 + (limit - 28) * sqrt(fraction)))
        let width: CGFloat = hovered || dragging ? 3 : 2
        return NSRect(
            x: floor((bounds.width - width) / 2), y: ((bounds.height - height) * position).rounded(),
            width: width, height: height)
    }
    private var onWeb: Bool { workspace?.previewRail === self }
    private var onOutline: Bool { workspace?.outlineRail === self }

    func install(in w: Workspace) {
        workspace = w
        isHidden = true
        wantsLayer = true
        setAccessibilityElement(false)
        let container: NSView = onOutline ? w.sidebar : w.background
        container.addSubview(self)
        thumb.startPoint = CGPoint(x: 0.5, y: 0)
        thumb.endPoint = CGPoint(x: 0.5, y: 1)
        thumb.locations = [0, 0.17, 0.46, 0.84, 1]
        layer?.addSublayer(thumb)
        caption.isHidden = true
        caption.setAccessibilityElement(false)
        if !onOutline { w.background.addSubview(caption) }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                owner: self, userInfo: nil))
    }

    func place(over pane: NSView, inset: CGFloat = 0) {
        always = UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
        let hitWidth: CGFloat = onOutline ? 10 : 16
        frame = NSRect(
            x: pane.frame.maxX - hitWidth - inset, y: pane.frame.minY + 5,
            width: hitWidth, height: max(0, pane.frame.height - 10))
        refresh()
    }

    func measure(offset: CGFloat, viewport: CGFloat, extent: CGFloat, line: Int = 0, announce: Bool = false) {
        guard viewport > 0, extent.isFinite, offset.isFinite else { return }
        let old = position
        fraction = extent > viewport + 1 ? viewport / extent : 1
        position = fraction < 1 ? min(1, max(0, offset / (extent - viewport))) : 0
        self.line = line
        if announce && fraction < 1 && old != position && !hovered && !dragging { flash() }
        refresh()
    }

    private func refresh() {
        guard let w = workspace else { return }
        let absent = onOutline ? w.sidebar.isHidden : (onWeb ? !w.showsPreview : !w.editing)
        let hidden = w.nativeRails || absent || fraction >= 1 || bounds.height <= 30
        if isHidden != hidden {
            isHidden = hidden
            if hidden { reset() }
        }
        guard !hidden else { return }
        let p = w.palette
        let opacity: Float = dragging ? 0.79 : hovered ? 0.59 : fading != nil ? 0.37 : always ? 0.22 : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rect = thumbRect
        thumb.frame = rect
        thumb.cornerRadius = rect.width * 0.5
        let ink = (hovered || dragging) ? p.accent : p.detail
        if ink != pigment {
            pigment = ink
            thumb.colors = [CGFloat(0), 0.83, 1, 0.78, 0].map { ink.withAlphaComponent($0).cgColor }
        }
        if thumb.opacity != opacity {
            thumb.removeAllAnimations()
            if InkMotion.enabled {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = thumb.presentation()?.opacity ?? thumb.opacity
                fade.toValue = opacity
                fade.duration = opacity < thumb.opacity ? 0.18 : 0.09
                thumb.add(fade, forKey: "moye.fade")
            }
            thumb.opacity = opacity
        }
        CATransaction.commit()
        if dragging && !onOutline { showCaption(in: w) }
    }

    private func showCaption(in w: Workspace) {
        let percent = "\(Int((position * 100).rounded()))%"
        let name = w.chapterIndex(at: line).map { w.headings[$0].title } ?? ""
        caption.text = name.isEmpty ? percent : "\(name.prefix(20))  ·  \(percent)"
        caption.palette = w.palette
        caption.needsDisplay = true
        let size = ceil((caption.text as NSString).size(withAttributes: [.font: caption.font]).width)
        let width = min(196, size + 23, (onWeb ? w.preview.web.frame : w.scroll.frame).width - 34)
        let y = min(frame.maxY - 26, max(frame.minY + 4, frame.maxY - pointerY - 11))
        caption.frame = NSRect(x: frame.minX - width - 6, y: y, width: max(1, width), height: 22)
        caption.isHidden = false
    }

    private func flash() {
        // Momentum events only move the deadline. Keep at most one scheduled
        // callback, even on a 120 Hz trackpad.
        hideAfter = .now() + 0.68
        if fading == nil { scheduleFade() }
    }
    private func scheduleFade() {
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fading = nil
            if DispatchTime.now() < self.hideAfter { self.scheduleFade() } else { self.refresh() }
        }
        fading = job
        DispatchQueue.main.asyncAfter(deadline: hideAfter, execute: job)
    }
    func reset() {
        fading?.cancel()
        fading = nil
        grab = nil
        hovered = false
        caption.isHidden = true
        thumb.removeAllAnimations()
        thumb.opacity = always ? 0.22 : 0
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && frame.contains(point) ? self : nil
    }
    override func scrollWheel(with event: NSEvent) {
        guard let w = workspace else { return }
        if onOutline {
            w.outlineScroll.scrollWheel(with: event)
        } else if onWeb {
            w.preview.web.scrollWheel(with: event)
        } else {
            w.scroll.scrollWheel(with: event)
        }
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        refresh()
    }
    override func mouseExited(with event: NSEvent) {
        guard !isHidden else { return }
        hovered = false
        if !dragging { flash() }
        refresh()
    }
    override func mouseDown(with event: NSEvent) {
        begin(at: convert(event.locationInWindow, from: nil).y)
    }
    func begin(at y: CGFloat) {
        guard !isHidden else { return }
        let rect = thumbRect
        origin = position
        grab = (rect.minY...rect.maxY).contains(y) ? y - rect.minY : rect.height / 2
        pointerY = y
        if !(rect.minY...rect.maxY).contains(y) {
            drag(to: y)
        } else if !onWeb && !onOutline {
            workspace?.measureEditorRail()
        }
        refresh()
    }
    override func mouseDragged(with event: NSEvent) { drag(to: convert(event.locationInWindow, from: nil).y) }
    func drag(to y: CGFloat) {
        guard let grab else { return }
        pointerY = y
        seek(min(1, max(0, (y - grab) / max(1, bounds.height - thumbRect.height))))
    }
    private func seek(_ ratio: CGFloat) {
        guard let w = workspace else { return }
        if onOutline {
            let clip = w.outlineScroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: ratio * max(0, w.toc.bounds.height - clip.bounds.height)))
            w.outlineScroll.reflectScrolledClipView(clip)
            w.measureOutlineRail()
        } else if onWeb {
            w.preview.seek(ratio)
        } else {
            w.syncPause = 0
            let clip = w.scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: ratio * max(0, w.writer.bounds.height - clip.bounds.height)))
            w.scroll.reflectScrolledClipView(clip)
            w.measureEditorRail()
        }
    }
    override func mouseUp(with event: NSEvent) { end() }
    func end() {
        guard dragging else { return }
        grab = nil
        caption.isHidden = true
        flash()
        refresh()
    }
    func cancelDrag() -> Bool {
        guard dragging else { return false }
        seek(origin)
        end()
        return true
    }
}

extension Workspace {
    func installRails() {
        editorRail.install(in: self)
        previewRail.install(in: self)
        preview.onRail = { [weak self] y, viewport, extent, line, announce in
            self?.previewRail.measure(offset: y, viewport: viewport, extent: extent, line: line, announce: announce)
        }
        writer.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(editorHeightChanged), name: NSView.frameDidChangeNotification, object: writer)
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollStyleChanged),
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil)
    }
    func installOutlineRail() {
        outlineRail.install(in: self)
        let clip = outlineScroll.contentView
        clip.postsBoundsChangedNotifications = true
        toc.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(outlineScrolled), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(
            self, selector: #selector(measureOutlineRail), name: NSView.frameDidChangeNotification, object: toc)
    }
    @objc private func outlineScrolled() { refreshOutlineRail(announce: true) }
    @objc func measureOutlineRail() { refreshOutlineRail(announce: false) }
    private func refreshOutlineRail(announce: Bool) {
        let clip = outlineScroll.contentView.bounds
        arrangeListEdges(clip: clip)
        guard !nativeRails else { return }
        outlineRail.measure(offset: clip.minY, viewport: clip.height, extent: toc.bounds.height, announce: announce)
    }
    @objc func editorHeightChanged() { measureEditorRail() }
    @objc func scrollStyleChanged() {
        let next = PageRail.useNative
        if next != nativeRails {
            nativeRails = next
            scroll.hasVerticalScroller = next
            outlineScroll.hasVerticalScroller = next
            preview.useRails(!next)
        }
        layout()
    }
    func measureEditorRail(announce: Bool = false) {
        guard editing && !nativeRails else { return }
        let view = scroll.contentView.bounds
        let line =
            editorRail.dragging
            ? Int(writer.linePosition(lines, scrollY: view.minY + min(view.height / 3, 160))) : 0
        editorRail.measure(
            offset: view.minY, viewport: view.height, extent: writer.bounds.height,
            line: line, announce: announce && ProcessInfo.processInfo.systemUptime > syncPause)
    }
}

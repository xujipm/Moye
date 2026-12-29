import AppKit

/// Five fixed hit targets surround the pointed-to dash. Emphasis can move
/// within the card without moving the text origins or reflowing the page.
@MainActor final class ChapterPeek: NSView {
    private weak var strip: ChapterStrip?
    private(set) var index = -1
    private(set) var focus = -1
    private let rows = (0..<5).map { _ in ChapterTitle() }
    var visibleRows: [ChapterTitle] { rows.filter { !$0.isHidden } }
    var title: ChapterTitle { rows[2] }
    let bookmark = InkButton()
    private let outset: CGFloat = 18
    private var tracking: NSTrackingArea?
    private var paper = NSColor.windowBackgroundColor
    private var border = NSColor.separatorColor
    private var shade = NSColor.clear
    var bubble: CGRect { frame.insetBy(dx: outset, dy: outset) }
    private var body: CGRect { bounds.insetBy(dx: outset, dy: outset) }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    init(strip: ChapterStrip) {
        self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("前后章节")
        for button in (rows as [InkButton]) + [bookmark] {
            button.isBordered = false
            button.refusesFirstResponder = true
            button.target = self
            addSubview(button)
        }
        for row in rows { row.action = #selector(jump(_:)) }
        bookmark.title = ""
        bookmark.imagePosition = .imageOnly
        bookmark.action = #selector(toggle)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ index: Int, in w: Workspace, at point: NSPoint) {
        guard w.headings.indices.contains(index) else { return }
        self.index = index
        let page = w.mode == 2 ? w.preview.web.frame : w.scroll.frame
        // Trim only unavailable neighbours at a document or window edge.
        // The central row stays on the same baseline as the selected dash.
        let step: CGFloat = 29
        let before = min(2, index, max(0, Int((page.maxY - point.y - 24) / step)))
        let after = min(2, w.headings.count - index - 1, max(0, Int((point.y - page.minY - 24) / step)))
        let half: CGFloat = before + after == 0 ? 19 : 21
        let limit = min(354, max(128, page.maxX - point.x - 14))
        var width = min(limit, before + after == 0 ? 92 : 188)
        let face = font(in: w, distance: 0)
        for (slot, row) in rows.enumerated() {
            let offset = slot - 2
            row.isHidden = offset < -before || offset > after
            guard !row.isHidden else { continue }
            row.tag = index + offset
            let label = w.headings[row.tag].title
            row.title = label
            row.setAccessibilityLabel("前往" + label)
            let measure = ceil((String(label.prefix(96)) as NSString).size(withAttributes: [.font: face]).width)
            width = min(limit, max(width, measure + 53))
            row.toolTip = measure + 53 > limit ? label : nil
        }
        let rect = NSRect(
            x: point.x, y: round(point.y - half - CGFloat(after) * step),
            width: width, height: half * 2 + step * CGFloat(before + after))
        frame = rect.insetBy(dx: -outset, dy: -outset)
        for row in visibleRows {
            let y = outset + half + CGFloat(after + index - row.tag) * step
            row.frame = NSRect(x: outset + 5, y: y - step / 2, width: width - 37, height: step)
        }
        refreshAppearance(in: w, focusing: index)
    }

    static func paperOpacity(dark: Bool, reduceTransparency: Bool, increaseContrast: Bool) -> CGFloat {
        if reduceTransparency || increaseContrast { return 1 }
        return dark ? 0.89 : 0.86
    }

    func refreshAppearance(in w: Workspace, focusing selected: Int? = nil) {
        let p = w.palette
        let display = NSWorkspace.shared
        let opacity = Self.paperOpacity(
            dark: p.dark, reduceTransparency: display.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: display.accessibilityDisplayShouldIncreaseContrast)
        paper = w.contentPaper.withAlphaComponent(opacity)
        border = p.detail.withAlphaComponent(p.dark ? 0.32 : 0.17)
        shade = (p.dark ? NSColor.black : p.title).withAlphaComponent(p.dark ? 0.30 : 0.10)
        emphasize(selected ?? focus, in: w)
        needsDisplay = true
    }

    private func font(in w: Workspace, distance: Int) -> NSFont {
        let sizes: [CGFloat] = w.palette.theme.literary ? [17, 14.5, 12.5, 12, 11.5] : [16, 13.5, 12, 11.5, 11]
        return w.writer.typography.prose(sizes[min(4, distance)], weight: distance == 0 ? .semibold : .regular)
    }

    func emphasize(_ selected: Int, in w: Workspace) {
        guard let row = visibleRows.first(where: { $0.tag == selected }) else { return }
        focus = selected
        let p = w.palette
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let tint: [CGFloat] = contrast ? [1, 0.92, 0.82, 0.79, 0.76] : [1, 0.72, 0.51, 0.46, 0.42]
        for line in visibleRows {
            let distance = abs(line.tag - selected)
            line.font = font(in: w, distance: distance)
            line.tint = p.title.withAlphaComponent(tint[distance])
            line.backingInk = paper.alphaComponent < 1 ? paper.withAlphaComponent(1) : nil
            line.needsDisplay = true
        }
        let saved = strip?.isSaved(selected) == true
        let action = saved ? "移除书签" : "添加书签"
        bookmark.frame = NSRect(x: body.maxX - 32, y: row.frame.midY - 14, width: 28, height: 28)
        bookmark.image = symbol(saved ? "bookmark.fill" : "bookmark", action)
            .withSymbolConfiguration(.init(pointSize: 12.5, weight: .regular))
        bookmark.contentTintColor = saved ? p.bookmark : p.detail
        bookmark.setAccessibilityLabel(action)
        bookmark.toolTip = action
        strip?.needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(roundedRect: body.insetBy(dx: 0.25, dy: 0.25), xRadius: 12, yRadius: 12)
        NSGraphicsContext.saveGraphicsState()
        // Keep the shadow outside the translucent paper so the ink underneath
        // shows through without adding a grey cast to the whole card.
        let outside = NSBezierPath(rect: bounds)
        outside.append(pill)
        outside.windingRule = .evenOdd
        outside.addClip()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 11
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadowColor = shade
        shadow.set()
        paper.withAlphaComponent(1).setFill()
        pill.fill()
        NSGraphicsContext.restoreGraphicsState()
        paper.setFill()
        pill.fill()
        border.setStroke()
        pill.lineWidth = 0.5
        pill.stroke()
    }

    // Keep transparent shadow pixels click-through, including over dashes.
    override func hitTest(_ point: NSPoint) -> NSView? {
        bubble.contains(point) ? super.hitTest(point) : nil
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        guard body.width > 0 else {
            tracking = nil
            return
        }
        let area = NSTrackingArea(
            rect: body, options: [.activeInKeyWindow, .mouseEnteredAndExited], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { strip?.overTitle(true) }
    override func mouseExited(with event: NSEvent) { strip?.overTitle(false) }
    func enter(_ row: ChapterTitle) {
        guard focus != row.tag, !row.isHidden, let w = window?.windowController as? Workspace else { return }
        emphasize(row.tag, in: w)
    }
    @objc private func jump(_ sender: ChapterTitle) {
        guard !sender.isHidden else { return }
        strip?.jump(to: sender.tag)
    }
    @objc private func toggle() { strip?.toggleBookmark(at: focus) }
}

@MainActor final class ChapterTitle: InkButton {
    var tint = NSColor.labelColor
    var backingInk: NSColor?
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        (superview as? ChapterPeek)?.enter(self)
    }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted { drawFeedback() }
        let label = String(title.prefix(100))
        let area = bounds.insetBy(dx: 8, dy: 0)
        let face = font ?? .systemFont(ofSize: 13.5, weight: .medium)
        // Back the glyphs themselves with paper. This keeps the lighter
        // neighbouring titles legible without putting a box behind each row.
        if let backingInk, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 2.5, color: backingInk.cgColor)
            ChromeText.draw(label, in: area, font: face, color: backingInk, alignment: .left)
            context.restoreGState()
        }
        ChromeText.draw(label, in: area, font: face, color: tint, alignment: .left)
    }
}

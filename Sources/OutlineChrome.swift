import AppKit

final class HeadingRow: NSTableRowView {
    private var hovered = false {
        didSet {
            needsDisplay = true
            (view(atColumn: 0) as? OutlineCell)?.setHovered(hovered)
        }
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .cursorUpdate],
                owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovered = false
    }
    override func cursorUpdate(with event: NSEvent) { InkCursor.action.set() }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: InkCursor.action)
    }
    override func drawBackground(in dirtyRect: NSRect) {
        if view(atColumn: 0) is OutlineCell { return }
        super.drawBackground(in: dirtyRect)
        guard hovered, !isSelected, let p = (window?.windowController as? Workspace)?.palette else { return }
        p.hover.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        if view(atColumn: 0) is OutlineCell { return }
        guard let colors = (window?.windowController as? Workspace)?.palette else { return }
        let tile = bounds.insetBy(dx: 7, dy: 0.5)
        colors.selected.setFill()
        NSBezierPath(roundedRect: tile, xRadius: 7, yRadius: 7).fill()
        colors.seal.withAlphaComponent(colors.isInk ? 1 : 0.76).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: tile.minX + 1, y: tile.midY - 6.5, width: 2, height: 13), xRadius: 1, yRadius: 1
        ).fill()
    }
}

/// One sheet, flush to the window edge. No floating card, masking or
/// compositing material between the paper and the outline.
final class OutlinePaper: NSView {
    let scene = OutlineScene()
    let listHead = PageFade(atTop: true, depth: 10)
    let listFoot = PageFade(atTop: false, depth: 10)
    var palette = Palette(dark: false, style: "jade") { didSet { layoutScene() } }
    var paper = NSColor.clear { didSet { if oldValue != paper { needsDisplay = true } } }
    var illustrationHeight: CGFloat {
        guard InkArt.visible else { return 0 }
        return max(0, min((bounds.width - 5) * 0.455, 168, bounds.height - 82))
    }
    func layoutScene() {
        let box = NSRect(x: 0, y: 12, width: max(0, bounds.width - 5), height: illustrationHeight)
        scene.update(palette: palette, frame: box)
        (window?.windowController as? Workspace)?.arrangeSceneUnderRows()
        needsDisplay = true
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // A transparent clip view also catches clicks in empty space. Give
        // those back to the scene, without intercepting a row or scrollbar.
        let hit = super.hitTest(point)
        guard let hit, let w = window?.windowController as? Workspace,
            hit.isDescendant(of: w.outlineScroll), let parent = superview
        else { return hit }
        let here = convert(point, from: parent)
        guard w.outlineScroll.contentView.frame.contains(w.outlineScroll.convert(here, from: self)),
            w.toc.row(at: w.toc.convert(here, from: self)) < 0
        else { return hit }
        return scene.hitTest(here) ?? hit
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutScene()
    }
    override func draw(_ dirtyRect: NSRect) {
        paper.setFill()
        bounds.fill()
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if (window?.windowController as? Workspace)?.outlineTitle.isHidden == false {
            let rule = NSRect(x: 18, y: bounds.height - 48, width: max(0, bounds.width - 36), height: 1)
            if contrast {
                palette.detail.setFill()
                rule.fill()
            } else {
                let ink = palette.detail
                NSGradient(
                    colors: [0.0, 0.19, 0.13, 0.0].map { ink.withAlphaComponent($0) },
                    atLocations: [0, 0.16, 0.6, 1], colorSpace: .sRGB)?.draw(in: rule, angle: 0)
            }
        }
    }
}

final class OutlineTitle: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let w = window?.windowController as? Workspace else { return }
        let p = w.palette
        let type = w.writer.typography
        let full = bounds.width >= 85
        let mark = NSBezierPath()
        mark.lineWidth = 1.35
        mark.lineCapStyle = .round
        for (row, length) in [12, 8, 10].enumerated() {
            let y = round(bounds.midY) + CGFloat(1 - row) * 4.5
            mark.move(to: NSPoint(x: 1, y: y))
            mark.line(to: NSPoint(x: CGFloat(length) + 1, y: y))
        }
        p.detail.setStroke()
        mark.stroke()
        let field = NSRect(x: 20, y: 0, width: max(0, bounds.width - 20), height: bounds.height)
        _ = ChromeText.draw(
            full ? "文稿目录" : "目录", in: field, font: type.headline(p.theme.literary ? 13.5 : 12, weight: .medium),
            color: p.detail, alignment: .left, kern: p.theme.literary ? 1.4 : 0.85)
    }
}

/// A single path following the outline. Each reusable cell draws the halves
/// of two cubic joins. Adjacent halves share an endpoint and tangent, so a
/// fold, resize or partial redraw never needs a second overlay or scroll sync.
struct OutlineGuide {
    let width: CGFloat
    let level: Int
    let before: Int?
    let after: Int?
    private var step: CGFloat { min(12, max(6, floor((width - 101) / 5))) }
    private func x(_ depth: Int) -> CGFloat { 22.5 + step * CGFloat(depth) }
    var inset: CGFloat { floor(x(level)) + 12 }
    var start: CGFloat { (x(before ?? level) + x(level)) / 2 }
    var end: CGFloat { (x(after ?? level) + x(level)) / 2 }
    @MainActor func draw(
        in rect: NSRect, palette: Palette, row: Int, current: Bool, span: Range<Int>, contrast: Bool, decorate: Bool,
        motion: OutlineMotion.Frame? = nil
    ) {
        let center = x(level)
        let h = rect.height
        let radius: CGFloat = min(7, h / 4)
        let line = NSBezierPath()
        let twig = decorate && palette.theme.literary
        line.lineWidth = contrast ? 1.5 : twig ? 1.22 : 1
        line.move(to: NSPoint(x: start, y: before == nil ? 2 : 0))
        if start != center {
            line.curve(
                to: NSPoint(x: center, y: radius),
                controlPoint1: NSPoint(x: start + (center - start) * 0.72, y: 1.6),
                controlPoint2: NSPoint(x: center, y: 2.6))
        }
        if twig {
            let bend: CGFloat = [-0.45, 0.85, -1.1, 0.35, 0, -0.7, 1.13][row % 7]
            line.line(to: NSPoint(x: center + bend, y: h * 0.43))
            line.line(to: NSPoint(x: center + bend * 0.4, y: h * 0.57))
        }
        line.line(to: NSPoint(x: center, y: h - radius))
        if end != center {
            line.curve(
                to: NSPoint(x: end, y: h),
                controlPoint1: NSPoint(x: center, y: h - 2.6),
                controlPoint2: NSPoint(x: end + (center - end) * 0.72, y: h - 1.6))
        } else {
            line.line(to: NSPoint(x: center, y: h - (after == nil ? 2 : 0)))
        }
        let color =
            contrast
            ? palette.detail
            : decorate
                ? palette.detail.withAlphaComponent(palette.dark ? 0.39 : twig ? 0.38 : 0.29) : palette.hairline
        color.setStroke()
        line.stroke()
        if let motion { motion.trace(line, at: row, in: rect, color: palette.bookmark) }
        let ornament = OutlineOrnament(palette: palette, index: row, x: center, y: h / 2)
        guard current || span.contains(row) else {
            if decorate && [1, 7, 12].contains(row % 19) { ornament.draw(marked: false) }
            return
        }
        let active = current || contrast ? palette.bookmark : palette.bookmark.withAlphaComponent(0.55)
        NSGraphicsContext.saveGraphicsState()
        let startY: CGFloat = span.contains(row - 1) ? 0 : radius
        NSRect(x: 0, y: startY, width: rect.width, height: h - startY).clip()
        active.setStroke()
        line.lineWidth = contrast ? 2.2 : 1.4
        line.stroke()
        NSGraphicsContext.restoreGraphicsState()
        guard current else { return }
        if decorate {
            ornament.draw(marked: true, progress: motion?.arrival(at: row) ?? 1)
            return
        }
        active.setFill()
        let r: CGFloat = contrast ? 3 : 2.25
        NSBezierPath(ovalIn: NSRect(x: center - r, y: radius - r, width: 2 * r, height: 2 * r)).fill()
    }
}

/// Keep small line icons centred on the same grid as the title. A hidden
/// disclosure mark keeps its native button, hit area and accessibility label.
final class OutlineButton: InkButton {
    enum Mark { case search, back, open, close, openAll, closeAll }
    var mark = Mark.search { didSet { needsDisplay = true } }
    var revealed = true { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard revealed || hovering || isHighlighted else { return }
        drawFeedback()
        let w = window?.windowController as? Workspace
        let c = (hovering || isHighlighted ? w?.palette.accent : contentTintColor) ?? .secondaryLabelColor
        let line = NSBezierPath()
        line.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1.85 : 1.25
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: bounds.midX + x, y: bounds.midY + (isFlipped ? y : -y))
        }
        func bend(_ a: NSPoint, _ b: NSPoint, _ c: NSPoint) {
            line.move(to: a)
            line.line(to: b)
            line.line(to: c)
        }
        switch mark {
        case .search:
            let center = pt(-1, -1)
            line.appendOval(in: NSRect(x: center.x - 4.3, y: center.y - 4.3, width: 8.6, height: 8.6))
            line.move(to: pt(2.25, 2.25))
            line.line(to: pt(5.75, 5.75))
        case .back: bend(pt(2.5, -5), pt(-2.5, 0), pt(2.5, 5))
        case .open: bend(pt(-1.5, -3.5), pt(2, 0), pt(-1.5, 3.5))
        case .close: bend(pt(-3.5, -1.5), pt(0, 2), pt(3.5, -1.5))
        case .openAll, .closeAll:
            let outer: CGFloat = mark == .openAll ? 2 : 5.5
            let tip: CGFloat = mark == .openAll ? 5.5 : 2
            for sign: CGFloat in [-1, 1] {
                bend(pt(-4, sign * outer), pt(0, sign * tip), pt(4, sign * outer))
            }
        }
        c.setStroke()
        line.stroke()
    }
}

/// Keep the full title in the text field for VoiceOver, drag and search.
final class OutlineCaption: NSTextField {
    var fadesTail = false { didSet { if oldValue != fadesTail { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        guard fadesTail, let cg = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect)
            return
        }
        // Mask the lettering only, so that the paper and selection underneath
        // do not acquire an opaque rectangle when a row is reused.
        cg.saveGState()
        cg.clip(to: bounds)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        super.draw(dirtyRect)
        cg.setBlendMode(.destinationIn)
        let length = min(14, bounds.width * 0.24)
        let strip = NSRect(x: bounds.maxX - length, y: 0, width: length, height: bounds.height)
        NSGradient(starting: .black, ending: .clear)?.draw(in: strip, angle: 0)
        cg.endTransparencyLayer()
        cg.restoreGState()
    }
}

/// The table still owns reordering and selection. Each recycled row has
/// one accessible title, a secondary location in search and a trailing toggle.
final class OutlineCell: NSTableCellView {
    let arrow = OutlineButton()
    let caption = OutlineCaption(labelWithString: "")
    let context = NSTextField(labelWithString: "")
    private(set) var depth = 0
    private var look = Palette(dark: false, style: "jade")
    private var type = Typography()
    private var query = ""
    private var current = false
    private var previousDepth: Int?
    private var nextDepth: Int?
    private var hovered = false
    private var folded = false
    private var row = 0
    var readingRows = 0..<0
    private var contrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    var guide: OutlineGuide {
        OutlineGuide(width: bounds.width, level: depth, before: previousDepth, after: nextDepth)
    }
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        arrow.isBordered = false
        arrow.refusesFirstResponder = true
        arrow.imagePosition = .imageOnly
        addSubview(arrow)
        caption.lineBreakMode = .byClipping
        caption.usesSingleLineMode = true
        addSubview(caption)
        textField = caption
        context.lineBreakMode = .byTruncatingMiddle
        context.font = .systemFont(ofSize: 11)
        context.usesSingleLineMode = true
        addSubview(context)
    }
    required init?(coder: NSCoder) { fatalError() }
    func configure(
        title: String, row: Int, depth: Int, before: Int?, after: Int?, folded: Bool, subtitle: String?,
        selected: Bool, palette: Palette, type: Typography,
        query: String
    ) {
        self.look = palette
        self.type = type
        self.depth = depth
        self.query = query
        self.row = row
        self.previousDepth = before
        self.nextDepth = after
        self.folded = folded
        hovered = false
        caption.stringValue = title
        context.stringValue = subtitle ?? ""
        context.textColor = palette.detail
        context.isHidden = subtitle == nil
        arrow.contentTintColor = palette.detail
        setCurrent(selected)
        needsLayout = true
    }
    func setHovered(_ hover: Bool) {
        guard hovered != hover else { return }
        hovered = hover
        setCurrent(current)
    }
    func setCurrent(_ selected: Bool) {
        arrow.revealed = folded || hovered || contrast
        current = selected
        let literary = look.theme.literary
        let size: CGFloat = (literary ? 15.5 : 14.4) - min(2.0, CGFloat(depth))
        let weight: NSFont.Weight = selected ? .semibold : depth == 0 ? .medium : .regular
        let face = depth == 0 ? type.headline(size, weight: weight) : type.prose(size, weight: weight)
        let normal = depth == 0 ? look.title : depth == 1 ? look.section : look.detail
        // One seal leads the eye. The branch connects the other sections on
        // the page without turning a dense outline into a block of red text.
        let ink = readingRows.contains(row) ? normal.blended(withFraction: 0.55, of: look.title) ?? normal : normal
        let color = selected ? look.bookmark : hovered || contrast ? look.title : ink
        let label = caption.stringValue
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = contrast ? .byTruncatingTail : .byClipping
        caption.lineBreakMode = style.lineBreakMode
        let text = NSMutableAttributedString(
            string: label,
            attributes: [
                .font: face, .foregroundColor: color, .paragraphStyle: style,
                .kern: literary && depth == 0 ? 0.55 : 0.08,
            ])
        if !query.isEmpty {
            let part = (label as NSString).localizedStandardRange(of: query)
            if part.location != NSNotFound {
                text.addAttributes(
                    [.foregroundColor: look.seal, .underlineStyle: NSUnderlineStyle.single.rawValue], range: part)
            }
        }
        caption.attributedStringValue = text
        caption.setAccessibilityLabel(label)
        needsLayout = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let inset = guide.inset
        // The last ten points always belong to the outline scroll marker.
        let right = bounds.width - 10
        arrow.frame = NSRect(x: right - 22, y: floor((bounds.height - 26) / 2), width: 22, height: 26)
        let width = max(0, (arrow.isHidden ? right - 4 : arrow.frame.minX - 1) - inset)
        let fitting = caption.fittingSize
        caption.fadesTail = !contrast && fitting.width > width
        let height = min(bounds.height, ceil(fitting.height))
        caption.frame = NSRect(
            x: inset, y: context.isHidden ? floor((bounds.height - height) / 2) : 5,
            width: width, height: height)
        context.frame = NSRect(x: inset, y: 26, width: width, height: 17)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guide.draw(
            in: bounds, palette: look, row: row, current: current, span: readingRows, contrast: contrast,
            decorate: query.isEmpty && InkArt.visible,
            motion: query.isEmpty ? (window?.windowController as? Workspace)?.outlineMotion.frame : nil)
    }
}

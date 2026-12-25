import AppKit

/// Cell and table geometry in the workspace's (bottom-up) coordinate system.
struct CellSpot {
    let line: Int
    let column: Int
    let rect: NSRect
    let table: NSRect
}

@MainActor final class InlineInput: NSTextView {
    weak var editor: TableEditor?
    override func paste(_ sender: Any?) {
        if let string = NSPasteboard.general.string(forType: .string),
            !hasMarkedText(), string.contains("\t") || string.contains(where: \.isNewline)
        {
            editor?.paste(string)
        } else {
            super.pasteAsPlainText(sender)
        }
    }
    override func doCommand(by selector: Selector) {
        guard !hasMarkedText(), let editor else {
            super.doCommand(by: selector)
            return
        }
        switch selector {
        case #selector(NSResponder.insertTab(_:)): editor.step(1)
        case #selector(NSResponder.insertBacktab(_:)): editor.step(-1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            editor.step(editor.grid.width)
        case #selector(NSResponder.cancelOperation(_:)): editor.cancel()
        default: super.doCommand(by: selector)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        menu.divider()
        editor?.addCommands(to: menu)
        return menu
    }
}

@MainActor final class TableAction: NSButton {
    var colors = Palette(dark: false, style: "jade")
    var selected = false { didSet { needsDisplay = true } }
    var hovered = false { didSet { needsDisplay = true } }
    let icon: String
    let edge: Bool
    init(_ label: String, _ icon: String, action: Int, edge: Bool = false) {
        self.icon = icon
        self.edge = edge
        super.init(frame: .zero)
        tag = action
        title = ""
        toolTip = label
        setAccessibilityLabel(label)
        setButtonType(.momentaryChange)
        isBordered = false
        refusesFirstResponder = true
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self,
                userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let accent = colors.accent
        let active = hovered || isHighlighted
        if edge {
            let frame = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
            (active ? accent : colors.preview).setFill()
            frame.fill()
            accent.withAlphaComponent(0.42).setStroke()
            frame.stroke()
        } else if selected || active {
            accent.withAlphaComponent(active ? 0.16 : 0.095).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        let tint = edge && active ? colors.preview : (edge || selected || active ? accent : colors.text)
        if !edge && (tag == 0 || tag == 2) {
            // Draw a row / column plus outside the grid in the direction of
            // insertion. Keep both symbols identical on older versions of macOS.
            let ink = tint.withAlphaComponent(isEnabled ? 1 : 0.32)
            ink.setStroke()
            let horizontal = tag == 0
            let box =
                horizontal ? NSRect(x: 7.5, y: 6, width: 15, height: 9) : NSRect(x: 7, y: 7, width: 9, height: 14)
            let shape = NSBezierPath(roundedRect: box, xRadius: 1.5, yRadius: 1.5)
            shape.lineWidth = 1.25
            shape.lineCapStyle = .round
            shape.move(to: horizontal ? NSPoint(x: 8, y: 10.5) : NSPoint(x: 11.5, y: 7.5))
            shape.line(to: horizontal ? NSPoint(x: 22, y: 10.5) : NSPoint(x: 11.5, y: 20.5))
            let x: CGFloat = horizontal ? 15 : 21
            let y: CGFloat = horizontal ? 20 : 14
            shape.move(to: NSPoint(x: x - 2.7, y: y))
            shape.line(to: NSPoint(x: x + 2.7, y: y))
            shape.move(to: NSPoint(x: x, y: y - 2.7))
            shape.line(to: NSPoint(x: x, y: y + 2.7))
            shape.stroke()
            return
        }
        let config = NSImage.SymbolConfiguration(pointSize: edge ? 11.5 : 13, weight: .medium)
            .applying(.init(paletteColors: [tint.withAlphaComponent(isEnabled ? 1 : 0.32)]))
        guard let img = symbol(icon, toolTip ?? "").withSymbolConfiguration(config) else { return }
        img.draw(
            in: NSRect(
                x: round(bounds.midX - img.size.width / 2), y: round(bounds.midY - img.size.height / 2),
                width: img.size.width, height: img.size.height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

@MainActor final class TableBubble: NSView {
    var colors = Palette(dark: false, style: "jade")
    var field = false
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: field ? 5 : 10, yRadius: field ? 5 : 10)
        colors.preview.setFill()
        shape.fill()
        if field {
            colors.accent.withAlphaComponent(0.05).setFill()
            shape.fill()
        }
        (field ? colors.accent : colors.detail.withAlphaComponent(0.27)).setStroke()
        shape.lineWidth = field ? 1.6 : 1
        shape.stroke()
        if !field {
            colors.detail.withAlphaComponent(0.18).setFill()
            NSRect(x: 97, y: 9, width: 1, height: 18).fill()
        }
    }
}

/// Used by the image viewer.
final class SheetSurface: NSView {
    var color = NSColor.windowBackgroundColor
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        dirtyRect.fill()
    }
}

extension LiveMarkdown {
    func cell(at point: NSPoint, writer: WritingView, in host: NSView) -> CellSpot? {
        var found: CellSpot?
        decorations(in: writer, rect: NSRect(x: point.x, y: point.y, width: 1, height: 1)) { item, rect, offset in
            guard case .table(let row) = item, rect.contains(point) else { return }
            let index = lines.index(at: offset)
            let step = rect.width / CGFloat(row.cells.count)
            let column = min(row.cells.count - 1, Int((point.x - rect.minX) / step))
            found = cell(line: index, column: column, writer: writer, in: host)
        }
        return found
    }

    func cell(line: Int, column: Int, writer: WritingView, in host: NSView) -> CellSpot? {
        guard case .table(let span, let rules) = blocks[line], rules.indices.contains(column),
            let layout = writer.layoutManager, let storage = writer.textStorage,
            lines.start(line) < storage.length,
            case .table = storage.attribute(.moyeBlock, at: lines.start(line), effectiveRange: nil)
                as? LiveDecoration
        else { return nil }
        let origin = writer.textContainerOrigin
        func box(_ i: Int) -> NSRect {
            let glyph = layout.glyphIndexForCharacter(at: lines.start(i))
            let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return writer.convert(rect.offsetBy(dx: origin.x, dy: origin.y), to: host)
        }
        let row = box(line)
        let width = row.width / CGFloat(rules.count)
        let rect = NSRect(x: row.minX + CGFloat(column) * width, y: row.minY, width: width, height: row.height)
        // Limit geometry queries for extremely tall tables to the visible area.
        let first = max(span.lowerBound, line - 24)
        let last = min(span.upperBound - 1, line + 24)
        return CellSpot(line: line, column: column, rect: rect, table: box(first).union(box(last)))
    }
}

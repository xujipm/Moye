import AppKit

private final class InsertList: NSView {
    override var isFlipped: Bool { true }
}
private final class InsertRow: InkButton {
    var pick: ((Int) -> Void)?
    var colors = Palette(dark: false, style: "jade")
    var chosen = false { didSet { needsDisplay = true } }
    var name = "", shortcut = "", icon = ""
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        refusesFirstResponder = true
        setButtonType(.momentaryChange)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved], owner: self, userInfo: nil)
        )
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseMoved(with event: NSEvent) { pick?(tag) }
    override func draw(_ dirtyRect: NSRect) {
        if chosen {
            colors.selected.setFill()
            let radius = colors.theme.radius.field
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: radius, yRadius: radius).fill()
        }
        let ink = chosen ? colors.accent : colors.text
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(
            .init(paletteColors: [chosen ? colors.accent : colors.detail]))
        if !icon.isEmpty, let img = symbol(icon, name).withSymbolConfiguration(config) {
            img.draw(
                in: NSRect(
                    x: round(21 - img.size.width / 2), y: round((bounds.height - img.size.height) / 2),
                    width: img.size.width, height: img.size.height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let left: CGFloat = icon.isEmpty ? 14 : 40
        let row = NSRect(x: left, y: 0, width: max(0, bounds.width - left - 15), height: bounds.height)
        let hint = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        let hintWidth = min(
            row.width * 0.5, ceil((shortcut as NSString).size(withAttributes: [.font: hint]).width) + 12)
        let labelBox = NSRect(
            x: left, y: 0, width: row.width - (shortcut.isEmpty ? 0 : hintWidth + 8), height: row.height)
        let face = (window?.windowController as? Workspace)?.writer.typography
        let weight: NSFont.Weight = chosen ? .medium : .regular
        let labelFont =
            face?.prose(colors.theme.literary ? 14 : 13.5, weight: weight)
            ?? .systemFont(ofSize: 13.5, weight: weight)
        ChromeText.draw(
            name, in: labelBox, font: labelFont, color: ink,
            alignment: .left)
        if !shortcut.isEmpty {
            let badge = NSRect(x: row.maxX - hintWidth, y: row.midY - 9, width: hintWidth, height: 18)
            (chosen ? colors.preview : colors.tint).setFill()
            let r = colors.theme.radius.tag
            NSBezierPath(roundedRect: badge, xRadius: r, yRadius: r).fill()
            ChromeText.draw(
                shortcut, in: badge.insetBy(dx: 3, dy: 0), font: hint,
                color: chosen ? ink : colors.detail)
        }
    }
}

/// A non-key view over the writing area. The text view remains first responder
/// while filtering, including throughout Chinese input-method composition.
final class QuickInsert: NSView {
    enum Mode { case commands, languages, dimensions }
    unowned let owner: Workspace
    private let scroll = NSScrollView()
    private let list = InsertList()
    private let tail = InkButton()
    private var buttons = [InsertRow]()
    private var queued = false
    private var origin: Int?
    private var rowCount = 0
    private var anchor: NSRect = .zero
    private var request: InsertCommand.Request?
    private(set) var index = 0
    private(set) var mode = Mode.commands
    private(set) var rows = 3, columns = 3
    private let rowHeight: CGFloat = 34
    var active: Bool { origin != nil }
    var visible: Bool { superview != nil && !isHidden }
    var choices: [InsertCommand] { request?.matches ?? [] }
    var current: InsertCommand? { choices.indices.contains(index) ? choices[index] : nil }
    private var colors: Palette { owner.palette }
    override var isFlipped: Bool { true }
    init(_ workspace: Workspace) {
        owner = workspace
        super.init(frame: .zero)
        wantsLayer = true
        let shade = NSShadow()
        shade.shadowBlurRadius = 16
        shade.shadowOffset = NSSize(width: 0, height: -4)
        shade.shadowColor = NSColor.black.withAlphaComponent(0.17)
        shadow = shade
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        addSubview(scroll)
        tail.isBordered = false
        tail.refusesFirstResponder = true
        tail.target = self
        tail.action = #selector(tailClicked)
        tail.font = .systemFont(ofSize: 12)
        addSubview(tail)
        setAccessibilityLabel("快捷插入")
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved], owner: self, userInfo: nil)
        )
    }
    required init?(coder: NSCoder) { fatalError() }
    func dismiss() {
        removeFromSuperview()
        origin = nil
        request = nil
        mode = .commands
    }
    func typed(_ input: String) {
        if !active && input != "/" && input != "／" { return }
        refresh(allowStart: !active)
    }
    func schedule() {
        guard active, !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queued = false
            if self.active { self.refresh() }
        }
    }
    private func refresh(allowStart: Bool = false) {
        let writer = owner.writer
        if writer.hasMarkedText() {
            isHidden = true
            return
        }
        let text = writer.string as NSString
        guard owner.loaded, owner.editing, owner.versions == nil, !owner.tableEditor.active,
            owner.window?.firstResponder === writer,
            let value = InsertCommand.Request.parse(text, lines: owner.lines, selection: writer.selectedRange())
        else {
            dismiss()
            return
        }
        if allowStart {
            // Only a freshly typed slash can begin a session. Pasting a path,
            // undoing or clicking a slash in an existing file never opens one.
            let line = owner.lines.index(at: value.range.location)
            guard LiveBlock.parse(text, lines: owner.lines)[line] == nil else {
                dismiss()
                return
            }
            origin = value.range.location
        }
        guard origin == value.range.location else {
            dismiss()
            return
        }
        guard !value.matches.isEmpty else {
            request = nil
            removeFromSuperview()
            return
        }
        if value != request {
            request = value
            mode = .commands
            index = 0
            rows = value.rows
            columns = value.columns
            rebuild()
        } else {
            place()
        }
        isHidden = false
    }
    private func rebuild() {
        for button in buttons { button.removeFromSuperview() }
        buttons.removeAll()
        let language = mode == .languages
        rowCount = language ? CodeLanguage.choices.count : choices.count
        scroll.isHidden = mode == .dimensions
        if mode != .dimensions {
            for i in 0..<rowCount {
                let button = InsertRow(
                    frame: NSRect(x: 0, y: CGFloat(i) * rowHeight, width: 244, height: rowHeight))
                button.tag = i
                button.target = self
                button.action = #selector(clicked(_:))
                button.pick = { [weak self] i in self?.choose(i, scrollTo: false) }
                if language {
                    let choice = CodeLanguage.choices[i]
                    button.name = choice.name
                    button.shortcut = choice.quickHint
                } else {
                    let item = choices[i]
                    button.name = item.title
                    button.shortcut = item.hint
                    button.icon = item.symbol
                    if item.kind == .table { button.shortcut = "\(rows) × \(columns)  ›" }
                    if item.kind == .code {
                        button.shortcut =
                            request?.language.isEmpty == false ? String(request!.language.prefix(13)) : "选择语言  ›"
                    }
                }
                button.setAccessibilityLabel(
                    button.shortcut.isEmpty ? button.name : button.name + " " + button.shortcut)
                list.addSubview(button)
                buttons.append(button)
            }
        }
        list.scroll(.zero)
        place()
        choose(index, scrollTo: true)
    }
    func place() {
        guard let request, let window = owner.window, active, !owner.writer.hasMarkedText() else { return }
        let host = owner.background
        let area = owner.scroll.frame.insetBy(dx: 6, dy: 5)
        let range = NSRange(location: request.range.location, length: 0)
        let rect = owner.writer.firstRect(forCharacterRange: range, actualRange: nil)
        anchor = host.convert(window.convertFromScreen(rect), from: nil)
        guard owner.scroll.frame.insetBy(dx: -2, dy: -3).intersects(anchor.insetBy(dx: -1, dy: 0)) else {
            dismiss()
            return
        }
        let below = anchor.minY - area.minY - 5
        let above = area.maxY - anchor.maxY - 5
        let available = max(below, above)
        let height =
            mode == .dimensions
            ? min(220, available)
            : min(7, CGFloat(rowCount), max(1, floor((available - 65) / rowHeight))) * rowHeight + 65
        let width = min(266, area.width)
        let x = max(area.minX, min(area.maxX - width, anchor.minX - 5))
        let y = below >= height || below >= above ? anchor.minY - height - 5 : anchor.maxY + 5
        frame = NSRect(
            x: floor(x), y: floor(min(area.maxY - height, max(y, area.minY))), width: width, height: height)
        if superview == nil { host.addSubview(self, positioned: .above, relativeTo: nil) }
        if mode != .dimensions {
            scroll.frame = NSRect(x: 5, y: 30, width: width - 10, height: height - 65)
            list.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: rowHeight * CGFloat(rowCount))
            for b in buttons {
                b.frame.size.width = scroll.contentSize.width
                b.colors = colors
                b.needsDisplay = true
            }
        }
        tail.frame = NSRect(x: 7, y: height - 31, width: width - 14, height: 25)
        tail.contentTintColor = colors.detail
        needsDisplay = true
    }
    private func choose(_ n: Int, scrollTo: Bool = true) {
        guard rowCount > 0 else { return }
        index = (n + rowCount) % rowCount
        for b in buttons {
            b.chosen = b.tag == index
            b.setAccessibilityValue(b.chosen)
        }
        if scrollTo && buttons.indices.contains(index) { list.scrollToVisible(buttons[index].frame) }
        switch mode {
        case .languages: tail.title = "‹  返回"
        case .dimensions: tail.title = "‹  返回"
        case .commands:
            if current?.kind == .table {
                tail.title = "→  选择行列　或键入 /3x4"
            } else if current?.kind == .code {
                tail.title = "→  选择语言　或键入 /code js"
            } else {
                tail.title = "键入名称筛选　Esc 收起"
            }
        }
        needsDisplay = true
    }
    private func submenu() {
        if current?.kind == .table {
            mode = .dimensions
            rows = min(rows, 6)
            columns = min(columns, 8)
        } else if current?.kind == .code {
            mode = .languages
            index = 0
        } else {
            return
        }
        rebuild()
    }
    @objc private func tailClicked() {
        if mode != .commands {
            index = choices.firstIndex(where: { $0.kind == (mode == .dimensions ? .table : .code) }) ?? 0
            mode = .commands
            rows = request?.rows ?? 3
            columns = request?.columns ?? 3
            rebuild()
        } else if current?.kind == .code || current?.kind == .table {
            submenu()
        } else {
            dismiss()
        }
    }
    @objc private func clicked(_ sender: NSButton) {
        choose(sender.tag, scrollTo: false)
        accept()
    }
    func accept() {
        guard visible, let request, owner.window?.firstResponder === owner.writer, !owner.writer.hasMarkedText(),
            InsertCommand.Request.parse(
                owner.writer.string as NSString, lines: owner.lines, selection: owner.writer.selectedRange())
                == request
        else {
            dismiss()
            return
        }
        var value = request
        let command: InsertCommand
        switch mode {
        case .dimensions:
            guard let table = choices.first(where: { $0.kind == .table }) else { return }
            value.rows = rows
            value.columns = columns
            command = table
        case .languages:
            guard let code = choices.first(where: { $0.kind == .code }),
                CodeLanguage.choices.indices.contains(index)
            else { return }
            value.language = CodeLanguage.choices[index].id
            command = code
        case .commands:
            guard let item = current else { return }
            if item.kind == .code && request.language.isEmpty
                && !["txt", "plain", "text", "plaintext"].contains(request.query)
            {
                submenu()
                return
            }
            command = item
        }
        dismiss()
        let writer = owner.writer
        let change = command.change(value, in: writer.string as NSString)
        guard writer.replace(change) else { return }
        owner.doc?.undoManager?.setActionName("插入" + command.title)
        if owner.mode == 3 { writer.highlight() }
        if command.kind == .table { owner.editTable() }
    }
    func handle(_ action: Selector) -> Bool {
        guard visible, !owner.writer.hasMarkedText() else { return false }
        switch action {
        case #selector(NSResponder.cancelOperation(_:)): dismiss()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)),
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            accept()
        case #selector(NSResponder.moveUp(_:)):
            if mode == .dimensions {
                rows = max(1, rows - 1)
                needsDisplay = true
            } else {
                choose(index - 1)
            }
        case #selector(NSResponder.moveDown(_:)):
            if mode == .dimensions {
                rows = min(6, rows + 1)
                needsDisplay = true
            } else {
                choose(index + 1)
            }
        case #selector(NSResponder.moveLeft(_:)):
            if mode == .dimensions && columns > 1 {
                columns -= 1
                needsDisplay = true
            } else if mode != .commands {
                tailClicked()
            } else {
                dismiss()
                return false
            }
        case #selector(NSResponder.moveRight(_:)):
            if mode == .dimensions {
                columns = min(8, columns + 1)
                needsDisplay = true
            } else if mode == .commands && (current?.kind == .table || current?.kind == .code) {
                submenu()
            } else {
                dismiss()
                return false
            }
        default: return false
        }
        return true
    }
    private var gridSize: NSSize { NSSize(width: (bounds.width - 24) / 8, height: (bounds.height - 68) / 6) }
    override func resetCursorRects() {
        super.resetCursorRects()
        if mode == .dimensions {
            addCursorRect(
                NSRect(x: 12, y: 31, width: bounds.width - 24, height: bounds.height - 68),
                cursor: InkCursor.action)
        }
    }
    private func updateGrid(_ e: NSEvent) -> Bool {
        guard mode == .dimensions else { return false }
        let p = convert(e.locationInWindow, from: nil)
        guard p.x > 12, p.y > 31, p.x < bounds.width - 12, p.y < bounds.height - 37 else { return false }
        columns = min(8, Int((p.x - 12) / gridSize.width) + 1)
        rows = min(6, Int((p.y - 31) / gridSize.height) + 1)
        needsDisplay = true
        return true
    }
    override func mouseMoved(with event: NSEvent) { _ = updateGrid(event) }
    override func mouseDown(with event: NSEvent) { if updateGrid(event) { accept() } }
    override func draw(_ dirtyRect: NSRect) {
        let radius = colors.theme.radius.field + 3
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.6, dy: 0.6), xRadius: radius, yRadius: radius)
        colors.preview.setFill()
        box.fill()
        colors.detail.withAlphaComponent(0.24).setStroke()
        box.stroke()
        let header = mode == .dimensions ? "表格    \(rows) 行 × \(columns) 列" : mode == .languages ? "代码语言" : "快捷插入"
        let note = mode == .dimensions ? "含表头" : "↑ ↓  选择    ↩  插入"
        let detail: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: colors.detail,
        ]
        (header as NSString).draw(
            at: NSPoint(x: 15, y: 8),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: colors.detail,
            ])
        if bounds.width > 220 || mode == .dimensions {
            (note as NSString).draw(
                at: NSPoint(x: bounds.width - 16 - (note as NSString).size(withAttributes: detail).width, y: 9),
                withAttributes: detail)
        }
        colors.detail.withAlphaComponent(0.16).setFill()
        NSRect(x: 10, y: bounds.height - 32, width: bounds.width - 20, height: 1).fill()
        if mode == .dimensions {
            let sz = gridSize
            for r in 0..<6 {
                for c in 0..<8 {
                    let rect = NSRect(
                        x: 12 + CGFloat(c) * sz.width, y: 31 + CGFloat(r) * sz.height, width: sz.width,
                        height: sz.height)
                    let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
                    let on = r < rows && c < columns
                    (on ? colors.accent.withAlphaComponent(0.13) : colors.detail.withAlphaComponent(0.04)).setFill()
                    (on ? colors.accent : colors.detail.withAlphaComponent(0.3)).setStroke()
                    tile.fill()
                    tile.stroke()
                }
            }
        }
    }
}

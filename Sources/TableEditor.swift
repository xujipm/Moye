import AppKit
import WebKit

/// Coalesce typing in one cell into one document undo entry, with no undo
/// group held open across run loop iterations. Store just the edited row.
@MainActor final class RowEdit {
    let offset: Int
    let before: String
    var after: String
    init(_ offset: Int, _ before: String, _ after: String) {
        self.offset = offset
        self.before = before
        self.after = after
    }

    func register(in owner: Workspace, backwards: Bool = true) {
        guard let manager = owner.doc?.undoManager else { return }
        manager.registerUndo(withTarget: owner) { [self] target in
            let from = backwards ? after : before
            let to = backwards ? before : after
            let range = NSRange(location: offset, length: from.utf16.count)
            let current = target.writer.string as NSString
            guard NSMaxRange(range) <= current.length, current.substring(with: range) == from else { return }
            target.tableEditor.finish()
            if target.writeTableRow(Change(range, to)) { register(in: target, backwards: !backwards) }
        }
        manager.setActionName("编辑单元格")
    }
}

@MainActor final class TableEditor: NSObject, NSTextViewDelegate {
    unowned let owner: Workspace
    let field = InlineInput()
    let fieldBox = TableBubble()
    let fieldScroll = NSScrollView()
    let tools = TableBubble()
    let addRow = TableAction("下方插入一行", "plus", action: 0, edge: true)
    let addColumn = TableAction("右侧插入一列", "plus", action: 2, edge: true)
    let actions = [
        TableAction("左对齐", "text.alignleft", action: 4),
        TableAction("居中", "text.aligncenter", action: 5),
        TableAction("右对齐", "text.alignright", action: 6),
        TableAction("下方插入一行", "rectangle.badge.plus", action: 0),
        TableAction("右侧插入一列", "rectangle.split.2x1", action: 2),
        TableAction("更多操作", "ellipsis", action: 7),
    ]
    private var overlay: [NSView] { [tools, fieldBox, addRow, addColumn] }
    private var hover: CellSpot?
    private var originLine = 0
    private var revision: UInt64 = 0
    private var transaction: RowEdit?
    private var pendingReveal = false
    private var queued = false
    private var setting = false
    private(set) var grid = MarkdownTable.empty
    private(set) var row = 0
    private(set) var column = 0
    private(set) var active = false
    private(set) var writing = false
    var line: Int { originLine + row + (row > 0 ? 1 : 0) }
    private var host: NSView { owner.background }
    private var instant: Bool { owner.mode == 3 }
    private var viewport: NSRect { instant ? owner.scroll.frame : owner.preview.web.frame }
    private var valid: Bool { active && owner.loaded && revision == owner.contentRevision }

    init(_ workspace: Workspace) {
        owner = workspace
        super.init()
        field.editor = self
        field.delegate = self
        field.isRichText = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.drawsBackground = false
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.minSize = .zero
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.lineFragmentPadding = 0
        fieldScroll.drawsBackground = false
        fieldScroll.borderType = .noBorder
        fieldScroll.documentView = field
        fieldBox.field = true
        fieldBox.addSubview(fieldScroll)
        for (index, button) in actions.enumerated() {
            button.frame = NSRect(x: 5 + index * 30 + (index >= 3 ? 6 : 0), y: 4, width: 30, height: 28)
            tools.addSubview(button)
        }
        for button in actions + [addRow, addColumn] {
            button.target = self
            button.action = #selector(tapped(_:))
        }
        tools.frame.size = NSSize(width: 196, height: 36)
        tools.setAccessibilityLabel("表格工具")
        tools.shadow = NSShadow()
        tools.shadow?.shadowBlurRadius = 7
        tools.shadow?.shadowOffset = NSSize(width: 0, height: -1)
        tools.shadow?.shadowColor = NSColor.black.withAlphaComponent(0.1)
    }

    private func show(_ view: NSView, at rect: NSRect) {
        if view.superview == nil { host.addSubview(view, positioned: .above, relativeTo: nil) }
        if view.frame != rect { view.frame = rect }
        view.isHidden = false
        view.needsDisplay = true
    }
    private func clearEdges() {
        hover = nil
        addRow.isHidden = true
        addColumn.isHidden = true
    }
    private func edges(_ spot: CellSpot) {
        guard viewport.intersects(spot.rect), owner.window?.attachedSheet == nil else {
            clearEdges()
            return
        }
        hover = spot
        let area = viewport.insetBy(dx: 2, dy: 2)
        let r = spot.rect
        let bounds = spot.table
        let rx = max(area.minX, bounds.minX - 23)
        let cy = max(area.minY, min(area.maxY - 22, bounds.minY - 22))
        for button in [addRow, addColumn] { button.colors = owner.palette }
        let rowBox = NSRect(x: rx, y: r.midY - 11, width: 22, height: 22)
        let columnBox = NSRect(x: r.midX - 11, y: cy, width: 22, height: 22)
        if area.contains(rowBox) { show(addRow, at: rowBox) } else { addRow.isHidden = true }
        if area.contains(columnBox) && (!active || !columnBox.intersects(tools.frame)) {
            show(addColumn, at: columnBox)
        } else {
            addColumn.isHidden = true
        }
    }

    private func position(_ spot: CellSpot) {
        guard valid, spot.line == line, spot.column == column else { return }
        let area = viewport.insetBy(dx: 1, dy: 1)
        let visible = spot.rect.intersection(area).intersection(spot.table)
        if visible.isNull || visible.width < 20 || visible.height < 11 {
            fieldBox.isHidden = true
            tools.isHidden = true
            clearEdges()
            return
        }
        let width = min(area.width, max(64, visible.width))
        let height = min(area.height, max(31, visible.height))
        let rect = NSRect(
            x: min(area.maxX - width, max(area.minX, visible.minX)),
            y: min(area.maxY - height, max(area.minY, visible.midY - height / 2)),
            width: width, height: height)
        let size = CGFloat(Prefs.size) + (instant ? 0 : 0.2)
        fieldBox.colors = owner.palette
        show(fieldBox, at: rect)
        let inner = fieldBox.bounds.insetBy(dx: min(10, width / 6), dy: 4)
        fieldScroll.frame = inner
        field.textContainerInset = NSSize(width: 0, height: max(0, floor((inner.height - size * 1.24) / 2)))
        field.minSize = NSSize(width: 0, height: inner.height)
        field.setFrameSize(NSSize(width: inner.width, height: inner.height))
        field.sizeToFit()
        field.scrollRangeToVisible(field.selectedRange())
        let w = tools.frame.width
        let h = tools.frame.height
        let left = max(area.minX + 2, min(rect.midX - w / 2, area.maxX - w - 2))
        let above = min(spot.table.maxY + 5, area.maxY - h - 3)
        let top = above >= rect.maxY - 1 ? above : max(area.minY + 3, rect.minY - h - 4)
        tools.colors = owner.palette
        show(tools, at: NSRect(x: floor(left), y: floor(top), width: w, height: h))
        if let hover, hover.line != line || hover.column != column { edges(hover) } else { edges(spot) }
        if pendingReveal, let window = owner.window {
            pendingReveal = false
            window.makeFirstResponder(field)
            field.setSelectedRange(NSRange(location: 0, length: field.string.utf16.count))
        }
    }
    func track(_ e: NSEvent) {
        guard
            e.type == .leftMouseDown || e.type == .rightMouseDown || e.type == .mouseMoved || e.type == .scrollWheel
        else { return }
        guard active || hover != nil || (e.type == .mouseMoved && instant) else { return }
        let p = host.convert(e.locationInWindow, from: nil)
        if overlay.contains(where: { $0.superview != nil && !$0.isHidden && $0.frame.contains(p) }) { return }
        if e.type == .leftMouseDown || e.type == .rightMouseDown {
            finish()
            return
        }
        if e.type == .scrollWheel {
            clearEdges()
            return
        }
        guard viewport.contains(p) else {
            clearEdges()
            return
        }
        if instant,
            let spot = owner.writer.live.cell(
                at: owner.writer.convert(p, from: host), writer: owner.writer, in: host)
        {
            edges(spot)
        } else if let hover, !hover.table.insetBy(dx: -24, dy: -23).contains(p) {
            clearEdges()
        }
    }
    func webFrame(_ kind: String, data: [CGFloat]) {
        guard owner.showsPreview, owner.loaded, owner.versions == nil else { return }
        // Native tracking keeps the buttons reachable across the small gap
        // between a WebKit cell and the edge of the document.
        guard data.count == 10, data.allSatisfy({ $0.isFinite && abs($0) < 100_000_000 }) else { return }
        func rect(_ i: Int) -> NSRect {
            NSRect(
                x: viewport.minX + data[i], y: viewport.maxY - data[i + 1] - data[i + 3], width: data[i + 2],
                height: data[i + 3])
        }
        let hit = CellSpot(line: Int(data[0]), column: Int(data[1]), rect: rect(2), table: rect(6))
        if kind == "tableHover" { edges(hit) } else { position(hit) }
    }
    private func webFocus(_ line: Int, _ column: Int, reveal: Bool) {
        guard owner.preview.ready else { return }
        owner.preview.web.callAsyncJavaScript(
            "window.moyeCell(line,column,reveal)",
            arguments: ["line": line, "column": column, "reveal": reveal], in: nil, in: .page,
            completionHandler: nil)
    }
    func refreshSoon() {
        guard active, !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.refresh()
        }
    }
    func refresh() {
        guard valid, !writing else { return }
        if instant {
            let writer = owner.writer
            if pendingReveal {
                writer.scrollRangeToVisible(NSRange(location: owner.lines.start(line), length: 0))
                writer.highlight()
            }
            if let spot = writer.live.cell(line: line, column: column, writer: writer, in: host) {
                position(spot)
            } else if pendingReveal {
                wideTableFallback()
            }
        } else if owner.showsPreview && !owner.needsPreview && !owner.preview.rendering {
            webFocus(line, column, reveal: pendingReveal)
        }
    }
    private func wideTableFallback() {
        let target = line
        let c = column
        finish()
        owner.setMode(1)
        owner.editTable(line: target, column: c)
    }
    func begin(_ source: MarkdownTable.Source, row: Int, column: Int) {
        if active { finish() }
        grid = source.grid
        revision = owner.contentRevision
        originLine = source.span.lowerBound
        active = true
        if instant { owner.writer.live.editingTable = originLine }
        focus(row, column)
    }
    func focus(_ r: Int, _ c: Int) {
        guard valid else {
            finish()
            return
        }
        transaction = nil
        row = max(0, min(grid.height - 1, r))
        column = max(0, min(grid.width - 1, c))
        clearEdges()
        setting = true
        field.string = grid.rows[row][column]
        let rule = grid.rules[column]
        let index = rule.hasSuffix(":") ? (rule.hasPrefix(":") ? 1 : 2) : 0
        field.alignment = [.left, .center, .right][index]
        restyle()
        field.setAccessibilityLabel("表格，第 \(row+1) 行，第 \(column+1) 列")
        for button in actions {
            button.selected = button.tag == index + 4
            button.setAccessibilityValue(button.selected)
            button.isEnabled = allowed(button.tag)
        }
        setting = false
        owner.updateLocation()
        pendingReveal = true
        if instant { owner.writer.highlight() } else { owner.flushPreview() }
        refresh()
    }
    func restyle() {
        guard active else {
            clearEdges()
            return
        }
        let color = owner.palette
        field.font = owner.writer.typography.prose(Prefs.size, weight: row == 0 ? .semibold : .regular)
        field.textColor = color.text
        field.insertionPointColor = color.accent
        field.selectedTextAttributes = [.backgroundColor: color.accent.withAlphaComponent(0.18)]
        for button in actions {
            button.colors = color
            button.needsDisplay = true
        }
        refreshSoon()
    }
    func step(_ delta: Int) {
        guard valid else { return }
        let total = grid.height * grid.width
        let next = (row * grid.width + column + delta + total) % total
        focus(next / grid.width, next % grid.width)
    }

    func textDidChange(_ notification: Notification) {
        guard valid, !setting, !field.hasMarkedText() else { return }
        let value = field.string
        guard grid.rows[row][column] != value else { return }
        var values = grid.rows[row]
        values[column] = value
        let range = owner.lines.range(line)
        let encoded = grid.encodedRow(values)
        let old = (owner.writer.string as NSString).substring(with: range)
        guard old != encoded else { return }
        writing = true
        defer {
            writing = false
            refreshSoon()
        }
        guard owner.writeTableRow(Change(range, encoded)) else {
            finish()
            return
        }
        if let transaction {
            transaction.after = encoded
        } else {
            let edit = RowEdit(range.location, old, encoded)
            transaction = edit
            edit.register(in: owner)
        }
        grid.rows[row] = values
        revision = owner.contentRevision
    }
    func endGroup() { transaction = nil }
    func cancel() {
        let changed = valid && transaction != nil
        finish()
        if changed { owner.doc?.undoManager?.undo() }
    }
    func finish() {
        clearEdges()
        guard active else { return }
        active = false
        pendingReveal = false
        transaction = nil
        if owner.window?.firstResponder === field {
            owner.window?.makeFirstResponder(owner.editing ? owner.writer : owner.preview.web)
        }
        for view in overlay { view.removeFromSuperview() }
        if owner.loaded { owner.updateLocation() }
        if instant {
            owner.writer.live.editingTable = nil
            if owner.loaded { owner.writer.highlight() }
        } else {
            webFocus(-1, 0, reveal: false)
        }
    }
    private func allowed(_ action: Int) -> Bool {
        switch action {
        case 0: return (grid.height + 1) * grid.width <= MarkdownTable.maxCells
        case 1: return row > 0
        case 2:
            return grid.width < MarkdownTable.maxColumns && grid.height * (grid.width + 1) <= MarkdownTable.maxCells
        case 3: return grid.width > 1
        default: return true
        }
    }
    func addCommands(to menu: NSMenu) {
        menu.autoenablesItems = false
        for (tag, title) in ["下方插入一行", "删除此行", "右侧插入一列", "删除此列", "左对齐", "居中", "右对齐"].enumerated() {
            if tag == 4 { menu.divider() }
            menu.command(title, #selector(menuItem(_:)), target: self, tag: tag)
            menu.items.last?.isEnabled = allowed(tag)
        }
    }
    @objc private func menuItem(_ sender: NSMenuItem) { change(sender.tag) }
    @objc private func tapped(_ sender: TableAction) {
        if sender.edge, let spot = hover, !active || spot.line != line || spot.column != column {
            owner.editTable(line: spot.line, column: spot.column)
        }
        guard valid else { return }
        if sender.tag == 7 {
            let menu = NSMenu()
            addCommands(to: menu)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: sender)
        } else {
            change(sender.tag)
        }
    }
    private func update(_ next: MarkdownTable, row r: Int, column c: Int, action: String) {
        guard valid, !field.hasMarkedText(), next != grid else { return }
        let range = NSUnionRange(owner.lines.range(originLine), owner.lines.range(originLine + grid.height))
        writing = true
        owner.editBlock(Change(range, next.markdown), action: action)
        writing = false
        guard owner.contentRevision != revision else { return }
        revision = owner.contentRevision
        grid = next
        focus(r, c)
    }
    func change(_ operation: Int) {
        guard valid, allowed(operation) else { return }
        var next = grid
        var r = row
        var c = column
        switch operation {
        case 0:
            next.insertRow(after: row)
            r += 1
        case 1: next.removeRow(row)
        case 2:
            next.insertColumn(after: column)
            c += 1
        case 3: next.removeColumn(column)
        case 4...6: next.rules[column] = [":---", ":---:", "---:"][operation - 4]
        default: return
        }
        update(next, row: r, column: c, action: operation >= 4 ? "调整列对齐" : "修改表格行列")
    }
    func paste(_ text: String) {
        guard valid else { return }
        var next = grid
        guard next.paste(text, row: row, column: column) else {
            owner.announce("请检查引号与表格大小，最多 128 列、10 万格", seconds: 5)
            NSSound.beep()
            return
        }
        update(next, row: row, column: column, action: "粘贴表格")
    }
}

extension Workspace {
    func writeTableRow(_ change: Change) -> Bool {
        guard loaded, !writer.hasMarkedText(), NSMaxRange(change.range) <= lines.length else { return false }
        let manager = doc?.undoManager
        manager?.disableUndoRegistration()
        defer { manager?.enableUndoRegistration() }
        let anchor = editing ? editorAnchor() : nil
        guard writer.replace(change, keepSelection: true) else { return false }
        if mode == 3 { writer.highlight() }
        if let anchor { restoreEditor(anchor) }
        return true
    }

    func editTable(line requested: Int? = nil, column: Int? = nil) {
        guard let window, window.attachedSheet == nil, loaded, !writer.hasMarkedText() else { return }
        let selected = writer.selectedRange()
        let text = writer.string as NSString
        guard lines.length == text.length, selected.location != NSNotFound, NSMaxRange(selected) <= text.length
        else { return }
        var line = requested ?? lines.index(at: selected.location)
        var source = MarkdownTable.source(text, lines: lines, line: line)
        var cell = column ?? source?.column(in: text, line: lines.range(line), caret: selected.location) ?? 0
        if source == nil {
            guard requested == nil else {
                announce("这张表格需在源码中编辑，按 ⌘1 切换", seconds: 4)
                return
            }
            var grid = MarkdownTable.empty
            if selected.length > 0, !grid.paste(text.substring(with: selected), row: 0, column: 0) {
                announce("无法插入表格，请检查所选内容的格式与大小", seconds: 4)
                return
            }
            let before =
                selected.location == 0
                ? ""
                : text.character(at: selected.location - 1) != 10
                    ? "\n\n" : selected.location > 1 && text.character(at: selected.location - 2) != 10 ? "\n" : ""
            let end = NSMaxRange(selected)
            let after = end < text.length && text.character(at: end) != 10 ? "\n\n" : "\n"
            guard writer.replace(Change(selected, before + grid.markdown + after)) else { return }
            doc?.undoManager?.setActionName("插入表格")
            line = lines.index(at: selected.location + before.utf16.count)
            cell = 0
            source = MarkdownTable.source(writer.string as NSString, lines: lines, line: line)
        }
        guard let source else { return }
        let row = source.row(for: line)
        if mode == 0 {
            let n = source.span.lowerBound + row + (row > 0 ? 1 : 0)
            let range = lines.range(n)
            let select = source.cellRange(in: writer.string as NSString, line: range, column: cell)
            window.makeFirstResponder(writer)
            writer.setSelectedRange(select)
            writer.scrollRangeToVisible(select)
            return
        }
        tableEditor.begin(source, row: row, column: cell)
    }

    /// NSTextView selects the replacement on Undo, which would turn a
    /// picture or table back into source. Restore the real selection after
    /// the text system finishes the complete undo/redo group.
    private func rememberSelection(before: NSRange, after: NSRange) {
        doc?.undoManager?.registerUndo(withTarget: self) { target in
            target.pendingUndoSelection = before
            target.rememberSelection(before: after, after: before)
        }
    }
    @objc func finishBlockUndo(_ note: Notification) {
        guard let manager = note.object as? UndoManager, manager === doc?.undoManager,
            let selection = pendingUndoSelection
        else { return }
        pendingUndoSelection = nil
        guard loaded, NSMaxRange(selection) <= (writer.string as NSString).length else { return }
        writer.setSelectedRange(selection)
        if mode == 3 { writer.highlight() }
    }

    /// Change just the source block, using the document's own text system so
    /// other views and a single Undo see the same complete edit.
    func editBlock(_ change: Change, action: String) {
        guard loaded, !writer.hasMarkedText(), NSMaxRange(change.range) <= (writer.string as NSString).length else {
            return
        }
        let anchor = editing ? editorAnchor() : nil
        let selected = writer.selectedRange()
        if writer.replace(change, keepSelection: true) {
            rememberSelection(before: selected, after: writer.selectedRange())
            doc?.undoManager?.setActionName(action)
            if mode == 3 { writer.highlight() }
            if let anchor { restoreEditor(anchor) }
        }
    }
}

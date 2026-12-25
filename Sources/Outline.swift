import AppKit

/// Keep source indexes separate from the filtered, folded outline rows.
/// A section includes all deeper headings, right up to its next peer.
struct SectionIndex {
    private struct ID: Hashable {
        let level: Int
        let title: String
        let ordinal: Int
    }
    private var identifiers = [ID]()
    private var folded = Set<ID>()
    private(set) var ends = [Int]()
    private(set) var parents = [Int?]()
    private(set) var branches = [Int]()
    var hasFolds: Bool { !folded.isEmpty }

    mutating func rebuild(_ headings: [Heading]) {
        let count = headings.count
        ends = Array(repeating: count, count: count)
        parents = Array(repeating: nil, count: count)
        identifiers.removeAll(keepingCapacity: true)
        var ancestors = [Int]()
        var seen = [ID: Int]()
        for (i, h) in headings.enumerated() {
            while let top = ancestors.last, headings[top].level >= h.level {
                ends[ancestors.removeLast()] = i
            }
            parents[i] = ancestors.last
            ancestors.append(i)
            let key = ID(level: h.level, title: h.title, ordinal: 0)
            identifiers.append(ID(level: h.level, title: h.title, ordinal: seen[key, default: 0]))
            seen[key, default: 0] += 1
        }
        branches = headings.indices.filter { hasChildren($0) }
        folded.formIntersection(branches.map { identifiers[$0] })
    }
    func hasChildren(_ i: Int) -> Bool { ends.indices.contains(i) && ends[i] > i + 1 }
    func isFolded(_ i: Int) -> Bool { identifiers.indices.contains(i) && folded.contains(identifiers[i]) }
    mutating func toggle(_ i: Int) {
        guard hasChildren(i) else { return }
        if !folded.insert(identifiers[i]).inserted { folded.remove(identifiers[i]) }
    }
    mutating func toggleAll() {
        if hasFolds { folded.removeAll() } else { folded = Set(branches.map { identifiers[$0] }) }
    }
    func rows(_ headings: [Heading], search: String) -> [Int] {
        if !search.isEmpty {
            return headings.indices.filter { headings[$0].title.localizedStandardContains(search) }
        }
        var i = 0
        var visible = [Int]()
        while i < headings.count {
            visible.append(i)
            i = isFolded(i) ? ends[i] : i + 1
        }
        return visible
    }
    func canMove(_ i: Int, before dst: Int, headings: [Heading]) -> Bool {
        guard ends.indices.contains(i), dst >= 0, dst <= ends.count, !(i...ends[i]).contains(dst),
            !headings[i].embedded, dst == ends.count || !headings[dst].embedded
        else { return false }
        // Do not silently make the next, deeper heading a child of the moved section.
        return dst == ends.count || headings[dst].level <= headings[i].level
    }
    func move(_ i: Int, before dst: Int, headings: [Heading], lines: Lines, text: NSString) -> Change? {
        guard canMove(i, before: dst, headings: headings), text.length == lines.length else { return nil }
        func boundary(_ n: Int) -> Int { n < headings.count ? lines.start(headings[n].line) : lines.length }
        let lo = boundary(min(i, dst))
        let split = boundary(dst < i ? i : ends[i])
        let hi = boundary(max(ends[i], dst))
        guard lo < split, split < hi else { return nil }
        // Retain the original blank-line separators and whether the document
        // ends in a newline even when its last section is moved to the top.
        func part(_ start: Int, _ end: Int) -> (String, String) {
            var k = end
            while k > start, text.character(at: k - 1) == 10 { k -= 1 }
            return (
                text.substring(with: NSRange(location: start, length: k - start)),
                text.substring(with: NSRange(location: k, length: end - k))
            )
        }
        let (a, gap) = part(lo, split)
        let (b, tail) = part(split, hi)
        let front = b + gap
        return Change(NSRange(location: lo, length: hi - lo), front + a + tail, dst < i ? 0 : front.utf16.count)
    }
}

@MainActor private final class OutlineCell: NSTableCellView {
    let arrow = NSButton()
    let caption = NSTextField(labelWithString: "")
    var inset: CGFloat = 0
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        arrow.isBordered = false
        arrow.refusesFirstResponder = true
        arrow.imagePosition = .imageOnly
        arrow.contentTintColor = .secondaryLabelColor
        addSubview(arrow)
        caption.lineBreakMode = .byTruncatingTail
        addSubview(caption)
        textField = caption
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        arrow.frame = NSRect(x: inset, y: floor((bounds.height - 22) / 2), width: 19, height: 22)
        caption.frame = NSRect(
            x: inset + 20, y: floor((bounds.height - 19) / 2), width: max(0, bounds.width - inset - 27), height: 19)
    }
}

extension Workspace {
    private static let sectionType = NSPasteboard.PasteboardType("me.xuji.moye.section")
    var headingQuery: String { outlineSearch.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    func setupOutlineControls(in content: NSView) {
        foldAll.frame = NSRect(x: 161, y: 516, width: 30, height: 27)
        foldAll.autoresizingMask = [.minXMargin, .minYMargin]
        foldAll.isBordered = false
        foldAll.imagePosition = .imageOnly
        foldAll.contentTintColor = .secondaryLabelColor
        foldAll.target = self
        foldAll.action = #selector(toggleSections)
        foldAll.isHidden = true
        content.addSubview(foldAll)
        outlineSearch.frame = NSRect(x: 12, y: 483, width: 181, height: 28)
        outlineSearch.autoresizingMask = [.width, .minYMargin]
        outlineSearch.onChange = { [weak self] in self?.searchHeadings() }
        outlineSearch.onSubmit = { [weak self] _ in
            guard let self, let i = self.visibleHeadings.first else { return }
            self.jump(self.headings[i].line)
        }
        outlineSearch.onCancel = { [weak self] in
            guard let self else { return }
            if !self.outlineSearch.stringValue.isEmpty {
                self.outlineSearch.clearValue()
            } else {
                self.window?.makeFirstResponder(self.editing ? self.writer : self.preview.web)
            }
        }
        content.addSubview(outlineSearch)
        toc.registerForDraggedTypes([Self.sectionType])
        toc.setDraggingSourceOperationMask(.move, forLocal: true)
        toc.setDraggingSourceOperationMask([], forLocal: false)
        toc.setAccessibilityLabel("文稿大纲")
    }
    func updateHeadings(_ items: [Heading]) {
        guard headings != items else { return }
        headings = items
        outline.rebuild(items)
        reloadOutline()
    }
    func reloadOutline() {
        let query = headingQuery
        visibleHeadings = outline.rows(headings, search: query)
        let label = outline.hasFolds ? "全部展开" : "全部折叠"
        foldAll.image = symbol(
            outline.hasFolds ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", label)
        foldAll.toolTip = label
        foldAll.setAccessibilityLabel(label)
        foldAll.isHidden = outline.branches.isEmpty || !query.isEmpty
        emptyOutline.stringValue = query.isEmpty ? "写下标题，大纲便会出现" : "未找到相关标题"
        emptyOutline.isHidden = !visibleHeadings.isEmpty
        toc.reloadData()
        updateLocation()
    }
    @objc func searchHeadings() {
        reloadOutline()
        if !visibleHeadings.isEmpty { toc.scrollRowToVisible(0) }
    }
    @objc func toggleSections() {
        outline.toggleAll()
        reloadOutline()
    }
    @objc func toggleSection(_ sender: NSButton) {
        outline.toggle(sender.tag)
        reloadOutline()
    }
    func selectHeading(at line: Int) {
        var lo = 0
        var hi = visibleHeadings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[visibleHeadings[mid]].line <= line { lo = mid + 1 } else { hi = mid }
        }
        let row = lo - 1
        if row == toc.selectedRow { return }
        if row >= 0 {
            toc.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            toc.deselectAll(nil)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { visibleHeadings.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HeadingRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleHeadings.indices.contains(row) else { return nil }
        let index = visibleHeadings[row]
        let h = headings[index]
        let id = NSUserInterfaceItemIdentifier("OutlineCell")
        let cell = toc.makeView(withIdentifier: id, owner: self) as? OutlineCell ?? OutlineCell()
        cell.identifier = id
        cell.caption.stringValue = h.title
        cell.caption.font = writer.typography.prose(
            h.level == 1 ? 13.5 : 13, weight: h.level == 1 ? .semibold : .regular)
        cell.caption.textColor =
            toc.selectedRow == row ? palette.accent : (h.level < 3 ? palette.text : palette.detail)
        cell.arrow.contentTintColor = palette.detail
        cell.toolTip = h.title + " · 第 \(h.line+1) 行" + (headingQuery.isEmpty && !h.embedded ? " · 拖动可调整章节顺序" : "")
        cell.inset = headingQuery.isEmpty ? 12 + CGFloat(h.level - 1) * 11 : 1
        let closed = outline.isFolded(index)
        let label = (closed ? "展开" : "折叠") + h.title
        cell.arrow.isHidden = !headingQuery.isEmpty || !outline.hasChildren(index)
        if !cell.arrow.isHidden {
            cell.arrow.image = symbol(closed ? "chevron.right" : "chevron.down", label)
                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
            cell.arrow.toolTip = label
            cell.arrow.setAccessibilityLabel(label)
            cell.arrow.tag = index
            cell.arrow.target = self
            cell.arrow.action = #selector(toggleSection(_:))
        }
        cell.needsLayout = true
        return cell
    }
    @objc func outlineClicked() {
        if visibleHeadings.indices.contains(toc.selectedRow) {
            jump(headings[visibleHeadings[toc.selectedRow]].line)
        }
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView, table === toc else { return }
        let range = toc.rows(in: toc.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<NSMaxRange(range) {
            guard visibleHeadings.indices.contains(row), headings.indices.contains(visibleHeadings[row]),
                let cell = toc.view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCell
            else { continue }
            let level = headings[visibleHeadings[row]].level
            cell.caption.textColor =
                row == toc.selectedRow ? palette.accent : (level < 3 ? palette.text : palette.detail)
        }
    }
    private var maySort: Bool {
        loaded && headingQuery.isEmpty && !writer.hasMarkedText() && !needsPreview && !preview.rendering
            && lastPreviewError == nil
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard maySort, visibleHeadings.indices.contains(row) else { return nil }
        let i = visibleHeadings[row]
        guard !headings[i].embedded else { return nil }
        let item = NSPasteboardItem()
        item.setString("\(contentRevision)/\(i)", forType: Self.sectionType)
        return item
    }
    private func drop(_ info: NSDraggingInfo, _ row: Int) -> (Int, Int)? {
        guard maySort, info.draggingSource as? NSTableView === toc, row >= 0, row <= visibleHeadings.count,
            let parts = info.draggingPasteboard.string(forType: Self.sectionType)?.split(separator: "/"),
            parts.count == 2, UInt64(parts[0]) == contentRevision, let i = Int(parts[1])
        else { return nil }
        let dst = row == visibleHeadings.count ? headings.count : visibleHeadings[row]
        guard outline.canMove(i, before: dst, headings: headings) else { return nil }
        return (i, dst)
    }
    func tableView(
        _ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        var target = row
        if operation == .on, visibleHeadings.indices.contains(row),
            toc.convert(info.draggingLocation, from: nil).y > toc.rect(ofRow: row).midY
        {
            target += 1
        }
        guard drop(info, target) != nil else { return [] }
        tableView.setDropRow(target, dropOperation: .above)
        return .move
    }
    func tableView(
        _ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
        dropOperation operation: NSTableView.DropOperation
    ) -> Bool {
        guard let (i, dst) = drop(info, row) else { return false }
        return moveSection(i, before: dst)
    }
    @discardableResult func moveSection(_ i: Int, before dst: Int) -> Bool {
        guard maySort,
            let edit = outline.move(
                i, before: dst, headings: headings, lines: lines, text: writer.string as NSString)
        else { return false }
        tableEditor.finish()
        guard writer.replace(edit) else { return false }
        doc?.undoManager?.setActionName("移动章节")
        if mode == 3 { writer.highlight() }
        jump(lines.index(at: edit.selected.location))
        flushPreview()
        return true
    }
}

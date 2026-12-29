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
    /// Count actual ancestors. A document starting at ## and one jumping
    /// from ## to ##### should not reserve space for missing levels.
    func depth(at i: Int) -> Int {
        guard parents.indices.contains(i) else { return 0 }
        var parent = parents[i]
        var count = 0
        while let index = parent {
            count += 1
            parent = parents[index]
        }
        return count
    }
    // Reuse the same disambiguation as folding for repeated headings.
    func occurrence(at i: Int) -> Int { identifiers.indices.contains(i) ? identifiers[i].ordinal : 0 }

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

extension Workspace {
    private static let sectionType = NSPasteboard.PasteboardType("me.xuji.moye.section")
    var headingQuery: String { outlineSearch.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    func setupOutlineControls(in content: NSView) {
        outlineTitle.frame = NSRect(x: 18, y: 516, width: 106, height: 32)
        outlineTitle.autoresizingMask = [.width, .minYMargin]
        outlineTitle.setAccessibilityElement(true)
        outlineTitle.setAccessibilityRole(.staticText)
        outlineTitle.setAccessibilityLabel("文稿目录")
        content.addSubview(outlineTitle)
        for control in [outlineFind, foldAll] {
            control.isBordered = false
            control.imagePosition = .imageOnly
            control.refusesFirstResponder = true
            control.target = self
            content.addSubview(control)
        }
        foldAll.frame = NSRect(x: 163, y: 518, width: 28, height: 28)
        foldAll.autoresizingMask = [.minXMargin, .minYMargin]
        foldAll.action = #selector(toggleSections)
        foldAll.isHidden = true
        outlineFind.action = #selector(toggleOutlineSearch)
        outlineSearch.frame = NSRect(x: 43, y: 517, width: 145, height: 30)
        outlineSearch.autoresizingMask = [.width, .minYMargin]
        outlineSearch.isHidden = true
        outlineSearch.onReveal = { [weak self] in self?.presentOutlineSearch(true) }
        outlineSearch.onChange = { [weak self] in self?.searchHeadings() }
        outlineSearch.onNavigate = { [weak self] delta in self?.moveOutlineResult(delta) }
        outlineSearch.onSubmit = { [weak self] _ in
            guard let self else { return }
            let row = max(0, self.toc.selectedRow)
            guard self.visibleHeadings.indices.contains(row) else { return }
            self.jump(self.headings[self.visibleHeadings[row]].line)
        }
        outlineSearch.onCancel = { [weak self] in
            guard let self else { return }
            if !self.outlineSearch.stringValue.isEmpty {
                self.outlineSearch.clearValue()
            } else {
                self.closeOutlineSearch()
            }
        }
        content.addSubview(outlineSearch)
        presentOutlineSearch(false)
        toc.registerForDraggedTypes([Self.sectionType])
        toc.setDraggingSourceOperationMask(.move, forLocal: true)
        toc.setDraggingSourceOperationMask([], forLocal: false)
        toc.setAccessibilityLabel("文稿目录")
    }
    func presentOutlineSearch(_ show: Bool) {
        let opening = show && outlineSearch.isHidden
        outlineSearch.isHidden = !show
        foldAll.isHidden = show || outline.branches.isEmpty
        let label = show ? "返回目录" : "查找标题"
        outlineFind.mark = show ? .back : .search
        outlineFind.setAccessibilityLabel(label)
        outlineFind.toolTip = label
        arrangeDirectory()
        if opening { InkMotion.fadeIn(outlineSearch) }
    }
    @objc func toggleOutlineSearch() {
        if outlineSearch.isHidden { outlineSearch.focus() } else { closeOutlineSearch() }
    }
    func closeOutlineSearch() {
        if priorOutlineQuery != nil {
            endChapterSearch()
            return
        }
        window?.makeFirstResponder(editing ? writer : preview.web)
        outlineSearch.stringValue = ""
        presentOutlineSearch(false)
        reloadOutline()
    }
    func moveOutlineResult(_ delta: Int) {
        let count = visibleHeadings.count
        guard count > 0 else { return }
        let current = toc.selectedRow < 0 ? (delta > 0 ? -1 : 0) : toc.selectedRow
        let next = (current + delta + count) % count
        toc.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        toc.scrollRowToVisible(next)
    }
    func updateHeadings(_ items: [Heading]) {
        if !needsPreview { writer.styleSourceHeadings(items, lines: lines) }
        guard headings != items else { return }
        chapterStrip.headingsChanged()
        headings = items
        outline.rebuild(items)
        chapterStrip.arrange()
        reloadOutline()
    }
    func reloadOutline() {
        let query = headingQuery
        visibleHeadings = outline.rows(headings, search: query)
        let label = outline.hasFolds ? "全部展开" : "全部折叠"
        foldAll.mark = outline.hasFolds ? .openAll : .closeAll
        foldAll.toolTip = label
        foldAll.setAccessibilityLabel(label)
        presentOutlineSearch(!outlineSearch.isHidden || !query.isEmpty)
        toc.rowHeight = query.isEmpty ? palette.theme.outlineRow : 48
        emptyOutline.stringValue = query.isEmpty ? "写下标题，便有了目录" : "未找到相关标题"
        emptyOutline.isHidden = !visibleHeadings.isEmpty
        readingRows = rowsOnPage()
        toc.reloadData()
        measureOutlineRail()
        updateLocation()
        arrangeStatus()
    }
    @objc func searchHeadings() {
        reloadOutline()
        if !visibleHeadings.isEmpty && !headingQuery.isEmpty {
            toc.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            toc.scrollRowToVisible(0)
        }
    }
    @objc func toggleSections() {
        outline.toggleAll()
        reloadOutline()
    }
    @objc func toggleSection(_ sender: NSButton) {
        outline.toggle(sender.tag)
        reloadOutline()
    }
    func headingRow(at line: Int) -> Int {
        var lo = 0
        var hi = visibleHeadings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[visibleHeadings[mid]].line <= line { lo = mid + 1 } else { hi = mid }
        }
        return lo - 1
    }
    private func rowsOnPage() -> Range<Int> {
        guard headingQuery.isEmpty, let readingLines, !visibleHeadings.isEmpty else { return 0..<0 }
        let start = max(0, headingRow(at: readingLines.lowerBound))
        return start..<(headingRow(at: readingLines.upperBound) + 1)
    }
    func setReadingLines(_ span: ClosedRange<Int>?) {
        guard span != readingLines else { return }
        readingLines = span
        let rows = rowsOnPage()
        if rows == readingRows { return }
        readingRows = rows
        refreshVisibleHeadings()
    }
    func selectHeading(at line: Int) {
        guard !outlineSearch.hasFocus, headingQuery.isEmpty else { return }
        let row = headingRow(at: line)
        guard row != toc.selectedRow else { return }
        if row < 0 {
            toc.deselectAll(nil)
            return
        }
        toc.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        revealSelectedHeading()
    }

    func revealSelectedHeading() {
        let row = toc.selectedRow
        guard !sidebar.isHidden, !outlineSearch.hasFocus, headingQuery.isEmpty,
            visibleHeadings.indices.contains(row)
        else { return }
        // Keep the whole highlighted passage together if it fits. In a
        // very short window the current row still takes priority.
        var box = toc.rect(ofRow: row)
        let height = toc.visibleRect.height
        if readingRows.contains(row) {
            let start = toc.rect(ofRow: readingRows.lowerBound)
            let page = start.union(toc.rect(ofRow: readingRows.upperBound - 1))
            if page.height <= height { box = page }
        }
        let room = min(toc.rowHeight * 2, max(0, (height - box.height) / 2))
        let context = box.insetBy(dx: 0, dy: -room).intersection(toc.bounds)
        if !toc.visibleRect.contains(context) { toc.scrollToVisible(context) }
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
        let query = headingQuery
        let parent = outline.parents[index].map { headings[$0].title }
        let context = (parent.map { $0 + "  ·  " } ?? "") + "第 \(h.line + 1) 行"
        func level(_ row: Int) -> Int? {
            guard visibleHeadings.indices.contains(row) else { return nil }
            return query.isEmpty ? outline.depth(at: visibleHeadings[row]) : 0
        }
        let closed = outline.isFolded(index)
        cell.readingRows = readingRows
        cell.configure(
            title: h.title, row: row, depth: level(row) ?? 0, before: level(row - 1), after: level(row + 1),
            folded: closed,
            subtitle: query.isEmpty ? nil : context, selected: toc.selectedRow == row,
            palette: palette, type: writer.typography, query: query)
        cell.toolTip = h.title + " · " + context + (query.isEmpty && !h.embedded ? " · 拖动可调整章节顺序" : "")
        let label = (closed ? "展开" : "折叠") + h.title
        cell.arrow.isHidden = !query.isEmpty || !outline.hasChildren(index)
        if !cell.arrow.isHidden {
            cell.arrow.mark = closed ? .open : .close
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
        refreshVisibleHeadings()
    }
    func refreshVisibleHeadings() {
        let range = toc.rows(in: toc.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<NSMaxRange(range) {
            guard visibleHeadings.indices.contains(row), headings.indices.contains(visibleHeadings[row]),
                let cell = toc.view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCell
            else { continue }
            cell.readingRows = readingRows
            cell.setCurrent(row == toc.selectedRow)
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

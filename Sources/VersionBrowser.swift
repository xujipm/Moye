import AppKit

extension Workspace {
    @objc func createSnapshot() {
        guard let doc, let archive = DocumentVersions(doc.fileURL) else { return }
        tableEditor.endGroup()
        do {
            let created = try archive.store(doc.file.encode(), kind: .manual)
            announce(created ? "已保存快照" : "已是最新版本")
            if !statusShown { showVersions() }
        } catch { notice("无法创建快照", "单份快照上限为 16 MB。请检查可用空间与写入权限。") }
    }
    @objc func showVersions() {
        if let versions {
            versions.dismiss()
            return
        }
        guard let archive = DocumentVersions(doc?.fileURL), let window else { return }
        search.dismiss(focus: false)
        if writer.hasMarkedText() { writer.unmarkText() }
        quickInsert.dismiss()
        codeTools.hide()
        tableEditor.finish()
        writer.pictureHandle.clear()
        let browser = VersionBrowser(owner: self, archive: archive)
        versions = browser
        window.toolbar?.isVisible = false
        window.titleVisibility = .visible
        browser.frame = background.bounds
        background.addSubview(browser, positioned: .above, relativeTo: nil)
        browser.reload()
        window.makeFirstResponder(browser.list)
    }
}

/// Display comparisons inside the same document window. Restoring goes through
/// the text system so the editor, outline and Undo all observe the same change.
@MainActor final class VersionBrowser: NSView, NSTableViewDataSource, NSTableViewDelegate {
    unowned let owner: Workspace
    let archive: DocumentVersions
    let list = NSTableView()
    let content = NSTextView()
    private let side = NSScrollView()
    private let textArea = NSScrollView()
    private let title = NSTextField(labelWithString: "版本历史")
    private let heading = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let footnote = NSTextField(labelWithString: "恢复前会保留草稿，按 ⌘Z 可撤销。")
    private let back = NSButton()
    private let clear = NSButton()
    private let snapshot = NSButton()
    let restore = NSButton()
    private let tabs = NSSegmentedControl(labels: ["差异", "全文"], trackingMode: .selectOne, target: nil, action: nil)
    private let hadToolbar: Bool
    private var generation = 0
    private var revision: UInt64 = 0
    private var work: Task<Void, Never>?
    private(set) var entries = [DocumentVersions.Entry]()
    private(set) var selectedText: String?
    private(set) var difference: VersionDiff?
    private var reloading = false
    private static let removedInk = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 1, green: 0.63, blue: 0.59, alpha: 1)
            : NSColor(srgbRed: 0.65, green: 0.15, blue: 0.13, alpha: 1)
    }
    private static let addedInk = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 0.45, green: 0.89, blue: 0.7, alpha: 1)
            : NSColor(srgbRed: 0.04, green: 0.41, blue: 0.26, alpha: 1)
    }
    private static let formatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "MM 月 dd 日   HH:mm:ss"
        return fmt
    }()
    init(owner: Workspace, archive: DocumentVersions) {
        self.owner = owner
        self.archive = archive
        hadToolbar = owner.window?.toolbar?.isVisible ?? false
        super.init(frame: owner.background.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        footnote.font = .systemFont(ofSize: 12)
        footnote.textColor = .secondaryLabelColor
        footnote.lineBreakMode = .byTruncatingTail
        for (button, label, action) in [
            (back, "返回文稿", #selector(dismiss)), (clear, "清除历史…", #selector(askClear)),
            (restore, "恢复此版本", #selector(restoreSelected)), (snapshot, "创建快照", #selector(addVersion)),
        ] {
            button.title = label
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        back.image = symbol("chevron.backward", "返回文稿")
        back.imagePosition = .imageLeading
        back.toolTip = "返回文稿  Esc"
        restore.bezelColor = owner.palette.accent
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(changedTab)
        let col = NSTableColumn(identifier: .init("Version"))
        col.width = 186
        col.resizingMask = .autoresizingMask
        list.addTableColumn(col)
        list.style = .plain
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.intercellSpacing = NSSize(width: 0, height: 3)
        list.rowHeight = 58
        list.headerView = nil
        list.backgroundColor = .clear
        list.allowsEmptySelection = false
        list.delegate = self
        list.dataSource = self
        list.setAccessibilityLabel("本地版本")
        for scroll in [side, textArea] {
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
        }
        side.documentView = list
        content.isEditable = false
        content.isSelectable = true
        content.drawsBackground = false
        content.autoresizingMask = [.width]
        content.isHorizontallyResizable = false
        content.isVerticallyResizable = true
        content.minSize = .zero
        content.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        content.textContainerInset = NSSize(width: 21, height: 15)
        content.textContainer?.widthTracksTextView = true
        content.setAccessibilityLabel("版本内容")
        textArea.documentView = content
        for v in [side, textArea, title, heading, summary, footnote, back, clear, restore, snapshot, tabs]
            as [NSView]
        { addSubview(v) }
        restyle()
    }
    func restyle() {
        let colors = owner.palette
        for label in [title, heading] {
            label.font = owner.writer.typography.headline(colors.theme.literary ? 17 : 16)
            label.textColor = colors.title
        }
        summary.textColor = colors.detail
        footnote.textColor = colors.detail
        restore.bezelColor = colors.accent
        list.reloadData()
        changedTab()
        needsDisplay = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { true }
    private var divider: CGFloat { min(244, max(210, round(bounds.width * 0.23))) }
    override func draw(_ dirtyRect: NSRect) {
        owner.palette.preview.setFill()
        bounds.fill()
        owner.palette.editor.setFill()
        NSRect(x: 0, y: 0, width: divider, height: bounds.height).fill()
        owner.palette.line.setFill()
        NSRect(x: divider, y: 0, width: 1, height: bounds.height).fill()
        NSRect(x: 0, y: 56, width: bounds.width, height: 1).fill()
        NSRect(x: divider, y: bounds.height - 76, width: bounds.width - divider, height: 1).fill()
    }
    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let x = divider
        back.frame = NSRect(x: 11, y: h - 52, width: 108, height: 34)
        title.frame = NSRect(x: 18, y: h - 90, width: x - 26, height: 24)
        side.frame = NSRect(x: 6, y: 60, width: x - 12, height: h - 157)
        heading.frame = NSRect(x: x + 24, y: h - 38, width: w - x - 188, height: 24)
        summary.frame = NSRect(x: x + 24, y: h - 61, width: w - x - 40, height: 19)
        tabs.frame = NSRect(x: w - 152, y: h - 53, width: 130, height: 32)
        textArea.frame = NSRect(x: x + 1, y: 58, width: w - x - 1, height: h - 135)
        content.setFrameSize(
            NSSize(
                width: textArea.contentSize.width, height: max(content.frame.height, textArea.contentSize.height)))
        clear.frame = NSRect(x: 9, y: 11, width: 94, height: 34)
        snapshot.frame = NSRect(x: x - 104, y: 11, width: 96, height: 34)
        restore.frame = NSRect(x: w - 146, y: 10, width: 130, height: 36)
        footnote.frame = NSRect(x: x + 24, y: 17, width: w - x - 174, height: 20)
    }
    @objc func dismiss() {
        work?.cancel()
        generation += 1
        removeFromSuperview()
        owner.versions = nil
        owner.window?.toolbar?.isVisible = hadToolbar
        owner.window?.titleVisibility = hadToolbar || owner.layoutBeforeFocus != nil ? .hidden : .visible
        owner.window?.makeFirstResponder(owner.editing ? owner.writer : owner.preview.web)
    }
    func reload() {
        do {
            entries = try archive.list()
            title.stringValue = "版本历史  \(entries.count)"
            clear.isEnabled = !entries.isEmpty
            reloading = true
            list.reloadData()
            if !entries.isEmpty {
                list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                list.scrollRowToVisible(0)
            }
            reloading = false
            compare()
        } catch { showEmpty("无法读取本地版本", "请检查文件权限。") }
    }
    private func showEmpty(_ label: String, _ detail: String) {
        selectedText = nil
        restore.isEnabled = false
        heading.stringValue = label
        summary.stringValue = detail
        content.string = ""
        tabs.isEnabled = false
    }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HeadingRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row) else { return nil }
        let e = entries[row]
        let cell = NSTableCellView()
        let stamp = NSTextField(labelWithString: Self.formatter.string(from: e.date))
        stamp.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        stamp.frame = NSRect(x: 18, y: 27, width: 182, height: 21)
        stamp.textColor = owner.palette.text
        let size = ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file)
        let caption = NSTextField(labelWithString: e.kind.label + "   ·   " + size)
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = owner.palette.detail
        caption.frame = NSRect(x: 18, y: 8, width: 182, height: 18)
        cell.toolTip = e.date.formatted(date: .long, time: .standard)
        cell.addSubview(stamp)
        cell.addSubview(caption)
        cell.textField = stamp
        return cell
    }
    func tableViewSelectionDidChange(_ note: Notification) { if !reloading { compare() } }
    func compare() {
        work?.cancel()
        generation += 1
        difference = nil
        guard entries.indices.contains(list.selectedRow) else {
            showEmpty("还没有本地版本", "点「创建快照」，留存此刻的文稿。")
            return
        }
        let entry = entries[list.selectedRow]
        let token = generation
        let draft = owner.writer.string
        revision = owner.contentRevision
        showEmpty(entry.kind.label + " · " + Self.formatter.string(from: entry.date), "正在对比当前文稿…")
        work = Task { [weak self] in
            let pair = await Task.detached(priority: .userInitiated) { () -> (String, VersionDiff)? in
                guard let text = try? TextFile(data: entry.data()).text else { return nil }
                return (text, VersionDiff(text, draft))
            }.value
            guard let self, !Task.isCancelled, token == self.generation else { return }
            guard let (text, diff) = pair else {
                self.showEmpty("无法读取此版本", "请选择其他版本。")
                return
            }
            self.selectedText = text
            self.difference = diff
            self.restore.isEnabled = text != draft
            self.tabs.isEnabled = true
            self.changedTab()
        }
    }
    @objc func changedTab() {
        guard let text = selectedText, let diff = difference else { return }
        let body = NSMutableAttributedString()
        let font = owner.writer.typography.fixed(14)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let normal: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: owner.palette.text, .paragraphStyle: paragraph,
        ]
        if tabs.selectedSegment == 1 || diff.rows.isEmpty {
            summary.stringValue = diff.rows.isEmpty ? "与当前文稿相同" : "历史版本全文"
            body.append(NSAttributedString(string: text, attributes: normal))
        } else {
            summary.stringValue =
                diff.limited ? "改动较多，已折叠部分内容。可切换到「全文」查看。" : "对比当前文稿    新增 \(diff.added) 行    删除 \(diff.removed) 行"
            for r in diff.rows {
                var attrs = normal
                let marker: String
                switch r.kind {
                case .normal: marker = " "
                case .gap:
                    marker = " "
                    attrs[.foregroundColor] = owner.palette.detail
                case .removal:
                    marker = "−"
                    attrs[.foregroundColor] = Self.removedInk
                    attrs[.backgroundColor] = Self.removedInk.withAlphaComponent(0.075)
                case .addition:
                    marker = "+"
                    attrs[.foregroundColor] = Self.addedInk
                    attrs[.backgroundColor] = Self.addedInk.withAlphaComponent(0.09)
                }
                var muted = normal
                muted[.foregroundColor] = owner.palette.detail
                body.append(
                    NSAttributedString(
                        string: r.line == 0 ? "       " : String(format: "%5d  ", r.line), attributes: muted))
                body.append(NSAttributedString(string: marker + "  " + r.text + "\n", attributes: attrs))
            }
        }
        content.textStorage?.setAttributedString(body)
        content.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
    @objc private func addVersion() {
        guard let doc = owner.doc else { return }
        do {
            let created = try archive.store(doc.file.encode(), kind: .manual)
            reload()
            if !created { footnote.stringValue = "内容未变，已保留上一份快照。" }
        } catch { owner.notice("无法创建快照", "单份快照上限为 16 MB。请检查可用空间与写入权限。") }
    }
    @objc func restoreSelected() {
        guard let doc = owner.doc, let text = selectedText, revision == owner.contentRevision,
            owner.writer.string != text, owner.loaded,
            DocumentVersions(doc.fileURL)?.folder == archive.folder
        else { return }
        do { _ = try archive.store(doc.file.encode(), kind: .recovery) } catch {
            owner.notice("暂时无法恢复", "未能保存当前草稿的快照。文稿仍是原样。")
            return
        }
        let w = owner
        let change = Change(NSRange(location: 0, length: w.lines.length), text, 0)
        dismiss()
        if w.writer.replace(change) {
            doc.undoManager?.setActionName("恢复文稿版本")
            w.jump(0)
            w.flushPreview()
        }
    }
    @objc private func askClear() {
        guard let window else { return }
        let prompt = NSAlert()
        prompt.messageText = "清除这份文稿的本地版本？"
        prompt.informativeText = "当前文稿和图片会保留。清除的历史版本无法找回。"
        prompt.addButton(withTitle: "取消")
        prompt.addButton(withTitle: "清除历史").hasDestructiveAction = true
        prompt.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .alertSecondButtonReturn else { return }
            do {
                try self.archive.clear()
                self.reload()
            } catch { self.owner.notice("部分历史版本未能清除", "请检查文件权限。") }
        }
    }
}

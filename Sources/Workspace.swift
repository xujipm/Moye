import AppKit
import WebKit

final class HeadingRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.17).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
}

final class Workspace: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSTableViewDataSource,
    NSTableViewDelegate
{
    let background = Background()
    let scroll = NSScrollView()
    let writer = WritingView.make()
    let preview = Preview()
    let divider = Divider()
    let sidebar = NSGlassEffectView()
    let toc = NSTableView()
    let outlineScroll = NSScrollView()
    let emptyOutline = NSTextField(labelWithString: "输入标题后将在这里显示")
    let status = NSTextField(labelWithString: "")
    let location = NSTextField(labelWithString: "")
    let syncButton = NSButton()
    let statusRule = NSBox()
    var headings = [Heading]()
    var lines = Lines("")
    var palette = Palette(dark: false, style: "jade")
    var pending: DispatchWorkItem?
    var statsJob: DispatchWorkItem?
    var needsPreview = false
    var needsStyle = false
    var scrollJob: DispatchWorkItem?
    var styleJob: DispatchWorkItem?
    var syncPause: TimeInterval = 0
    var readingPosition: (line: CGFloat, ratio: CGFloat)?
    var mode = LayoutPreferences.mode
    var splitRatio = LayoutPreferences.split
    var outlineWidth = LayoutPreferences.outlineWidth
    var instantWidth = LayoutPreferences.instantWidth
    let instantLeft = Divider()
    let instantRight = Divider()
    var statusShown = LayoutPreferences.showStatus
    let outlineDivider = Divider()
    var modeControl: NSToolbarItemGroup?
    var outlineButton: NSToolbarItem?
    var loaded = false
    var deferredImage: (Data, String)?
    var lastHighlightY: CGFloat = -9999
    var lastPreviewError: String?
    var doc: MoyeDocument? { document as? MoyeDocument }
    var editing: Bool { mode != 2 }
    var showsPreview: Bool { mode == 1 || mode == 2 }

    init() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: 0, y: 0, width: min(1280, screen.width * 0.89), height: min(850, screen.height * 0.84))
        let w = WritingWindow(
            contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: false)
        super.init(window: w)
        w.contentView = background
        w.contentMinSize = NSSize(width: 720, height: 400)
        w.isReleasedWhenClosed = false
        w.tabbingMode = .automatic
        w.tabbingIdentifier = "Moye.documents"
        w.toolbarStyle = .unified
        w.delegate = self
        setupEditor()
        setupOutline()
        setupStatus()
        let toolbar = NSToolbar(identifier: "Moye")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        toolbar.centeredItemIdentifiers = Set(
            ["heading", "bold", "italic", "strike", "code", "list", "link", "photo"].map {
                NSToolbarItem.Identifier($0)
            })
        toolbar.allowsUserCustomization = false
        w.toolbar = toolbar
        toolbar.isVisible = LayoutPreferences.showToolbar
        showOutline(LayoutPreferences.showOutline)
        w.center()
        w.setFrameAutosaveName("Moye.Main")
        background.onAppearance = { [weak self] in
            DispatchQueue.main.async { self?.restyle() }
        }
        layout()
    }
    required init?(coder: NSCoder) { fatalError() }
    func setupEditor() {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.documentView = writer
        scroll.contentView.postsBoundsChangedNotifications = true
        writer.delegate = self
        writer.compositionEnded = { [weak self] in self?.scheduleUpdate() }
        writer.insertImage = { [weak self] data, ext in self?.storeImage(data, ext) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        background.addSubview(scroll)
        background.addSubview(preview.web)
        background.addSubview(divider)
        configureDividers()
        preview.onReady = { [weak self] in self?.render() }
        preview.onHeadings = { [weak self] h in self?.updateHeadings(h) }
        preview.onJump = { [weak self] line in self?.jump(line) }
        preview.onTask = { [weak self] line in
            guard let self, line >= 0, line < self.lines.count, !self.writer.hasMarkedText(),
                !self.needsPreview
            else {
                self?.render()
                return
            }
            self.writer.apply(
                .toggleTask, at: NSRange(location: self.lines.start(line), length: 0), keepSelection: true)
        }
        preview.onScroll = { [weak self] line, ratio in self?.moveEditor(line, ratio) }
        preview.onError = { [weak self] error in
            self?.lastPreviewError = error.localizedDescription
            self?.status.stringValue = "预览失败 · 点击「显示」中的「刷新预览」重试"
            self?.status.toolTip = error.localizedDescription
            self?.flushPreview()
        }
    }
    func setupOutline() {
        sidebar.cornerRadius = 18
        sidebar.isHidden = true
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 205, height: 560))
        let label = NSTextField(labelWithString: "文稿大纲")
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: 17, y: 519, width: 160, height: 22)
        label.autoresizingMask = [.minYMargin]
        content.addSubview(label)
        let column = NSTableColumn(identifier: .init("Heading"))
        column.resizingMask = .autoresizingMask
        column.width = 180
        toc.addTableColumn(column)
        toc.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        toc.style = .plain
        toc.selectionHighlightStyle = .regular
        toc.intercellSpacing = NSSize(width: 0, height: 2)
        toc.backgroundColor = .clear
        toc.rowHeight = 29
        toc.headerView = nil
        toc.delegate = self
        toc.dataSource = self
        toc.target = self
        toc.action = #selector(outlineClicked)
        toc.allowsEmptySelection = true
        outlineScroll.drawsBackground = false
        outlineScroll.hasVerticalScroller = true
        outlineScroll.autohidesScrollers = true
        outlineScroll.documentView = toc
        outlineScroll.frame = NSRect(x: 0, y: 12, width: 205, height: 502)
        outlineScroll.autoresizingMask = [.width, .height]
        content.addSubview(outlineScroll)
        emptyOutline.font = .systemFont(ofSize: 12)
        emptyOutline.textColor = .secondaryLabelColor
        emptyOutline.frame = NSRect(x: 17, y: 485, width: 180, height: 21)
        emptyOutline.autoresizingMask = [.minYMargin]
        content.addSubview(emptyOutline)
        sidebar.contentView = content

    }
    func setupStatus() {
        statusRule.boxType = .separator
        background.addSubview(statusRule)
        for label in [status, location] {
            label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            background.addSubview(label)
        }
        location.alignment = .right
        syncButton.isBordered = false
        syncButton.imagePosition = .imageLeading
        syncButton.bezelStyle = .inline
        syncButton.font = .systemFont(ofSize: 11.5)
        syncButton.target = self
        syncButton.action = #selector(toggleSync)
        syncButton.toolTip = "切换双栏同步滚动"
        background.addSubview(syncButton)
    }
    // A pixel offset points at a different sentence after TextKit rewraps.
    // Keep the visible source line and the fraction read within that line.
    enum ReadingAnchor {
        case top, bottom
        case line(CGFloat)
    }
    func editorAnchor() -> ReadingAnchor {
        let y = scroll.contentView.bounds.minY
        if y <= 0.5 { return .top }
        if y >= writer.bounds.height - scroll.contentSize.height - 1 { return .bottom }
        return .line(writer.linePosition(lines, scrollY: y))
    }
    func restoreEditor(_ anchor: ReadingAnchor) {
        guard let container = writer.textContainer, let layout = writer.layoutManager else { return }
        // Complete the visible layout now so that a deferred clip-view adjustment
        // cannot displace the heading as the divider passes over a line break.
        layout.ensureLayout(forBoundingRect: scroll.contentView.bounds, in: container)
        let y: CGFloat
        switch anchor {
        case .top: y = 0
        case .bottom:
            if layout.allowsNonContiguousLayout {
                layout.ensureLayout(forCharacterRange: lines.range(lines.count - 1))
            } else {
                layout.ensureLayout(for: container)
            }
            y = writer.bounds.height - scroll.contentSize.height
        case .line(let line):
            let index = Int(line)
            let first = writer.verticalOffset(for: lines.start(index))
            let next = writer.verticalOffset(for: lines.start(index + 1))
            y = first + (next - first) * (line - CGFloat(index))
        }
        let target = max(0, min(y, writer.bounds.height - scroll.contentSize.height))
        if abs(scroll.contentView.bounds.minY - target) > 0.25 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: target))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    func layout() {
        let b = background.bounds
        guard b.width > 0, b.height > 0 else { return }
        let footer: CGFloat = statusShown ? 32 : 0
        for v in [status, location, statusRule] { v.isHidden = !statusShown }
        let available = max(0, b.width - leftInset)
        let left =
            !showsPreview
            ? available : mode == 2 ? 0 : max(0, min(available - 220, max(220, round(available * splitRatio))))
        let height = max(1, b.height - footer)
        let inset = mode == 3 ? instantInset : max(24, max(min(36, round(left * 0.055)), round((left - 760) / 2)))
        let resizing =
            loaded && editing
            && (scroll.frame.size != NSSize(width: left, height: height)
                || writer.textContainerInset.width != inset)
        let anchor = resizing ? editorAnchor() : nil
        sidebar.frame = NSRect(x: 10, y: footer + 10, width: outlinePanelWidth, height: max(1, height - 20))
        outlineDivider.frame = NSRect(x: leftInset - 8, y: footer + 12, width: 8, height: max(1, height - 24))
        scroll.isHidden = mode == 2
        preview.web.isHidden = !showsPreview
        divider.isHidden = mode != 1
        if mode != 2 {
            // Reduce margins first when narrowing the pane. Otherwise TextKit
            // briefly lays out the whole manuscript at near-zero line width.
            if writer.textContainerInset.width > inset {
                writer.textContainerInset = NSSize(width: inset, height: 31)
            }
            scroll.frame = NSRect(x: leftInset, y: footer, width: left, height: height)
            if writer.textContainerInset.width != inset {
                writer.textContainerInset = NSSize(width: inset, height: 31)
            }
        }
        if showsPreview {
            preview.web.frame = NSRect(x: leftInset + left, y: footer, width: available - left, height: height)
        }
        if resizing && mode == 3 && writer.live.enabled { writer.highlight() }
        if let anchor { restoreEditor(anchor) }
        divider.frame = NSRect(x: leftInset + left - 6.5, y: footer, width: 13, height: height)
        instantLeft.isHidden = mode != 3
        instantRight.isHidden = mode != 3
        if mode == 3 {
            instantLeft.frame = NSRect(x: leftInset + inset - 20, y: footer, width: 18, height: height)
            instantRight.frame = NSRect(x: b.width - inset + 2, y: footer, width: 18, height: height)
        }
        statusRule.frame = NSRect(x: 0, y: footer - 1, width: b.width, height: 1)
        status.frame = NSRect(x: 21, y: 6, width: b.width * 0.54, height: 19)
        syncButton.isHidden = !statusShown || mode != 1
        syncButton.frame = NSRect(x: b.width - 112, y: 4, width: 98, height: 24)
        location.frame = NSRect(x: b.width - 313 + (mode == 1 ? 0 : 92), y: 6, width: 190, height: 19)
    }
    func windowDidResize(_ notification: Notification) { layout() }
    func windowDidBecomeKey(_ notification: Notification) { layout() }
    func windowDidResignKey(_ notification: Notification) { _ = cancelResize() }
    func windowWillClose(_ notification: Notification) {
        loaded = false
        pending?.cancel()
        statsJob?.cancel()
        styleJob?.cancel()
        scrollJob?.cancel()
    }
    func loadFile(_ value: String) {
        loaded = false
        pending?.cancel()
        pending = nil
        statsJob?.cancel()
        writer.live.clearImages()
        readingPosition = nil
        lines = Lines(value)
        writer.layoutManager?.allowsNonContiguousLayout = lines.usesViewport
        writer.string = value
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        loaded = true
        preview.folder = doc?.fileURL?.deletingLastPathComponent()
        restyle()
        updateStats()
        if editing { window?.makeFirstResponder(writer) } else { window?.makeFirstResponder(preview.web) }
    }
    func refreshURL() {
        preview.folder = doc?.fileURL?.deletingLastPathComponent()
        writer.live.clearImages()
        if mode == 3 { configureWriter() }
        render(reload: true)
    }
    func configureWriter() {
        guard loaded else { return }
        needsStyle = writer.hasMarkedText()
        guard !needsStyle else { return }
        scroll.backgroundColor = mode == 3 ? palette.preview : palette.editor
        writer.live.folder = preview.folder
        writer.live.lines = lines
        writer.configure(palette, size: Prefs.size, useMono: Prefs.mono, instant: mode == 3)
    }
    func restyle() {
        guard loaded, let window else { return }
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        palette = Palette(dark: dark, style: Prefs.theme)
        window.backgroundColor = palette.editor
        background.wantsLayer = true
        background.layer?.backgroundColor = palette.editor.cgColor
        preview.web.underPageBackgroundColor = palette.preview
        configureWriter()
        syncButton.image = symbol(Prefs.sync ? "link" : "link.badge.plus", "同步滚动")
        syncButton.title = Prefs.sync ? " 同步滚动" : " 独立滚动"
        syncButton.contentTintColor = Prefs.sync ? palette.accent : .secondaryLabelColor
        toc.reloadData()
        layout()
        render()
    }
    func flushPreview() {
        if (needsPreview || (showsPreview && preview.outlineOnly)) && !writer.hasMarkedText() { render() }
    }
    func render(reload: Bool = false, forExport: Bool = false) {
        guard loaded, preview.ready else { return }
        needsPreview = false
        lastPreviewError = nil
        preview.render(
            writer.string, palette: palette, size: Prefs.size + 1, sync: Prefs.sync, css: Prefs.css,
            external: Prefs.remote, reload: reload, outlineOnly: !showsPreview && !forExport && !reload
        ) { [weak self] in
            guard let self else { return }
            if self.needsPreview {
                if self.pending == nil { self.flushPreview() }
                return
            }
            if Prefs.sync && self.mode == 1 && ProcessInfo.processInfo.systemUptime > self.syncPause {
                self.syncPreview()
            }
        }
    }
    func updateStats() {
        let text = writer.string
        let chars = text.reduce(into: 0) { count, c in if !c.isWhitespace { count += 1 } }
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
            _, _, _, _ in words += 1
        }
        let encoding = doc?.file.encoding == .utf8 ? "UTF-8" : "UTF-16"
        let eol = doc?.file.eol == "\r\n" ? "CRLF" : doc?.file.eol == "\r" ? "CR" : "LF"
        status.stringValue =
            "\(words.formatted()) 词    ·    \(chars.formatted()) 字符    ·    \(lines.count.formatted()) 行    ·    \(encoding)    \(eol)"
        status.toolTip = "词数使用系统分词。字符数包含 Markdown 标记，不含空白。"
        updateLocation()
    }
    func updateLocation() {
        let selected = writer.selectedRange()
        guard selected.location != NSNotFound, NSMaxRange(selected) <= lines.length else { return }
        let i = lines.index(at: selected.location)
        let col =
            (writer.string as NSString).substring(
                with: NSRange(location: lines.start(i), length: selected.location - lines.start(i))
            ).count + 1
        if selected.length > 0 {
            location.stringValue = "已选 \((writer.string as NSString).substring(with:selected).count) 字符"
        } else {
            location.stringValue = "第 \(i+1) 行，第 \(col) 列"
        }
        if !sidebar.isHidden, let n = headings.lastIndex(where: { $0.line <= i }), n != toc.selectedRow {
            toc.selectRowIndexes(IndexSet(integer: n), byExtendingSelection: false)
        }
    }
    func undoManager(for view: NSTextView) -> UndoManager? { doc?.undoManager }
    func textDidChange(_ notification: Notification) {
        guard loaded else { return }
        let value = writer.string
        doc?.file.text = value
        lines = Lines(value)
        if let layout = writer.layoutManager, layout.allowsNonContiguousLayout != lines.usesViewport {
            layout.allowsNonContiguousLayout = lines.usesViewport
        }
        writer.live.lines = lines
        needsPreview = true
        scheduleUpdate()
    }
    func scheduleUpdate() {
        guard loaded, !writer.hasMarkedText() else { return }
        // Word segmentation may take longer than a frame on long manuscripts.
        // Only defer the counter until typing pauses, never the actual rendering.
        statsJob?.cancel()
        let stats = DispatchWorkItem { [weak self] in self?.updateStats() }
        statsJob = stats
        DispatchQueue.main.asyncAfter(deadline: .now() + (lines.length > 90000 ? 0.28 : 0.1), execute: stats)
        guard pending == nil else { return }
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard self.loaded, !self.writer.hasMarkedText() else { return }
            if !self.preview.rendering { self.flushPreview() }
            if self.needsStyle { self.configureWriter() } else { self.writer.highlight() }
        }
        pending = job
        let delay = lines.length > 90000 ? 0.075 : lines.length > 25000 ? 0.035 : 0.016
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard loaded, !writer.hasMarkedText() else { return }
        updateLocation()
        if mode == 3 { writer.live.selectionChanged(in: writer) }
    }
    @objc func scrolled() {
        guard loaded else { return }
        if lines.usesViewport && abs(scroll.contentView.bounds.minY - lastHighlightY) > 230 && styleJob == nil {
            lastHighlightY = scroll.contentView.bounds.minY
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.loaded else { return }
                self.styleJob = nil
                self.lastHighlightY = self.scroll.contentView.bounds.minY
                if self.mode == 3 {
                    self.writer.live.update(in: self.writer, preservingPosition: true)
                } else {
                    self.writer.highlight()
                }
            }
            styleJob = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.024, execute: item)
        }
        guard mode == 1, Prefs.sync, ProcessInfo.processInfo.systemUptime > syncPause, scrollJob == nil else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.scrollJob = nil
            self?.syncPreview()
        }
        scrollJob = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
    }
    func syncPreview() {
        guard loaded, mode == 1, Prefs.sync, ProcessInfo.processInfo.systemUptime > syncPause else { return }
        alignPreviewToEditor()
    }
    func alignPreviewToEditor() {
        let y = scroll.contentView.bounds.minY
        let maxY = writer.bounds.height - scroll.contentSize.height
        guard maxY > 1 else { return }
        let ratio = min(1, max(0, y / maxY))
        let focus = y + ratio * max(0, scroll.contentSize.height - 2 * writer.textContainerInset.height)
        preview.scroll(line: writer.linePosition(lines, scrollY: focus), ratio: ratio)
    }
    func moveEditor(_ line: CGFloat, _ ratio: CGFloat) {
        guard Prefs.sync, line.isFinite, ratio.isFinite, line >= 0, line <= CGFloat(lines.count),
            (0...1).contains(ratio)
        else { return }
        if mode == 2 {
            // Defer the mapping until the editor once again has its final width.
            readingPosition = (line, ratio)
            return
        }
        if mode == 1 { alignEditorToPreview(line, ratio) }
    }
    func alignEditorToPreview(_ line: CGFloat, _ ratio: CGFloat) {
        let limit = writer.bounds.height - scroll.contentSize.height
        guard limit > 1 else { return }
        syncPause = ProcessInfo.processInfo.systemUptime + 0.12
        let index = Int(line)
        let top = writer.verticalOffset(for: lines.start(index))
        let bottom = writer.verticalOffset(for: lines.start(index + 1))
        let focus = top + (line - CGFloat(index)) * (bottom - top)
        let nominal = ratio * limit
        let anchored = focus - ratio * max(0, scroll.contentSize.height - 2 * writer.textContainerInset.height)
        let blend = min(1, limit / scroll.contentSize.height, ratio * 12, (1 - ratio) * 12)
        let offset = nominal + (anchored - nominal) * blend
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(limit, max(0, offset))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    func updateHeadings(_ items: [Heading]) {
        guard headings != items else { return }
        headings = items
        emptyOutline.isHidden = !items.isEmpty
        toc.reloadData()
        updateLocation()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { headings.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HeadingRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let h = headings[row]
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: h.title)
        label.font = .systemFont(ofSize: h.level == 1 ? 13.5 : 13, weight: h.level == 1 ? .semibold : .regular)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = h.title
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: CGFloat(h.level - 1) * 10 + 16),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
    @objc func outlineClicked() {
        if headings.indices.contains(toc.selectedRow) { jump(headings[toc.selectedRow].line) }
    }
    func jump(_ line: Int) {
        guard line >= 0, line < lines.count else { return }
        syncPause = ProcessInfo.processInfo.systemUptime + 0.18
        let offset = lines.start(line)
        writer.setSelectedRange(NSRange(location: offset, length: 0))
        readingPosition = nil
        if editing { window?.makeFirstResponder(writer) }
        let y = writer.verticalOffset(for: offset)
        scroll.contentView.scroll(
            to: NSPoint(x: 0, y: min(max(0, writer.bounds.height - scroll.contentSize.height), y)))
        scroll.reflectScrolledClipView(scroll.contentView)
        preview.scroll(line: CGFloat(line), ratio: 0, force: true)
    }
}

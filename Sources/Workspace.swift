import AppKit
import WebKit

final class Workspace: NSWindowController, NSTextViewDelegate, NSWindowDelegate, NSTableViewDataSource,
    NSTableViewDelegate
{
    let background = Background()
    let scroll = NSScrollView()
    let writer = WritingView.make()
    let preview = Preview()
    let divider = Divider()
    let editorRail = PageRail()
    let previewRail = PageRail()
    let outlineRail = PageRail()
    var nativeRails = PageRail.useNative
    let sidebar = OutlinePaper(frame: NSRect(x: 0, y: 0, width: 205, height: 560))
    let toc = NSTableView()
    let outlineMotion = OutlineMotion()
    let outlineTitle = OutlineTitle()
    let outlineFind = OutlineButton()
    let outlineSearch = SearchField("查找标题", enclosed: true)
    lazy var search = DocumentSearch(self)
    let foldAll = OutlineButton()
    var outline = SectionIndex()
    var visibleHeadings = [Int]()
    var readingLines: ClosedRange<Int>?
    var readingRows: Range<Int> = 0..<0
    var priorOutlineQuery: String?
    let outlineScroll = NSScrollView()
    let emptyOutline = NSTextField(labelWithString: "写下标题，便有了目录")
    let info = DocumentStatus()
    let status = StatusItem()
    let chapter = ChapterButton()
    let chapterStrip = ChapterStrip()
    let location = StatusItem()
    let syncButton = StatusItem()
    let pageHead = PageFade(atTop: true)
    let outlineHead = PageFade(atTop: true)
    let statusRule = PageFade(atTop: false)
    var headings = [Heading]()
    var listLines = [Int]()
    var lines = Lines("")
    var palette = Palette(dark: false, style: "jade")
    var pending: DispatchWorkItem?
    var statsJob: Task<Void, Never>?
    var needsPreview = false
    var needsStyle = false
    var scrollJob: DispatchWorkItem?
    var styleJob: DispatchWorkItem?
    var syncPause: TimeInterval = 0
    var readingPosition: (line: CGFloat, ratio: CGFloat)?
    var modeGeneration = 0
    var readingKey: String?
    var checkpoint: DispatchWorkItem?
    var webPosition: ReadingMark.Pin?
    var priorEditorLine: CGFloat = 0
    var mode = LayoutPreferences.mode
    var splitRatio = LayoutPreferences.split
    var outlineWidth = LayoutPreferences.outlineWidth
    var instantWidth = LayoutPreferences.instantWidth
    let instantLeft = Divider()
    let instantRight = Divider()
    var statusShown = LayoutPreferences.showStatus
    var layoutBeforeFocus: (outline: Bool, tools: Bool, status: Bool)?
    let outlineDivider = Divider()
    var modeControl: NSToolbarItemGroup?
    weak var viewPicker: PageButton?
    var caption: DocumentCaption?
    lazy var tableEditor = TableEditor(self)
    lazy var quickInsert = QuickInsert(self)
    lazy var codeTools = CodeTools(self)
    var viewer: PictureViewer?
    var versions: VersionBrowser?
    var contentRevision: UInt64 = 0
    var pendingUndoSelection: NSRange?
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
        w.acceptsMouseMovedEvents = true
        w.isReleasedWhenClosed = false
        w.tabbingMode = .automatic
        w.tabbingIdentifier = "Moye.documents"
        w.toolbarStyle = .unified
        w.delegate = self
        setupEditor()
        setupOutline()
        setupStatus()
        installToolbar()
        showOutline(LayoutPreferences.showOutline)
        #if INTEGRATION
            Integration.keepOffscreen(w)
        #else
            w.center()
            w.setFrameAutosaveName("Moye.Main")
        #endif
        background.onAppearance = { [weak self] in
            DispatchQueue.main.async { self?.restyle() }
        }
        layout()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        refreshCaption()
    }
    func setupEditor() {
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(finishBlockUndo(_:)), name: name, object: nil)
        }
        scroll.hasVerticalScroller = nativeRails
        // Keep a stable content width on Macs using permanent scroll bars;
        // inserting the gutter after restoring a reading mark rewraps the page.
        scroll.autohidesScrollers = scroll.scrollerStyle == .overlay
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.documentView = writer
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(viewportResized), name: NSView.frameDidChangeNotification,
            object: scroll.contentView)
        writer.delegate = self
        writer.compositionEnded = { [weak self] in
            self?.scheduleUpdate()
            self?.quickInsert.schedule()
            self?.search.documentChanged()
        }
        writer.insertImage = { [weak self] data, ext in self?.storeImage(data, ext) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        background.addSubview(scroll)
        background.addSubview(preview.web)
        background.addSubview(divider)
        for edge in [pageHead, outlineHead, statusRule] { background.addSubview(edge) }
        configureDividers()
        installRails()
        chapterStrip.install(in: self)
        preview.onReady = { [weak self] in self?.render() }
        preview.onHeadings = { [weak self] headings, items in
            guard let self else { return }
            self.listLines = items
            self.updateHeadings(headings)
        }
        preview.onJump = { [weak self] line in self?.jump(line) }
        preview.onTable = { [weak self] line, column in
            guard let self, !self.needsPreview, self.showsPreview else { return }
            self.editTable(line: line, column: column)
        }
        preview.onCellFrame = { [weak self] kind, data in self?.tableEditor.webFrame(kind, data: data) }
        preview.onPicture = { [weak self] line, width in
            guard let self, !self.needsPreview, self.showsPreview else { return }
            if width == -1 { self.showPicture(line: line) } else { self.resizePicture(line: line, width: width) }
        }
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
        preview.onPage = { [weak self] page, pin in
            guard let self, self.loaded, self.showsPreview, !self.needsPreview else { return }
            if let pin {
                guard pin.valid(self.lines) else { return }
                self.moveEditor(pin)
            }
            self.chapterStrip.previewChanged(page, scrolled: pin != nil)
        }
        preview.onError = { [weak self] error in
            self?.lastPreviewError = error.localizedDescription
            self?.refreshStatus()
            self?.flushPreview()
        }
    }
    func setupOutline() {
        sidebar.isHidden = true
        let content = sidebar
        content.wantsLayer = true
        setupOutlineControls(in: content)
        let column = NSTableColumn(identifier: .init("Heading"))
        column.resizingMask = .autoresizingMask
        column.width = 180
        toc.addTableColumn(column)
        toc.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        toc.style = .plain
        toc.selectionHighlightStyle = .regular
        toc.intercellSpacing = .zero
        toc.backgroundColor = .clear
        toc.rowHeight = 29
        toc.headerView = nil
        toc.delegate = self
        toc.dataSource = self
        toc.target = self
        toc.action = #selector(outlineClicked)
        toc.allowsEmptySelection = true
        outlineScroll.drawsBackground = false
        outlineScroll.hasVerticalScroller = nativeRails
        outlineScroll.autohidesScrollers = true
        outlineScroll.documentView = toc
        outlineScroll.frame = NSRect(x: 0, y: 9, width: 200, height: 491)
        outlineScroll.autoresizingMask = [.width, .height]
        // The painting is part of the paper. Rows and their controls always sit above it.
        content.addSubview(sidebar.scene)
        content.addSubview(outlineScroll)
        content.addSubview(content.listHead)
        content.addSubview(content.listFoot)
        emptyOutline.font = .systemFont(ofSize: 12)
        emptyOutline.textColor = .secondaryLabelColor
        emptyOutline.alignment = .center
        emptyOutline.maximumNumberOfLines = 2
        emptyOutline.lineBreakMode = .byWordWrapping
        emptyOutline.frame = NSRect(x: 12, y: 451, width: 181, height: 38)
        emptyOutline.autoresizingMask = [.width, .minYMargin]
        content.addSubview(emptyOutline)
        installOutlineRail()
        sidebar.layoutScene()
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
    @objc private func viewportResized() {
        guard mode == 3, loaded else { return }
        // Let AppKit finish tiling the scroll view before reflowing the text.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.loaded, self.mode == 3,
                abs(self.writer.textContainerInset.width - self.instantInset) > 0.25
            else { return }
            self.layout()
        }
    }
    private var arrangingPanes = false
    func layout() {
        // Restoring a text anchor after resizing is not a scroll gesture.
        arrangingPanes = true
        defer { arrangingPanes = false }
        let b = background.bounds
        guard b.width > 0, b.height > 0 else { return }
        let footer = statusHeight
        let available = max(0, b.width - leftInset)
        let left =
            !showsPreview
            ? available : mode == 2 ? 0 : max(0, min(available - 220, max(220, round(available * splitRatio))))
        let height = max(1, b.height - footer - search.barHeight)
        let inset = mode == 3 ? instantInset : max(24, max(min(36, round(left * 0.055)), round((left - 760) / 2)))
        let resizing =
            loaded && editing
            && (scroll.frame.size != NSSize(width: left, height: height)
                || writer.textContainerInset.width != inset)
        let anchor = resizing ? editorAnchor() : nil
        search.position(NSRect(x: leftInset, y: footer, width: available, height: b.height - footer))
        sidebar.frame = NSRect(
            x: 0, y: footer, width: outlinePanelWidth, height: max(1, b.height - footer))
        arrangeDirectory()
        outlineDivider.frame = NSRect(
            x: leftInset - 5, y: footer, width: 10, height: max(1, b.height - footer))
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
            let finalInset = mode == 3 ? instantInset : inset
            if writer.textContainerInset.width != finalInset {
                writer.textContainerInset = NSSize(width: finalInset, height: 31)
            }
        }
        if showsPreview {
            preview.web.frame = NSRect(x: leftInset + left, y: footer, width: available - left, height: height)
        }
        // In split view the preview sends its range with user scrolls only.
        // Programmatic sync and reflow must not take over from the editor.
        let follow = mode == 2
        if follow != preview.trackOutline {
            preview.trackOutline = follow
            if !follow { setReadingLines(nil) }
        }
        if resizing && mode == 3 && writer.live.enabled {
            writer.pictureHandle.clear()
            writer.highlight()
        }
        if let anchor { restoreEditor(anchor) }
        if resizing || mode == 2 { writer.motion.realign(writer) }
        divider.frame = NSRect(x: leftInset + left - 6.5, y: footer, width: 13, height: height)
        instantLeft.isHidden = mode != 3
        instantRight.isHidden = mode != 3
        if mode == 3 {
            instantLeft.frame = NSRect(x: leftInset + instantInset - 20, y: footer, width: 18, height: height)
            instantRight.frame = NSRect(
                x: leftInset + writingWidth - instantInset + 2, y: footer,
                width: nativeRails ? 18 : min(18, instantInset - 18), height: height)
        }
        editorRail.place(over: scroll, inset: mode == 1 ? 7 : 0)
        previewRail.place(over: preview.web)
        chapterStrip.arrange()
        measureEditorRail()
        arrangePageEdges()
        arrangeStatus()
        quickInsert.schedule()
    }
    func windowDidResize(_ notification: Notification) {
        updateViewSwitcher()
        let oldHeight = outlineScroll.frame.height
        layout()
        if outlineScroll.frame.height < oldHeight { revealSelectedHeading() }
        tableEditor.refresh()
    }
    func windowDidBecomeKey(_ notification: Notification) {
        MusicPulse.shared.refresh()
        for tab in window?.tabbedWindows ?? [] { tab.tab.accessoryView?.needsDisplay = true }
        layout()
        sidebar.scene.reveal()
        writer.motion.follow(writer)
    }
    func windowDidMiniaturize(_ notification: Notification) { MusicPulse.shared.refresh(excluding: self) }
    func windowDidDeminiaturize(_ notification: Notification) { MusicPulse.shared.refresh() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        MusicPulse.shared.refresh()
        if window?.occlusionState.contains(.visible) == true {
            sidebar.scene.reveal()
            writer.motion.follow(writer)
        } else {
            writer.motion.cancel()
            sidebar.scene.pause()
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        chapterStrip.endHover()
        writer.motion.cancel()
        outlineMotion.stop()
        sidebar.scene.leave()
        _ = cancelResize()
        for edge in [outlineDivider, divider, instantLeft, instantRight] { edge.clearHover() }
        editorRail.reset()
        previewRail.reset()
        outlineRail.reset()
        quickInsert.dismiss()
    }
    func windowWillClose(_ notification: Notification) {
        chapterStrip.reset()
        MusicPulse.shared.refresh(excluding: self)
        writer.motion.cancel()
        outlineMotion.stop()
        sidebar.scene.stop()
        editorRail.reset()
        previewRail.reset()
        outlineRail.reset()
        search.dismiss(focus: false)
        codeTools.reset()
        quickInsert.dismiss()
        versions?.dismiss()
        tableEditor.finish()
        savePosition()
        info.popover.close()
        info.reset?.cancel()
        info.announcement = nil
        info.dismissHint?.cancel()
        loaded = false
        pending?.cancel()
        statsJob?.cancel()
        styleJob?.cancel()
        scrollJob?.cancel()
    }
    func loadFile(_ value: String) {
        chapterStrip.reset()
        search.dismiss(focus: false)
        codeTools.reset()
        quickInsert.dismiss()
        versions?.dismiss()
        tableEditor.finish()
        contentRevision &+= 1
        info.popover.close()
        info.reset?.cancel()
        info.announcement = nil
        loaded = false
        pending?.cancel()
        pending = nil
        statsJob?.cancel()
        writer.live.clearImages()
        readingPosition = nil
        listLines = []
        lines = Lines(value)
        writer.layoutManager?.allowsNonContiguousLayout = lines.usesViewport
        writer.string = value
        let mark = markForOpening()
        chapterStrip.loadBookmarks(for: readingKey)
        writer.setSelectedRange(mark?.range(in: value as NSString, lines: lines) ?? NSRange(location: 0, length: 0))
        loaded = true
        preview.folder = doc?.fileURL?.deletingLastPathComponent()
        restyle()
        MusicPulse.shared.refresh()
        updateStats()
        if editing { window?.makeFirstResponder(writer) } else { window?.makeFirstResponder(preview.web) }
        if let mark { restorePosition(mark) } else if editing { restoreEditor(.top) }
    }
    func refreshURL() {
        if versions?.archive.folder != DocumentVersions(doc?.fileURL)?.folder { versions?.dismiss() }
        if let key = ReadingHistory.key(for: doc?.fileURL), key != readingKey {
            readingKey = key
            chapterStrip.loadBookmarks(for: key, carrying: true)
        }
        preview.folder = doc?.fileURL?.deletingLastPathComponent()
        writer.live.clearImages()
        refreshCaption()
        if mode == 3 { configureWriter() }
        render(reload: true)
    }
    func configureWriter() {
        guard loaded else { return }
        needsStyle = writer.hasMarkedText()
        guard !needsStyle else { return }
        writer.live.folder = preview.folder
        writer.live.lines = lines
        writer.configure(palette, size: Prefs.size, useMono: Prefs.mono, instant: mode == 3)
        writer.backgroundColor = contentPaper
    }
    func restyle() {
        guard loaded, let window else { return }
        chapterStrip.endHover()
        let preserve =
            editing && !writer.hasMarkedText() && lines.length > 0 && scroll.contentView.bounds.minY > 0.5
        let anchor = preserve ? editorAnchor() : nil
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let themeChanged = palette.style != Prefs.theme
        palette = Palette(dark: dark, style: Prefs.theme)
        if themeChanged { refreshPointers() }
        outlineSearch.refresh()
        if search.visible {
            search.query.refresh()
            search.replacement.refresh()
        }
        background.wantsLayer = true
        applyPageColor()
        preview.web.underPageBackgroundColor = palette.preview
        configureWriter()
        tableEditor.restyle()
        versions?.restyle()
        refreshCaption()
        directoryBar?.toggle.needsDisplay = true
        for item in window.toolbar?.items ?? [] where item.view is PageButton { item.view?.needsDisplay = true }
        refreshStatus()
        sidebar.palette = palette
        sidebar.needsDisplay = true
        outlineTitle.needsDisplay = true
        outlineFind.contentTintColor = palette.detail
        for edge in [outlineDivider, divider, instantLeft, instantRight] { edge.needsDisplay = true }
        foldAll.contentTintColor = palette.detail
        emptyOutline.textColor = palette.detail
        // reloadData clears the selection during an appearance transition.
        // Restore the reading position after the outline rows have reloaded.
        reloadOutline()
        layout()
        if let anchor { restoreEditor(anchor) }
        render()
    }
    func flushPreview() {
        if (needsPreview || (showsPreview && preview.outlineOnly)) && !writer.hasMarkedText() { render() }
    }
    func render(reload: Bool = false, forExport: Bool = false) {
        guard loaded, preview.ready else { return }
        needsPreview = false
        if lastPreviewError != nil {
            lastPreviewError = nil
            refreshStatus()
        }
        preview.render(
            writer.string, palette: palette, size: Prefs.size + 1, sync: Prefs.sync, css: Prefs.css,
            external: Prefs.remote, reload: reload, outlineOnly: !showsPreview && !forExport && !reload,
            previewOnly: mode == 2
        ) { [weak self] in
            guard let self else { return }
            self.chapterStrip.viewportChanged()
            if self.needsPreview {
                if self.pending == nil { self.flushPreview() }
                return
            }
            if self.tableEditor.active {
                self.tableEditor.refresh()
            } else if Prefs.sync && self.mode == 1 && ProcessInfo.processInfo.systemUptime > self.syncPause {
                self.syncPreview()
            }
        }
    }
    func updateStats(deferred: Bool = false) {
        statsJob?.cancel()
        let text = writer.string
        if text.isEmpty {
            displayStats(0, 0)
            return
        }
        let delay: UInt64 = !deferred ? 0 : (lines.length > 90000 ? 280 : 100)
        statsJob = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay * 1_000_000) }
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .utility) {
                var chars = 0
                var words = 0
                for c in text where !c.isWhitespace {
                    chars += 1
                    if chars.isMultiple(of: 2048) && Task.isCancelled { return (0, 0) }
                }
                text.enumerateSubstrings(
                    in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]
                ) { _, _, _, stop in
                    words += 1
                    if Task.isCancelled { stop = true }
                }
                return (words, chars)
            }
            let (words, chars) = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, let self, self.loaded, self.lastPreviewError == nil else { return }
            self.displayStats(words, chars)
        }
    }
    private func displayStats(_ words: Int, _ chars: Int) {
        info.words = words
        info.chars = chars
        refreshStatus()
        updateLocation()
    }
    func updateLocation() {
        caption?.needsDisplay = true
        let selected = writer.selectedRange()
        guard selected.location != NSNotFound, NSMaxRange(selected) <= lines.length else { return }
        let i = lines.index(at: selected.location)
        preview.pendingItem = mode == 1 && selected.length == 0 && writer.isBlankItem(lines.range(i)) ? i : -1
        let col =
            (writer.string as NSString).substring(
                with: NSRange(location: lines.start(i), length: selected.location - lines.start(i))
            ).count + 1
        if tableEditor.active {
            location.title = "表格  \(tableEditor.row+1) 行，\(tableEditor.column+1) 列"
        } else if selected.length > 0 {
            location.title = "已选 \((writer.string as NSString).substring(with:selected).count) 个字符"
        } else {
            location.title = "第 \(i+1) 行，第 \(col) 列"
        }
        if info.popover.isShown { updateDetails() }
        updateChapter(at: chapterStrip.readingLine ?? (mode == 2 ? Int(webPosition?.line ?? CGFloat(i)) : i))
    }
    func undoManager(for view: NSTextView) -> UndoManager? { doc?.undoManager }
    func textDidChange(_ notification: Notification) {
        guard loaded else { return }
        chapterStrip.dismiss()
        chapterStrip.useSelection()
        codeTools.hide()
        if !tableEditor.writing { tableEditor.finish() }
        writer.pictureHandle.clear()
        contentRevision &+= 1
        let value = writer.string
        if lines.length == 0 || value.isEmpty { writer.setNeedsDisplay(writer.visibleRect) }
        doc?.file.text = value
        versions?.compare()
        lines = writer.live.consumeIndex(for: value)
        if let layout = writer.layoutManager, layout.allowsNonContiguousLayout != lines.usesViewport {
            layout.allowsNonContiguousLayout = lines.usesViewport
        }
        writer.live.lines = lines
        needsPreview = true
        search.documentChanged()
        quickInsert.schedule()
        scheduleUpdate()
    }
    func scheduleUpdate() {
        guard loaded, !writer.hasMarkedText() else { return }
        updateStats(deferred: true)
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
        if editing { chapterStrip.useSelection() }
        quickInsert.schedule()
        writer.updateLineBand()
        writer.pictureHandle.hover(nil)
        checkpointSoon()
        updateLocation()
        if mode == 3 { writer.live.selectionChanged(in: writer) }
        writer.motion.follow(writer)
    }
    @objc func scrolled() {
        guard loaded else { return }
        writer.motion.viewportChanged(in: writer)
        chapterStrip.viewportChanged(scrolled: !arrangingPanes)
        measureEditorRail(announce: true)
        codeTools.hide()
        quickInsert.schedule()
        if mode == 3 { tableEditor.refreshSoon() }
        if mode == 3 { writer.pictureHandle.hover(nil) }
        checkpointSoon()
        if lines.usesViewport && abs(scroll.contentView.bounds.minY - lastHighlightY) > 230 && styleJob == nil {
            lastHighlightY = scroll.contentView.bounds.minY
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.loaded else { return }
                self.styleJob = nil
                self.lastHighlightY = self.scroll.contentView.bounds.minY
                if self.mode == 3 {
                    self.writer.live.update(in: self.writer, preservingPosition: true)
                    self.codeTools.highlight()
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
        guard let pin = editorPin() else { return }
        webPosition = pin
        preview.scroll(line: pin.line, ratio: pin.ratio)
    }
    private func moveEditor(_ pin: ReadingMark.Pin) {
        webPosition = pin
        checkpointSoon()
        guard Prefs.sync else { return }
        if mode == 2 {
            // Defer the mapping until the editor once again has its final width.
            readingPosition = (pin.line, pin.ratio)
            return
        }
        if mode == 1 { alignEditorToPreview(pin.line, pin.ratio) }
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
    func jump(_ line: Int) {
        guard line >= 0, line < lines.count else { return }
        let previous = chapter.current.flatMap { index in
            headings.indices.contains(index) && headingQuery.isEmpty ? headingRow(at: headings[index].line) : nil
        }
        endChapterSearch()
        syncPause = ProcessInfo.processInfo.systemUptime + 0.18
        let offset = lines.start(line)
        if mode == 2 { webPosition = ReadingMark.Pin(line: CGFloat(line), ratio: 0) }
        writer.setSelectedRange(NSRange(location: offset, length: 0))
        updateChapter(at: line)
        readingPosition = nil
        if editing { window?.makeFirstResponder(writer) }
        // In a long manuscript the clip view can still be sized from an
        // estimate. Let TextKit reveal the target glyph first, then align
        // the heading using the updated height rather than the old limit.
        if editing, lines.usesViewport, offset < lines.length {
            let target = NSRange(location: offset, length: 1)
            writer.layoutManager?.ensureLayout(forCharacterRange: target)
            writer.scrollRangeToVisible(target)
        }
        let y = writer.verticalOffset(for: offset)
        scroll.contentView.scroll(
            to: NSPoint(x: 0, y: min(max(0, writer.bounds.height - scroll.contentSize.height), y)))
        scroll.reflectScrolledClipView(scroll.contentView)
        chapterStrip.useSelection()
        preview.scroll(line: CGFloat(line), ratio: 0, force: true)
        outlineMotion.land(in: self, from: previous)
    }
}

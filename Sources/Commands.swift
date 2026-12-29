import AppKit
import UniformTypeIdentifiers

private typealias ID = NSToolbarItem.Identifier
private let ids = [
    "outline", "heading", "bold", "italic", "strike", "code", "list", "link", "photo", "layout", "theme", "export",
].map { ID($0) }
private let modeImages = [
    "rectangle.lefthalf.filled", "rectangle.split.2x1", "rectangle.righthalf.filled", "square.and.pencil",
]
extension Workspace: NSToolbarDelegate, NSMenuItemValidation {
    @objc func newTab(_ sender: Any?) {
        guard let window else { return }
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false)
            if document.windowControllers.isEmpty { document.makeWindowControllers() }
            if let next = document.windowControllers.first?.window, window.tabbedWindows?.contains(next) != true {
                window.addTabbedWindow(next, ordered: .above)
            }
            document.showWindows()
        } catch {
            #if INTEGRATION
                Integration.check(false, "create tab \(error)")
            #else
                NSApp.presentError(error)
            #endif
        }
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        if Prefs.elegant {
            return [ids[0], .flexibleSpace, ID("documentName"), .flexibleSpace, ids[9], ID("more")]
        }
        return [ids[0], ID("documentName"), .flexibleSpace] + Array(ids[1...8]) + [
            .flexibleSpace, ids[9], .space, ids[10], ids[11],
        ]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if id == ID("documentName") {
            let item = NSToolbarItem(itemIdentifier: id)
            let view = DocumentCaption()
            view.owner = self
            view.centered = Prefs.elegant
            view.frame.size = view.intrinsicContentSize
            item.label = "文稿名称"
            item.visibilityPriority = .high
            item.isBordered = false
            item.view = view
            caption = view
            refreshCaption()
            return item
        }
        if Prefs.elegant && (id == ids[0] || id == ids[9] || id == ID("more")) {
            let kind: PageButton.Kind = id == ids[0] ? .outline : id == ids[9] ? .pages : .more
            let item = NSToolbarItem(itemIdentifier: id)
            let button = PageButton(kind: kind, owner: self)
            item.label = button.toolTip ?? ""
            item.isBordered = false
            item.visibilityPriority = .high
            item.autovalidates = false
            item.view = kind == .outline ? DirectoryBar(button) : button
            item.target = self
            item.action = button.action
            if kind == .outline {
                outlineButton = item
                item.isNavigational = true
            }
            if kind == .pages { viewPicker = button }
            return item
        }
        if id == ids[9] {
            let labels = LayoutPreferences.modes
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: zip(modeImages, labels).map { symbol($0, $1) }, selectionMode: .selectOne, labels: labels,
                target: self,
                action: #selector(viewChanged))
            group.label = "视图"
            group.visibilityPriority = .high
            group.selectedIndex = mode
            for (i, item) in group.subitems.enumerated() { item.toolTip = labels[i] + "  ⌘\(i+1)" }
            group.subitems.last?.toolTip = "即时渲染  ⌘4　点按段落即可编辑"
            group.isBordered = true
            modeControl = group
            updateViewSwitcher()
            return group
        }
        let actions: [(String, String, Selector, Int)] = [
            ("sidebar.left", "文稿目录  ⌥⌘O", #selector(toggleOutline), 0),
            ("textformat.size", "标题与段落", #selector(headingMenu), 0),
            ("bold", "粗体  ⌘B", #selector(format), 10),
            ("italic", "斜体  ⌘I", #selector(format), 11),
            ("strikethrough", "删除线  ⇧⌘X", #selector(format), 12),
            ("chevron.left.forwardslash.chevron.right", "行内代码  ⌘E", #selector(format), 13),
            ("list.bullet", "列表与引用", #selector(listMenu), 0),
            ("link", "插入链接  ⌘K", #selector(format), 14),
            ("photo", "插入图片", #selector(insertPhoto), 0),
            ("", "", #selector(toggleOutline), 0),
            ("paintpalette", "外观与排版", #selector(themeMenu), 0),
            ("square.and.arrow.up", "导出与打印", #selector(outputMenu), 0),
        ]
        guard let index = ids.firstIndex(of: id) else { return nil }
        let (name, label, action, tag) = actions[index]
        let item = NSToolbarItem(itemIdentifier: id)
        if index == 1 {
            let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
                let title = NSAttributedString(
                    string: "H",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor.black,
                    ])
                title.draw(at: NSPoint(x: 0, y: -1))
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: 14, y: 10))
                arrow.line(to: NSPoint(x: 16.5, y: 7.5))
                arrow.line(to: NSPoint(x: 19, y: 10))
                arrow.lineWidth = 1.5
                arrow.lineCapStyle = .round
                arrow.lineJoinStyle = .round
                NSColor.black.setStroke()
                arrow.stroke()
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = label
            item.image = image
        } else {
            item.image = symbol(name, label)
        }
        item.label = String(label.prefix(while: { $0 != " " }))
        item.toolTip = label
        item.tag = tag
        item.target = self
        item.action = action
        item.isBordered = !Prefs.elegant
        item.autovalidates = false
        if index == 0 {
            outlineButton = item
            item.isNavigational = true
        }
        return item
    }
    // Reserve room for the document name when the formatter is visible.
    // Collapsing only the view picker keeps toolbar order and preferences intact.
    func updateViewSwitcher() {
        if let viewPicker {
            if viewPicker.tag != mode {
                viewPicker.refresh()
                InkMotion.fadeIn(viewPicker)
            }
            return
        }
        guard let group = modeControl, group.subitems.indices.contains(mode) else { return }
        let small = (window?.frame.width ?? 1000) < 884
        let style: NSToolbarItemGroup.ControlRepresentation = small ? .collapsed : .expanded
        if group.controlRepresentation != style { group.controlRepresentation = style }
        if small {
            let image = group.subitems[mode].image
            if group.image !== image { group.image = image }
            group.toolTip = "切换视图 · " + LayoutPreferences.modes[mode]
        } else if group.image != nil {
            group.image = nil
            group.toolTip = nil
        }
    }
    func viewChoicesMenu() -> NSMenu {
        let menu = NSMenu(title: "切换视图")
        for (index, title) in LayoutPreferences.modes.enumerated() {
            let item = menu.command(title, #selector(viewMenu(_:)), String(index + 1), target: self, tag: index)
            item.image = symbol(modeImages[index], title)
            item.state = index == mode ? .on : .off
        }
        return menu
    }
    @objc func showViewChoices() {
        let menu = viewChoicesMenu()
        guard let button = viewPicker else {
            pop(menu)
            return
        }
        let p = button.convert(button.bounds, to: background)
        let x = min(p.maxX - menu.size.width, background.bounds.maxX - menu.size.width - 6)
        menu.popUp(positioning: nil, at: NSPoint(x: max(6, x), y: p.minY - 3), in: background)
    }
    @objc func viewChanged(_ sender: NSToolbarItemGroup) { setMode(sender.selectedIndex) }
    @objc func viewMenu(_ sender: NSMenuItem) { setMode(sender.tag) }
    func setMode(_ index: Int) {
        guard LayoutPreferences.modes.indices.contains(index) else { return }
        if index != mode { search.dismiss(focus: false) }
        quickInsert.dismiss()
        codeTools.hide()
        tableEditor.finish()
        let previous = mode
        modeGeneration += 1
        var initialY: CGFloat?
        if previous == 2, index != 2, Prefs.sync {
            // Queue the read before resizing WebKit. Keep switching immediate,
            // and never let a late reply undo a subsequent edit or scroll.
            let generation = modeGeneration
            let revision = contentRevision
            preview.capturePendingPosition { [weak self] pin in
                guard let self, self.loaded, generation == self.modeGeneration, Prefs.sync,
                    revision == self.contentRevision, pin.valid(self.lines), let initialY,
                    abs(self.scroll.contentView.bounds.minY - initialY) < 1
                else { return }
                self.webPosition = pin
                self.alignEditorToPreview(pin.line, pin.ratio)
                if self.mode == 1 { self.preview.scroll(line: pin.line, ratio: pin.ratio) }
            }
        }
        let changeStyle = (previous == 3) != (index == 3)
        let anchor = changeStyle && editing ? editorAnchor() : nil
        if editing && index == 2 {
            switch editorAnchor() {
            case .top: priorEditorLine = 0
            case .bottom: priorEditorLine = -1
            case .line(let line): priorEditorLine = line
            }
        }
        if previous != index, writer.hasMarkedText() { writer.unmarkText() }
        mode = index
        applyPageColor()
        Prefs.defaults.set(index, forKey: "viewMode")
        modeControl?.selectedIndex = mode
        updateViewSwitcher()
        // Leave the decorated layout at its original width. In particular,
        // never squeeze a live image or wide table into the source pane.
        if previous == 3 && changeStyle { configureWriter() }
        layout()
        if mode == 3 && changeStyle { configureWriter() }
        if editing, let anchor { restoreEditor(anchor) }
        if showsPreview && previous != index {
            if lines.length == 0 { needsPreview = true }
            flushPreview()
        }
        if editing {
            window?.makeFirstResponder(writer)
            if previous == 2, Prefs.sync, let pin = readingPosition {
                alignEditorToPreview(pin.line, pin.ratio)
            }
            readingPosition = nil
        } else {
            window?.makeFirstResponder(preview.web)
            if previous == 0 || previous == 3, Prefs.sync { alignPreviewToEditor() }
        }
        if mode == 1 { syncPreview() }
        updateLocation()
        initialY = scroll.contentView.bounds.minY
    }
    @objc func toggleOutline() {
        if priorOutlineQuery != nil {
            endChapterSearch()
            return
        }
        if let prior = layoutBeforeFocus {
            toggleFocus()
            if prior.outline || layoutBeforeFocus != nil { return }
        }
        let show = sidebar.isHidden
        Prefs.defaults.set(show, forKey: "outlineShown")
        showOutline(show)
    }
    @objc func toggleSync() {
        Prefs.set("sync", !Prefs.sync)
        showSyncHint()
    }
    @objc func refresh() {
        writer.live.clearImages()
        if mode == 3 { configureWriter() }
        updateStats()
        render(reload: true)
    }
    @objc func findText(_ sender: NSMenuItem) {
        switch NSTextFinder.Action(rawValue: sender.tag) {
        case .showReplaceInterface: search.show(replace: true)
        case .nextMatch: search.step(false)
        case .previousMatch: search.step(true)
        default: search.show(replace: false)
        }
    }
    @objc func format(_ sender: AnyObject) {
        let tag = (sender as? NSToolbarItem)?.tag ?? (sender as? NSMenuItem)?.tag ?? -1
        let edit: Edit
        switch tag {
        case 0...6: edit = .header(tag)
        case 10: edit = .wrap("**", "**", "粗体文字")
        case 11: edit = .wrap("*", "*", "斜体文字")
        case 12: edit = .wrap("~~", "~~", "删除文字")
        case 13: edit = .wrap("`", "`", "代码")
        case 14: edit = .link
        case 15: edit = .prefix("- ")
        case 16: edit = .prefix("1. ")
        case 17: edit = .prefix("- [ ] ")
        case 18: edit = .prefix("> ")
        case 19: edit = .code
        case 20:
            editTable()
            return
        case 21: edit = .rule
        default: return
        }
        if !editing { setMode(1) }
        window?.makeFirstResponder(writer)
        writer.apply(edit)
    }
    func pop(_ menu: NSMenu) {
        let p = window?.mouseLocationOutsideOfEventStream ?? .zero
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: min(p.x, background.bounds.width - 150), y: background.bounds.height - 1), in: background
        )
    }
    @objc func headingMenu() {
        let menu = NSMenu()
        Self.headingsMenu(menu)
        pop(menu)
    }
    static func headingsMenu(_ menu: NSMenu) {
        for (i, label) in ["正文", "一级标题", "二级标题", "三级标题", "四级标题", "五级标题", "六级标题"].enumerated() {
            menu.command(label, #selector(format), String(i), [.control, .command], tag: i)
        }
    }
    @objc func listMenu() {
        let menu = NSMenu()
        Self.lists(menu)
        pop(menu)
    }
    static func lists(_ menu: NSMenu) {
        for (i, label) in ["无序列表", "有序列表", "任务列表", "引用", "代码块", "插入或编辑表格", "分隔线"].enumerated() {
            menu.command(
                label, #selector(format), ["u", "o", "l", ".", "c", "t", "-"][i], [.command, .shift], tag: i + 15)
        }
    }
    @objc func themeMenu() {
        let menu = NSMenu()
        Self.themes(menu)
        pop(menu)
    }
    static func themes(_ menu: NSMenu) {
        for (i, label) in ["跟随系统", "浅色", "深色"].enumerated() { menu.command(label, #selector(chooseTheme), tag: i) }
        menu.divider()
        for (key, label) in zip(Typography.themeKeys, Typography.themeNames) {
            menu.command(label, #selector(chooseTheme), tag: 3).representedObject = key
        }
        menu.divider()
        menu.command("源码使用等宽字体", #selector(chooseTheme), tag: 6)
        menu.command("放大字号", #selector(chooseTheme), "=", tag: 7)
        menu.command("缩小字号", #selector(chooseTheme), "-", tag: 8)
        menu.command("恢复默认字号", #selector(chooseTheme), "0", tag: 9)
        menu.divider()
        menu.command("载入预览 CSS…", #selector(chooseTheme), tag: 10)
        menu.command("清除自定义 CSS", #selector(chooseTheme), tag: 11)
        menu.command("显示 HTTPS 远程图片", #selector(chooseTheme), tag: 12)
    }
    @objc func chooseTheme(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0...2: Prefs.set("mode", ["system", "light", "dark"][sender.tag])
        case 3:
            if let key = sender.representedObject as? String, Typography.themeKeys.contains(key) {
                Prefs.set("theme", key)
            }
        case 6: Prefs.set("mono", !Prefs.mono)
        case 7: Prefs.set("size", min(32, Int(Prefs.size) + 1))
        case 8: Prefs.set("size", max(11, Int(Prefs.size) - 1))
        case 9: Prefs.set("size", 16)
        case 10:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]
            panel.beginSheetModal(for: window!) { result in
                if result == .OK, let url = panel.url {
                    do { Prefs.set("css", try String(contentsOf: url, encoding: .utf8)) } catch {
                        NSApp.presentError(error)
                    }
                }
            }
        case 11: Prefs.set("css", "")
        case 12: Prefs.set("remote", !Prefs.remote)
        default: break
        }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if versions != nil { return item.action == #selector(showVersions) }
        switch item.action {
        case #selector(toolbarStyleChanged(_:)): item.state = (item.tag == 0) == Prefs.elegant ? .on : .off
        case #selector(copySourceCode(_:)): return codeTools.selectedCode(whole: item.tag == 1) != nil
        case #selector(createSnapshot), #selector(showVersions): return doc?.fileURL != nil
        case #selector(toggleOutline): item.state = sidebar.isHidden ? .off : .on
        case #selector(toggleFocus):
            item.title = layoutBeforeFocus == nil ? "专注书写" : "退出专注书写"
            return (window?.firstResponder as? NSTextView)?.hasMarkedText() != true && window?.attachedSheet == nil
        case #selector(showChapters): return !headings.isEmpty && !writer.hasMarkedText()
        case #selector(toggleTools): item.title = window?.toolbar?.isVisible == true ? "隐藏工具栏" : "显示工具栏"
        case #selector(toggleStatus): item.title = statusShown ? "隐藏状态栏" : "显示状态栏"
        case #selector(chooseReadingWidth(_:)):
            item.state = (mode == 3 ? instantWidth : preview.readingWidth) == item.tag ? .on : .off
            return mode == 3 || showsPreview
        case #selector(stepReadingWidth(_:)):
            return mode == 3 || (showsPreview && preview.ready && !preview.measuring)
        case #selector(toggleSync): item.state = Prefs.sync ? .on : .off
        case #selector(viewMenu): item.state = item.tag == mode ? .on : .off
        case #selector(chooseTheme):
            switch item.tag {
            case 0...2: item.state = Prefs.mode == ["system", "light", "dark"][item.tag] ? .on : .off
            case 3: item.state = Prefs.theme == (item.representedObject as? String) ? .on : .off
            case 6: item.state = Prefs.mono ? .on : .off
            case 11: return !Prefs.css.isEmpty
            case 12: item.state = Prefs.remote ? .on : .off
            default: break
            }
        default: break
        }
        return true
    }
}

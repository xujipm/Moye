import AppKit

/// A bookmark in the current theme at the edge of the selected native tab. Leave
/// all clicks, drag targets, the close button and tab overflow to AppKit.
private final class TabBookmark: NSView {
    weak var documentWindow: NSWindow?
    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: 13) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let documentWindow, documentWindow.tabGroup?.selectedWindow === documentWindow,
            let workspace = documentWindow.windowController as? Workspace
        else { return }
        let slip = NSBezierPath()
        slip.move(to: NSPoint(x: 1, y: 12))
        slip.line(to: NSPoint(x: 8, y: 12))
        slip.line(to: NSPoint(x: 8, y: 1))
        slip.line(to: NSPoint(x: 4.5, y: 3.6))
        slip.line(to: NSPoint(x: 1, y: 1))
        slip.close()
        workspace.palette.seal.setFill()
        slip.fill()
    }
}

/// A single, quiet title. Keep the real window title and represented URL
/// intact for macOS tabs, the Window menu, accessibility and file operations.
final class DocumentCaption: NSView {
    weak var owner: Workspace?
    var name = "未命名"
    var centered = true
    override var mouseDownCanMoveWindow: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: centered ? 202 : 125, height: 26) }
    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let colors = owner.palette
        let paper = colors.theme == .paper && Prefs.bodyFont == "auto"
        let font = owner.writer.typography.headline(
            colors.isInk ? 16 : paper ? 15 : 14, weight: paper ? .regular : .medium)
        let color = colors.title.withAlphaComponent(window?.isMainWindow == true ? 1 : 0.88)
        var label = bounds.insetBy(dx: 11, dy: 0)
        let showsStamp = label.width >= 65
        if showsStamp {
            label.origin.x += 25
            label.size.width -= 25
        }
        let rect = ChromeText.draw(
            name, in: label, font: font, color: color,
            alignment: centered ? .center : .left, kern: colors.theme.literary ? 1.0 : 0.4, truncate: .middle)
        if showsStamp && rect.minX >= 24 {
            InkArt.stamp(
                in: NSRect(x: round(rect.minX) - 24, y: bounds.midY - 8.5, width: 17, height: 17),
                palette: colors)
        }
        if owner.doc?.isDocumentEdited == true {
            let right = rect.maxX
            colors.seal.setFill()
            NSBezierPath(ovalIn: NSRect(x: round(right) + 5, y: bounds.midY - 2, width: 4, height: 4)).fill()
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let url = owner?.doc?.fileURL else { return nil }
        let menu = NSMenu()
        menu.command("在访达中显示", #selector(reveal), target: self).toolTip = url.path
        menu.command("另存为…", #selector(NSDocument.saveAs(_:)), target: owner?.doc)
        return menu
    }
    @objc private func reveal() {
        if let url = owner?.doc?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

extension Workspace {
    var contentPaper: NSColor {
        mode == 0 ? palette.editor : palette.preview
    }
    func applyPageColor() {
        // One sheet across the window. Only clipped type needs to soften at its edge.
        let paper = contentPaper
        background.layer?.backgroundColor = paper.cgColor
        scroll.backgroundColor = paper
        writer.backgroundColor = paper
        sidebar.paper = paper
        outlineDivider.needsDisplay = true
        window?.backgroundColor = paper
        window?.titlebarSeparatorStyle = .none
        if window?.titlebarAppearsTransparent == false { window?.titlebarAppearsTransparent = true }
    }
    func refreshCaption() {
        guard let window else { return }
        var full = doc?.fileURL?.lastPathComponent ?? doc?.displayName ?? window.title
        if full.isEmpty { full = "未命名" }
        let path = full as NSString
        let simple =
            ["md", "markdown", "mdown", "txt"].contains(path.pathExtension.lowercased())
            ? path.deletingPathExtension : full
        let tooltip = doc?.fileURL?.path ?? full
        // Keep the native close, unsaved indicator, tab overview and drag behaviour.
        // The actual window title and the represented URL are left to NSDocument.
        window.tab.toolTip = tooltip
        if window.tab.accessoryView == nil {
            let mark = TabBookmark()
            mark.documentWindow = window
            mark.setAccessibilityElement(false)
            window.tab.accessoryView = mark
        }
        window.tab.accessoryView?.needsDisplay = true
        window.tab.attributedTitle = NSAttributedString(
            string: simple,
            attributes: [
                .font: writer.typography.headline(palette.theme.literary ? 14.5 : 13, weight: .medium),
                .kern: palette.theme.literary ? 0.7 : 0.18,
            ])
        guard let caption else { return }
        caption.name = simple
        caption.toolTip = tooltip
        caption.setAccessibilityElement(true)
        caption.setAccessibilityRole(.staticText)
        caption.setAccessibilityLabel(full)
        caption.needsDisplay = true
    }
    func installToolbar() {
        guard let window else { return }
        let wasVisible = window.toolbar?.isVisible ?? LayoutPreferences.showToolbar
        let elegant = Prefs.elegant
        applyPageColor()
        window.toolbar?.delegate = nil
        modeControl = nil
        viewPicker = nil
        caption = nil
        outlineButton = nil
        let bar = NSToolbar(identifier: elegant ? "Moye.Elegant" : "Moye.Quick")
        bar.displayMode = .iconOnly
        bar.sizeMode = .small
        bar.delegate = self
        let middle =
            elegant ? ["documentName"] : ["heading", "bold", "italic", "strike", "code", "list", "link", "photo"]
        bar.centeredItemIdentifiers = Set(middle.map { NSToolbarItem.Identifier($0) })
        bar.allowsUserCustomization = false
        window.toolbarStyle = .unifiedCompact
        window.titleVisibility = .hidden
        window.toolbar = bar
        bar.isVisible = wasVisible
        window.titleVisibility = wasVisible || layoutBeforeFocus != nil ? .hidden : .visible
        refreshCaption()
        refreshStatus()
        layout()
    }
    @objc func toolbarStyleChanged(_ sender: NSMenuItem) {
        Prefs.set("toolbarMode", sender.tag == 0 ? "elegant" : "quick")
    }
    static func toolbarModeMenu(_ menu: NSMenu) {
        menu.command("优雅模式", #selector(toolbarStyleChanged(_:)), tag: 0)
        menu.command("快捷操作模式", #selector(toolbarStyleChanged(_:)), tag: 1)
    }
    @objc func moreActions() {
        let menu = NSMenu()
        menu.command("设置…", #selector(ApplicationDelegate.showPreferences(_:)), ",", target: NSApp.delegate)
        menu.command("专注书写", #selector(toggleFocus), "i", [.command, .option], target: self)
        Self.toolbarModeMenu(menu.sub("工具栏模式"))
        Self.themes(menu.sub("外观与排版"))
        menu.divider()
        menu.command("版本历史", #selector(showVersions))
        Self.outputs(menu)
        pop(menu)
    }
}

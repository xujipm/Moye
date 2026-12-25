import AppKit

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
        let paper = Prefs.theme == "paper" && Prefs.bodyFont == "auto"
        let font = owner.writer.typography.prose(paper ? 15 : 13.5, weight: paper ? .regular : .medium)
        let color = NSColor.labelColor.withAlphaComponent(window?.isMainWindow == true ? 0.76 : 0.63)
        let rect = ChromeText.draw(
            name, in: bounds.insetBy(dx: 11, dy: 0), font: font, color: color,
            alignment: centered ? .center : .left, kern: 0.45, truncate: .middle)
        if owner.doc?.isDocumentEdited == true {
            let right = rect.maxX
            owner.palette.accent.withAlphaComponent(0.7).setFill()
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
    func applyPageColor() {
        background.layer?.backgroundColor = (mode >= 2 && Prefs.elegant ? palette.preview : palette.editor).cgColor
    }
    func refreshCaption() {
        guard let caption else { return }
        var full = doc?.fileURL?.lastPathComponent ?? doc?.displayName ?? window?.title ?? ""
        if full.isEmpty { full = "未命名" }
        let path = full as NSString
        let simple =
            ["md", "markdown", "mdown", "txt"].contains(path.pathExtension.lowercased())
            ? path.deletingPathExtension : full
        caption.name = simple
        caption.toolTip = doc?.fileURL?.path ?? full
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
        window.titleVisibility = wasVisible ? .hidden : .visible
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
        Self.toolbarModeMenu(menu.sub("工具栏模式"))
        Self.themes(menu.sub("外观与排版"))
        menu.divider()
        menu.command("版本历史", #selector(showVersions))
        Self.outputs(menu)
        pop(menu)
    }
}

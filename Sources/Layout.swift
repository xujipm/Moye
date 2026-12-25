import AppKit

// Only explicit user choices update the saved layout. Window resizing must never
// overwrite a preferred width with a temporarily constrained measurement.
struct LayoutPreferences {
    static let modes = ["仅编辑", "双栏", "仅预览", "即时渲染"]
    static let keys = [
        "viewMode", "split", "outlineShown", "outlineWidth", "toolbarShown", "statusShown", "readingWidth",
        "instantWidth",
    ]
    static let initial: [String: Any] = [
        "viewMode": 1, "split": 0.5, "outlineShown": false, "outlineWidth": 205.0,
        "toolbarShown": true, "statusShown": true, "readingWidth": 0, "instantWidth": 0,
    ]
    static var mode: Int {
        let value = Prefs.defaults.integer(forKey: "viewMode")
        return modes.indices.contains(value) ? value : 1
    }
    static var split: CGFloat {
        let value = Prefs.defaults.double(forKey: "split")
        return value.isFinite && value > 0 && value < 1 ? value : 0.5
    }
    static var outlineWidth: CGFloat { min(480, max(150, Prefs.defaults.double(forKey: "outlineWidth"))) }
    static var showOutline: Bool { Prefs.defaults.bool(forKey: "outlineShown") }
    static var showToolbar: Bool { Prefs.defaults.bool(forKey: "toolbarShown") }
    static var showStatus: Bool { Prefs.defaults.bool(forKey: "statusShown") }
    // 0 follows the original theme, -1 fills the pane, positive values are CSS points.
    static var readingWidth: Int { normalized(Prefs.defaults.integer(forKey: "readingWidth")) }
    static var instantWidth: Int { normalized(Prefs.defaults.integer(forKey: "instantWidth")) }
    static func normalized(_ n: Int) -> Int { n == -1 ? -1 : n <= 0 ? 0 : min(16384, max(144, n)) }
    static func reset() { for key in keys { Prefs.defaults.removeObject(forKey: key) } }
}

final class WritingWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if let owner = windowController as? Workspace, owner.versions != nil {
            if event.type == .keyDown && event.keyCode == 53 && attachedSheet == nil {
                owner.versions?.dismiss()
                return
            }
            super.sendEvent(event)
            return
        }
        if let owner = windowController as? Workspace, owner.loaded {
            if event.type == .mouseMoved {
                owner.codeTools.hover(owner.writer.convert(event.locationInWindow, from: nil))
            }
            let menu = owner.quickInsert
            if menu.active && (event.type == .leftMouseDown || event.type == .rightMouseDown)
                && (!menu.visible || !menu.bounds.contains(menu.convert(event.locationInWindow, from: nil)))
            {
                menu.dismiss()
            }
            owner.tableEditor.track(event)
        }
        // The insertion point stays in the editor while the mouse is dragging.
        // Consume Escape only if there is a pending resize to roll back.
        if event.type == .keyDown, event.keyCode == 53,
            let owner = windowController as? Workspace, owner.cancelResize()
        {
            return
        }
        if event.type == .keyDown, event.keyCode == 53, let owner = windowController as? Workspace,
            owner.search.visible, !owner.quickInsert.visible, !owner.tableEditor.active,
            (firstResponder as? NSTextView)?.hasMarkedText() != true,
            !owner.outlineSearch.hasFocus, attachedSheet == nil
        {
            owner.search.dismiss()
            return
        }
        super.sendEvent(event)
    }

    override func toggleToolbarShown(_ sender: Any?) {
        guard let owner = windowController as? Workspace else {
            super.toggleToolbarShown(sender)
            return
        }
        owner.toggleTools()
    }
}

final class Divider: NSView {
    weak var scrollTarget: NSScrollView?
    var read: () -> CGFloat = { 0 }
    var valueAt: (CGFloat) -> CGFloat = { $0 }
    var update: (_ value: CGFloat, _ save: Bool) -> Void = { _, _ in }
    var resetValue: CGFloat = 0.5
    var idleLine = true
    private struct Drag {
        let startX: CGFloat
        let centerX: CGFloat
        let original: CGFloat
        var moved = false
    }
    private var drag: Drag?
    private var handleY: CGFloat? { didSet { if handleY != oldValue { needsDisplay = true } } }
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let newArea = NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(newArea)
        area = newArea
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        handleY = round(convert(event.locationInWindow, from: nil).y)
    }
    override func mouseExited(with event: NSEvent) { if drag == nil { handleY = nil } }
    override func draw(_ dirtyRect: NSRect) {
        if idleLine {
            ((window?.windowController as? Workspace)?.palette.line ?? .separatorColor).setFill()
            NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
        }
        guard let handleY else { return }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let width: CGFloat = contrast ? 3 : 2
        let y = max(6, min(bounds.height - 30, handleY - 12))
        NSColor.labelColor.withAlphaComponent(contrast ? 0.9 : (drag?.moved == true ? 0.44 : 0.27)).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: bounds.midX - width / 2, y: y, width: width, height: 24),
            xRadius: 1, yRadius: 1
        ).fill()
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            update(resetValue, true)
            handleY = nil
            return
        }
        drag = Drag(startX: event.locationInWindow.x, centerX: frame.midX, original: read())
        mouseMoved(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let current = drag else { return }
        let dx = event.locationInWindow.x - current.startX
        guard current.moved || abs(dx) >= 3 else { return }
        drag?.moved = true
        NSCursor.resizeLeftRight.set()
        mouseMoved(with: event)
        let value = abs(dx) < 1 ? current.original : valueAt(current.centerX + dx)
        if value != read() { update(value, false) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let current = drag else { return }
        drag = nil
        if current.moved && current.original != read() { update(read(), true) }
        let point = convert(event.locationInWindow, from: nil)
        handleY = bounds.contains(point) ? round(point.y) : nil
        needsDisplay = true
    }
    func cancelDrag() -> Bool {
        guard let current = drag else { return false }
        drag = nil
        handleY = nil
        if current.moved { update(current.original, false) }
        return true
    }
    override func scrollWheel(with event: NSEvent) {
        if let scrollTarget {
            scrollTarget.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

extension Workspace {
    var outlinePanelWidth: CGFloat { min(outlineWidth, max(150, background.bounds.width - 458)) }
    var leftInset: CGFloat { sidebar.isHidden ? 0 : outlinePanelWidth + 18 }
    private var instantMax: CGFloat { max(144, background.bounds.width - leftInset - 52) }
    var instantInset: CGFloat {
        let desired = instantWidth == -1 ? instantMax : instantWidth == 0 ? 760 : CGFloat(instantWidth)
        return max(26, round((background.bounds.width - leftInset - desired) / 2))
    }
    private func boundedWidth(_ desired: CGFloat) -> Int {
        desired >= instantMax ? -1 : Int(round(max(min(300, instantMax - 60), desired)))
    }
    private func setInstantWidth(_ width: Int, save: Bool = true) {
        let next = LayoutPreferences.normalized(width)
        if save { Prefs.defaults.set(next, forKey: "instantWidth") }
        guard instantWidth != next else { return }
        instantWidth = next
        layout()
    }
    func cancelResize() -> Bool {
        writer.pictureHandle.cancel() || divider.cancelDrag() || outlineDivider.cancelDrag()
            || instantLeft.cancelDrag()
            || instantRight.cancelDrag() || preview.cancelMeasure()
    }
    func configureDividers() {
        divider.setAccessibilityLabel("编辑和预览分栏")
        divider.read = { [weak self] in self?.splitRatio ?? 0.5 }
        divider.valueAt = { [weak self] x in
            guard let self else { return 0.5 }
            let width = max(440, self.background.bounds.width - self.leftInset)
            return min(width - 220, max(220, x - self.leftInset)) / width
        }
        divider.update = { [weak self] value, save in self?.setSplit(value, save: save) }
        outlineDivider.idleLine = false
        outlineDivider.resetValue = 205
        outlineDivider.setAccessibilityLabel("文稿大纲宽度")
        outlineDivider.read = { [weak self] in self?.outlineWidth ?? 205 }
        outlineDivider.valueAt = { [weak self] x in
            guard let self else { return 205 }
            return min(self.background.bounds.width - 458, x - 14)
        }
        outlineDivider.update = { [weak self] value, save in self?.setOutlineWidth(value, save: save) }
        for guide in [instantLeft, instantRight] {
            background.addSubview(guide)
            guide.idleLine = false
            guide.scrollTarget = scroll
            guide.resetValue = 0
            let direction: CGFloat = guide === instantLeft ? -1 : 1
            guide.setAccessibilityLabel(direction < 0 ? "即时渲染正文左边距" : "即时渲染正文右边距")
            guide.read = { [weak self] in CGFloat(self?.instantWidth ?? 0) }
            guide.valueAt = { [weak self] x in
                guard let self else { return 0 }
                let middle = (self.background.bounds.width + self.leftInset) / 2
                return CGFloat(self.boundedWidth(2 * ((x - middle) * direction - 11)))
            }
            guide.update = { [weak self] value, save in self?.setInstantWidth(Int(value), save: save) }
        }
    }
    func setSplit(_ ratio: CGFloat, save: Bool = true) {
        if save { Prefs.defaults.set(ratio, forKey: "split") }
        guard splitRatio != ratio else { return }
        splitRatio = ratio
        layout()
    }
    func setOutlineWidth(_ width: CGFloat, save: Bool = true) {
        let next = round(min(480, max(150, width)))
        if save { Prefs.defaults.set(next, forKey: "outlineWidth") }
        guard next != outlineWidth else { return }
        outlineWidth = next
        layout()
    }
    func showOutline(_ show: Bool) {
        sidebar.isHidden = !show
        if show && sidebar.superview == nil {
            background.addSubview(sidebar)
            background.addSubview(outlineDivider)
        } else if !show {
            sidebar.removeFromSuperview()
            outlineDivider.removeFromSuperview()
        }
        outlineButton?.toolTip = show ? "隐藏文稿大纲  ⌥⌘O" : "显示文稿大纲  ⌥⌘O"
        layout()
        updateLocation()
    }
    @objc func toggleTools() {
        guard let toolbar = window?.toolbar else { return }
        toolbar.isVisible.toggle()
        window?.titleVisibility = toolbar.isVisible ? .hidden : .visible
        Prefs.defaults.set(toolbar.isVisible, forKey: "toolbarShown")
        layout()
    }
    @objc func toggleStatus() {
        statusShown.toggle()
        Prefs.defaults.set(statusShown, forKey: "statusShown")
        layout()
    }
    @objc func chooseReadingWidth(_ sender: NSMenuItem) {
        if mode == 3 { setInstantWidth(sender.tag) } else { preview.setReadingWidth(sender.tag) }
    }
    @objc func stepReadingWidth(_ sender: NSMenuItem) {
        if mode == 3 {
            let current = background.bounds.width - leftInset - instantInset * 2
            setInstantWidth(boundedWidth(current + CGFloat(sender.tag)))
        } else {
            preview.stepMeasure(by: sender.tag)
        }
    }
    @objc func resetLayout() {
        LayoutPreferences.reset()
        splitRatio = LayoutPreferences.split
        outlineWidth = LayoutPreferences.outlineWidth
        instantWidth = LayoutPreferences.instantWidth
        statusShown = LayoutPreferences.showStatus
        window?.toolbar?.isVisible = LayoutPreferences.showToolbar
        window?.titleVisibility = LayoutPreferences.showToolbar ? .hidden : .visible
        showOutline(LayoutPreferences.showOutline)
        preview.setReadingWidth(LayoutPreferences.readingWidth)
        setMode(LayoutPreferences.mode)
    }
    static func addLayoutItems(to menu: NSMenu) {
        menu.command("工具栏", #selector(toggleTools), "t", [.command, .option])
        menu.command("状态栏", #selector(toggleStatus), "/", [.command, .option])
        let widths = menu.sub("正文宽度")
        for (title, value) in [("默认", 0), ("紧凑 · 520", 520), ("适中 · 680", 680), ("宽版 · 960", 960), ("铺满预览区", -1)] {
            widths.command(title, #selector(chooseReadingWidth(_:)), tag: value)
        }
        widths.divider()
        widths.command("收窄正文", #selector(stepReadingWidth(_:)), "[", [.option, .command], tag: -32)
        widths.command("加宽正文", #selector(stepReadingWidth(_:)), "]", [.option, .command], tag: 32)
        menu.command("恢复默认布局", #selector(resetLayout))
    }
}

import AppKit

/// Keep counts current even while a short-lived confirmation is displayed.
@MainActor final class DocumentStatus {
    var words = 0, chars = 0
    var announcement: String?
    var reset: DispatchWorkItem?
    let popover = NSPopover()
    var details: [NSTextField] = []
    init() {
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 268, height: 174))
        popover.behavior = .transient
        popover.contentViewController = controller
        func label(_ text: String, _ box: NSRect, _ point: CGFloat, _ ink: NSColor, _ alignment: NSTextAlignment)
            -> NSTextField
        {
            let field = NSTextField(labelWithString: text)
            field.frame = box
            field.font = .monospacedDigitSystemFont(ofSize: point, weight: .regular)
            field.textColor = ink
            field.alignment = alignment
            field.lineBreakMode = .byTruncatingTail
            controller.view.addSubview(field)
            return field
        }
        for (i, name) in ["字符", "词", "行"].enumerated() {
            let x = 11 + CGFloat(i) * 82
            details.append(label("", NSRect(x: x, y: 124, width: 82, height: 26), 18, .labelColor, .center))
            _ = label(name, NSRect(x: x, y: 101, width: 82, height: 19), 11.5, .secondaryLabelColor, .center)
        }
        let rule = NSBox()
        rule.boxType = .separator
        rule.frame = NSRect(x: 21, y: 89, width: 226, height: 1)
        controller.view.addSubview(rule)
        for (i, name) in ["位置", "编码", "换行"].enumerated() {
            let y = 62 - CGFloat(i) * 23
            _ = label(name, NSRect(x: 20, y: y, width: 70, height: 19), 12, .secondaryLabelColor, .left)
            details.append(label("", NSRect(x: 86, y: y, width: 162, height: 19), 12, .labelColor, .right))
        }
        details[0].toolTip = "含 Markdown 标记，略去空格与换行"
    }
}

extension Workspace {
    var statusHeight: CGFloat { statusShown ? (Prefs.elegant ? 28 : 32) : 0 }
    var encodingLabel: String { doc?.file.encoding == .utf8 ? "UTF-8" : "UTF-16" }
    var endingLabel: String { doc?.file.eol == "\r\n" ? "CRLF" : doc?.file.eol == "\r" ? "CR" : "LF" }
    func setupStatus() {
        statusRule.boxType = .separator
        background.addSubview(statusRule)
        for button in [status, location, syncButton] {
            button.isBordered = false
            button.refusesFirstResponder = true
            button.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            button.target = self
            button.action = #selector(toggleDetails)
            button.title = ""
            background.addSubview(button)
        }
        location.inkAlignment = .right
        syncButton.action = #selector(toggleSync)
        refreshStatus()
    }
    func arrangeStatus() {
        let width = background.bounds.width
        let elegant = Prefs.elegant
        let height = statusHeight
        let pad: CGFloat = 18
        let half = min(245, width / 2 - 55)
        status.isHidden = !statusShown
        statusRule.isHidden = !statusShown
        statusRule.alphaValue = elegant ? 0.35 : 0.62
        statusRule.frame = NSRect(x: 0, y: height - 1, width: width, height: 1)
        status.inkAlignment = elegant ? .center : .left
        let buttonHalf =
            (info.announcement != nil || lastPreviewError != nil)
            ? half
            : min(
                half,
                max(48, ceil((status.title as NSString).size(withAttributes: [.font: status.font!]).width / 2) + 10)
            )
        status.frame =
            elegant
            ? NSRect(x: width / 2 - buttonHalf, y: 0, width: 2 * buttonHalf, height: height)
            : NSRect(x: pad, y: 0, width: max(1, width - 304), height: height)
        syncButton.isHidden = !statusShown || mode != 1
        let actionWidth: CGFloat = elegant ? 32 : 84
        syncButton.frame = NSRect(
            x: width - pad - actionWidth + (elegant ? 6 : 0), y: 0, width: actionWidth, height: height)
        location.isHidden = !statusShown || elegant
        location.frame = NSRect(x: width - pad - 156 - (mode == 1 ? 102 : 0), y: 0, width: 156, height: height)
        if !statusShown && info.popover.isShown { info.popover.close() }
    }
    func refreshStatus() {
        let elegant = Prefs.elegant
        let tint = palette.detail
        location.contentTintColor = tint
        status.contentTintColor = tint
        status.title =
            lastPreviewError != nil
            ? "暂时无法预览，点此重试"
            : info.announcement
                ?? (elegant
                    ? "\(info.chars.formatted()) 字符"
                    : "\(info.words.formatted()) 词    ·    \(info.chars.formatted()) 字符    ·    \(lines.count.formatted()) 行      \(encodingLabel)   \(endingLabel)")
        status.toolTip = lastPreviewError ?? info.announcement ?? "查看文稿信息"
        status.setAccessibilityLabel(status.title + "，" + (status.toolTip ?? ""))
        location.toolTip = "查看文稿信息"
        let label = Prefs.sync ? "同步滚动" : "独立滚动"
        syncButton.image = symbol(Prefs.sync ? "link" : "link.badge.plus", label)
        syncButton.title = elegant ? "" : label
        syncButton.imagePosition = elegant ? .imageOnly : .imageLeading
        syncButton.contentTintColor = Prefs.sync ? palette.accent.withAlphaComponent(0.82) : tint
        syncButton.toolTip = (Prefs.sync ? "改为独立滚动" : "同步两栏滚动") + "  ⌥⌘S"
        syncButton.setAccessibilityLabel(label)
        arrangeStatus()
        if info.popover.isShown { updateDetails() }
    }
    func announce(_ text: String, seconds: TimeInterval = 2) {
        info.reset?.cancel()
        info.announcement = text
        refreshStatus()
        let end = DispatchWorkItem { [weak self] in
            self?.info.announcement = nil
            self?.refreshStatus()
        }
        info.reset = end
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: end)
    }
    @objc func toggleDetails() {
        if lastPreviewError != nil {
            refresh()
            return
        }
        if info.popover.isShown {
            info.popover.close()
            return
        }
        updateDetails()
        let box = NSRect(x: Prefs.elegant ? status.bounds.midX : 98, y: status.bounds.maxY - 3, width: 1, height: 2)
        info.popover.show(relativeTo: box, of: status, preferredEdge: .maxY)
    }
    func updateDetails() {
        let values = [
            info.chars.formatted(), info.words.formatted(), lines.count.formatted(), location.title, encodingLabel,
            endingLabel,
        ]
        for (field, value) in zip(info.details, values) { field.stringValue = value }
    }
}

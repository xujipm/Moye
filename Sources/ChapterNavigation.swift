import AppKit

/// Source lines and heading indices are separate. The heading of the
/// section being read can be above the first visible line.
struct ChapterPage {
    let lines: ClosedRange<Int>
    let titles: Range<Int>
    let atEnd: Bool
}

/// The footer is a shortcut to the complete outline even when the sidebar is
/// closed. One entry per heading index keeps identical titles distinguishable.
@MainActor final class ChapterButton: InkButton {
    private(set) var current: Int?
    var measuredWidth: CGFloat {
        let font = self.font ?? .systemFont(ofSize: 12)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width) + 48
    }
    func display(index: Int?, title text: String) {
        guard current != index || title != text else { return }
        current = index
        title = text
        toolTip = text + " · 前往章节  ⌥⌘J"
        setAccessibilityLabel("前往章节，" + text)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let owner = window?.windowController as? Workspace else { return }
        drawFeedback()
        let p = owner.palette
        let color = hovering ? p.accent : p.detail
        func icon(_ name: String, x: CGFloat, size: CGFloat) {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(.init(paletteColors: [color]))
            guard let image = symbol(name, "").withSymbolConfiguration(config) else { return }
            image.draw(
                in: NSRect(
                    x: x, y: round(bounds.midY - image.size.height / 2),
                    width: image.size.width, height: image.size.height))
        }
        icon("bookmark", x: 7, size: 10)
        let label = NSRect(x: 24, y: 0, width: max(0, bounds.width - 44), height: bounds.height)
        let text = ChromeText.draw(
            title, in: label, font: font ?? .systemFont(ofSize: 12), color: color, alignment: .left, kern: 0.15)
        icon("chevron.up", x: min(text.maxX + 7, bounds.maxX - 14), size: 8)
    }
}

extension Workspace {
    func chapterIndex(at line: Int) -> Int? {
        var lo = 0
        var hi = headings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[mid].line <= line { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }
    func updateChapter(at line: Int) {
        let index = chapterIndex(at: line)
        let title = index.map { headings[$0].title } ?? "前往章节"
        if chapter.current != index || chapter.title != title {
            chapter.display(index: index, title: title)
            chapterStrip.needsDisplay = true
            arrangeStatus()
        }
        if !sidebar.isHidden { selectHeading(at: line) }
    }

    func chapterMenu() -> NSMenu {
        let menu = NSMenu(title: "前往章节")
        for (index, heading) in headings.enumerated() {
            let item = menu.command(
                String(heading.title.prefix(42)) + (heading.title.count > 42 ? "…" : ""),
                #selector(chooseChapter(_:)), target: self, tag: index)
            item.indentationLevel = outline.depth(at: index)
            item.state = index == chapter.current ? .on : .off
            item.toolTip = "\(heading.title) · 第 \(heading.line + 1) 行"
            item.representedObject = contentRevision
        }
        return menu
    }
    @objc func showChapters() {
        guard !headings.isEmpty, !writer.hasMarkedText() else { return }
        quickInsert.dismiss()
        // Long outlines already have a searchable, virtualized list.
        if headings.count > 80 {
            if sidebar.isHidden {
                priorOutlineQuery = outlineSearch.stringValue
                outlineSearch.stringValue = ""
                showOutline(true)
                reloadOutline()
            }
            outlineSearch.focus()
            return
        }
        let origin =
            chapter.isHidden
            ? NSPoint(x: leftInset + 16, y: background.bounds.height - 6)
            : NSPoint(x: chapter.frame.minX, y: chapter.frame.maxY)
        chapterMenu().popUp(positioning: nil, at: origin, in: background)
    }
    @objc func chooseChapter(_ sender: NSMenuItem) {
        let index = sender.tag
        guard headings.indices.contains(index), sender.representedObject as? UInt64 == contentRevision,
            !writer.hasMarkedText()
        else { return }
        tableEditor.finish()
        jump(headings[index].line)
    }
    func endChapterSearch() {
        guard priorOutlineQuery != nil else { return }
        window?.makeFirstResponder(editing ? writer : preview.web)
        showOutline(false)
    }
}

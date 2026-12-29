import AppKit
import WebKit

/// One search strip per document. The preview searches rendered text via
/// WebKit. Only explicit replacement switches a read-only preview to editing.
@MainActor final class DocumentSearch: NSView {
    unowned let owner: Workspace
    let query = SearchField("在文稿中查找")
    let replacement = SearchField("替换为", icon: "arrow.triangle.2.circlepath")
    let previous = InkButton(), next = InkButton(), expand = InkButton(), close = InkButton(),
        sensitivity = StatusItem()
    let replaceOne = StatusItem(), replaceAll = StatusItem()
    private(set) var results = [NSRange]()
    private(set) var index: Int?
    private(set) var message = ""
    private(set) var expanded = false
    private(set) var matchCase = false
    private var job: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var generation = 0
    private var applying = false
    var visible: Bool { superview != nil }
    var barHeight: CGFloat { visible ? (expanded ? 94 : 55) : 0 }
    override var isFlipped: Bool { true }

    init(_ w: Workspace) {
        owner = w
        super.init(frame: .zero)
        addSubview(query)
        addSubview(replacement)
        for field in [query, replacement] {
            field.onCancel = { [weak self] in self?.dismiss() }
            field.onFocus = { [weak self] in self?.needsDisplay = true }
        }
        query.onChange = { [weak self] in self?.scan() }
        query.onSubmit = { [weak self] backwards in self?.step(backwards) }
        replacement.onSubmit = { [weak self] _ in self?.replace(all: false) }
        query.input.nextKeyView = replacement.input
        replacement.input.nextKeyView = query.input
        for (button, icon, label, action) in [
            (expand, "chevron.right", "展开替换", #selector(toggleReplacement)),
            (sensitivity, "", "区分大小写", #selector(toggleCase)),
            (previous, "chevron.up", "上一处  ⇧⌘G", #selector(backward)),
            (next, "chevron.down", "下一处  ⌘G", #selector(forward)),
            (close, "xmark", "收起查找  Esc", #selector(closeBar)),
            (replaceOne, "", "替换", #selector(replaceHere)),
            (replaceAll, "", "全部替换", #selector(replaceEverywhere)),
        ] {
            button.title = icon.isEmpty ? label : ""
            button.isBordered = false
            button.refusesFirstResponder = true
            button.target = self
            button.action = action
            button.toolTip = label
            button.setAccessibilityLabel(label)
            if !icon.isEmpty {
                button.imagePosition = .imageOnly
                button.image = symbol(icon, label).withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            } else {
                button.font = .systemFont(ofSize: 12, weight: .medium)
            }
            addSubview(button)
        }
        sensitivity.title = "Aa"
    }
    required init?(coder: NSCoder) { fatalError() }

    func position(_ rect: NSRect) {
        guard visible else { return }
        let width = min(462, rect.width - 24)
        frame = NSRect(x: round(rect.midX - width / 2), y: rect.maxY - barHeight, width: width, height: barHeight)
        expand.frame = NSRect(x: 4, y: 14, width: 26, height: 28)
        query.frame = NSRect(x: 30, y: 12, width: max(78, width - 212), height: 32)
        sensitivity.frame = NSRect(x: width - 118, y: 14, width: 29, height: 28)
        previous.frame = NSRect(x: width - 85, y: 14, width: 24, height: 28)
        next.frame = NSRect(x: width - 61, y: 14, width: 24, height: 28)
        close.frame = NSRect(x: width - 33, y: 14, width: 27, height: 28)
        replacement.frame = NSRect(x: 30, y: 50, width: width - 177, height: 32)
        replaceOne.frame = NSRect(x: width - 135, y: 51, width: 49, height: 29)
        replaceAll.frame = NSRect(x: width - 82, y: 51, width: 74, height: 29)
        refresh()
    }
    private func refresh() {
        let palette = owner.palette
        for button in [previous, next, expand, close, sensitivity] { button.contentTintColor = palette.detail }
        sensitivity.contentTintColor = matchCase ? palette.accent : palette.detail
        sensitivity.setAccessibilityValue(matchCase)
        let label = expanded ? "收起替换" : "展开替换"
        expand.image = symbol(expanded ? "chevron.down" : "chevron.right", label).withSymbolConfiguration(
            .init(pointSize: 11, weight: .medium))
        expand.toolTip = label
        expand.setAccessibilityLabel(label)
        replacement.isHidden = !expanded
        for button in [replaceOne, replaceAll] {
            button.isHidden = !expanded
            button.isEnabled = owner.editing && !results.isEmpty && revision == owner.contentRevision
            button.contentTintColor = button.isEnabled ? palette.accent : .tertiaryLabelColor
        }
        for button in [previous, next] {
            button.isEnabled = !query.stringValue.isEmpty && (!owner.editing || !results.isEmpty)
        }
        if owner.editing {
            message =
                query.stringValue.isEmpty
                ? "" : results.isEmpty ? "未找到" : index.map { "\($0+1) / \(results.count)" } ?? "\(results.count) 处"
        }
        query.input.setAccessibilityHelp(message)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let palette = owner.palette
        let radius = palette.theme.radius.field + 3
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 8.5), xRadius: radius, yRadius: radius)
        palette.preview.setFill()
        box.fill()
        palette.accent.withAlphaComponent(palette.dark ? 0.065 : 0.032).setFill()
        box.fill()
        let active = query.hasFocus || replacement.hasFocus
        (active ? palette.accent.withAlphaComponent(0.64) : palette.hairline).setStroke()
        box.stroke()
        if matchCase {
            palette.accent.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: sensitivity.frame.insetBy(dx: 0, dy: 3), xRadius: 6, yRadius: 6).fill()
        }
        if expanded {
            palette.detail.withAlphaComponent(0.18).setFill()
            NSRect(x: 31, y: 46, width: bounds.width - 46, height: 1).fill()
        }
        ChromeText.draw(
            message, in: NSRect(x: bounds.width - 181, y: 14, width: 60, height: 28),
            font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular), color: palette.detail)
    }
    func show(replace: Bool) {
        if owner.writer.hasMarkedText() { owner.writer.unmarkText() }
        owner.tableEditor.finish()
        owner.quickInsert.dismiss()
        owner.codeTools.hide()
        if replace && !owner.editing { owner.setMode(1) }
        let first = !visible
        if first {
            owner.background.addSubview(self)
            if owner.editing {
                let range = owner.writer.selectedRange()
                if range.length > 0 && range.length < 180 && NSMaxRange(range) <= owner.lines.length {
                    let chosen = (owner.writer.string as NSString).substring(with: range)
                    if !chosen.contains("\n") { query.stringValue = chosen }
                }
            }
        }
        expanded = replace
        owner.layout()
        if expanded && !query.stringValue.isEmpty && !first { replacement.focus() } else { query.focus() }
        scan()
    }
    func dismiss(focus: Bool = true) {
        guard visible else { return }
        job?.cancel()
        generation += 1
        results = []
        index = nil
        if !owner.editing { owner.preview.web.find("") { _ in } }
        if focus { owner.window?.makeFirstResponder(owner.editing ? owner.writer : owner.preview.web) }
        removeFromSuperview()
        owner.writer.setNeedsDisplay(owner.writer.visibleRect)
        owner.layout()
    }
    @objc func toggleReplacement() { show(replace: !expanded) }
    @objc func toggleCase() {
        matchCase.toggle()
        scan()
    }
    @objc func closeBar() { dismiss() }
    @objc func backward() { step(true) }
    @objc func forward() { step(false) }
    @objc func replaceHere() { replace(all: false) }
    @objc func replaceEverywhere() { replace(all: true) }

    private func findPreview(backwards: Bool) {
        let generation = self.generation
        let config = WKFindConfiguration()
        config.wraps = true
        config.backwards = backwards
        config.caseSensitive = matchCase
        let needle = query.stringValue
        owner.preview.web.find(needle, configuration: config) { [weak self] result in
            guard let self, self.visible, self.generation == generation else { return }
            self.message = result.matchFound || needle.isEmpty ? "" : "未找到"
            self.refresh()
        }
    }

    func step(_ backwards: Bool) {
        if !visible {
            let prior = owner.writer.selectedRange()
            show(replace: false)
            if !results.isEmpty {
                if backwards {
                    select(results.lastIndex { $0.location < prior.location } ?? results.count - 1)
                } else if let index, results[index] == prior {
                    select((index + 1) % results.count)
                }
            }
            return
        }
        if !owner.editing {
            generation += 1
            findPreview(backwards: backwards)
            return
        }
        guard revision == owner.contentRevision, !results.isEmpty else { return }
        let range = owner.writer.selectedRange()
        if let index, results[index] == range {
            select((index + (backwards ? -1 : 1) + results.count) % results.count)
        } else {
            select(
                backwards
                    ? (results.lastIndex { $0.location < range.location } ?? results.count - 1)
                    : (results.firstIndex { $0.location >= NSMaxRange(range) } ?? 0))
        }
    }
    private func select(_ i: Int) {
        guard results.indices.contains(i), revision == owner.contentRevision else { return }
        let writer = owner.writer
        index = i
        writer.setSelectedRange(results[i])
        writer.scrollRangeToVisible(results[i])
        writer.setNeedsDisplay(writer.visibleRect)
        refresh()
    }

    /// All offsets are UTF-16. Carry the length provided by Foundation so
    /// canonically equivalent diacritics and surrogate pairs replace exactly.
    nonisolated static func ranges(in text: String, for query: String, sensitive: Bool) -> [NSRange] {
        let source = text as NSString
        guard !query.isEmpty, source.length > 0 else { return [] }
        var cursor = 0
        var found = [NSRange]()
        let options: NSString.CompareOptions = sensitive ? [] : .caseInsensitive
        while cursor < source.length && !Task.isCancelled {
            let hit = source.range(
                of: query, options: options, range: NSRange(location: cursor, length: source.length - cursor))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            cursor = NSMaxRange(hit)
            let expanded = source.rangeOfComposedCharacterSequences(for: hit)
            if expanded == hit { found.append(hit) }
        }
        return found
    }

    func documentChanged() {
        if visible && !applying && !owner.writer.hasMarkedText() { scan(selectFirst: false) }
    }
    func scan(selectFirst: Bool = true) {
        job?.cancel()
        generation += 1
        let ticket = generation
        let needle = query.stringValue
        results = []
        index = nil
        message = ""
        revision = owner.contentRevision
        refresh()
        if !owner.editing {
            findPreview(backwards: false)
            return
        }
        owner.writer.setNeedsDisplay(owner.writer.visibleRect)
        guard !needle.isEmpty else { return }
        let source = owner.writer.string
        let sensitive = matchCase
        let start = owner.writer.selectedRange().location
        func finish(_ ranges: [NSRange]) {
            guard visible, owner.contentRevision == revision, generation == ticket else { return }
            results = ranges
            if selectFirst && !ranges.isEmpty {
                select(ranges.firstIndex { $0.location >= start } ?? 0)
            } else {
                refresh()
                owner.writer.setNeedsDisplay(owner.writer.visibleRect)
            }
        }
        if owner.lines.length < 80000 {
            finish(Self.ranges(in: source, for: needle, sensitive: sensitive))
        } else {
            message = "查找中…"
            job = Task {
                try? await Task.sleep(nanoseconds: 65_000_000)
                guard !Task.isCancelled else { return }
                let task = Task.detached(priority: .userInitiated) {
                    Self.ranges(in: source, for: needle, sensitive: sensitive)
                }
                let matches = await withTaskCancellationHandler {
                    await task.value
                } onCancel: {
                    task.cancel()
                }
                if !Task.isCancelled { finish(matches) }
            }
        }
    }

    func replace(all: Bool) {
        let writer = owner.writer
        guard visible, expanded, owner.editing, !writer.hasMarkedText(), !results.isEmpty,
            revision == owner.contentRevision, !query.stringValue.isEmpty
        else { return }
        let next = replacement.stringValue
        let source = writer.string as NSString
        let change: Change
        if all {
            var value = ""
            var cursor = 0
            for hit in results {
                value += source.substring(with: NSRange(location: cursor, length: hit.location - cursor))
                value += next
                cursor = NSMaxRange(hit)
            }
            value += source.substring(from: cursor)
            guard !value.utf8.elementsEqual(writer.string.utf8) else { return }
            change = Change(
                NSRange(location: 0, length: source.length), value, results[0].location + next.utf16.count)
        } else {
            guard let index, results[index] == writer.selectedRange() else {
                step(false)
                return
            }
            if source.substring(with: results[index]).utf8.elementsEqual(next.utf8) {
                step(false)
                return
            }
            change = Change(results[index], next)
        }
        let count = results.count
        applying = true
        let didApply = writer.replace(change)
        applying = false
        guard didApply else { return }
        owner.doc?.undoManager?.setActionName(all ? "全部替换" : "替换")
        if all { owner.announce("已替换 \(count) 处") }
        scan(selectFirst: !all)
    }

    /// Drawing the visible matches leaves syntax highlighting and the stored
    /// attributes untouched. A lower bound avoids walking a long match list.
    func drawMatches(_ dirty: NSRect) {
        let writer = owner.writer
        guard visible, !results.isEmpty, owner.contentRevision == revision, !writer.hasMarkedText(),
            let layout = writer.layoutManager, let container = writer.textContainer
        else { return }
        let origin = writer.textContainerOrigin
        let rect = dirty.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var lo = 0
        var hi = results.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if NSMaxRange(results[mid]) <= range.location { lo = mid + 1 } else { hi = mid }
        }
        let none = NSRange(location: NSNotFound, length: 0)
        for i in lo..<results.count {
            let hit = results[i]
            if hit.location >= NSMaxRange(range) { break }
            let span = layout.glyphRange(forCharacterRange: hit, actualCharacterRange: nil)
            owner.palette.accent.withAlphaComponent(i == index ? 0.24 : 0.115).setFill()
            layout.enumerateEnclosingRects(forGlyphRange: span, withinSelectedGlyphRange: none, in: container) {
                box, _ in
                let local = box.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -0.5, dy: 1)
                NSBezierPath(roundedRect: local, xRadius: 3, yRadius: 3).fill()
            }
        }
    }
}

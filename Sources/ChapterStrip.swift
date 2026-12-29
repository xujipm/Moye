import AppKit

/// A bookmark at the left of the text column. It never participates in layout.
/// The permanent outline takes its place when expanded.
@MainActor final class ChapterStrip: NSView {
    private weak var owner: Workspace?
    private(set) var panel: ChapterPeek?
    private var entering: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var following: Task<Void, Never>?
    private(set) var levels = MusicSpectrum.Levels.zero
    private var rows = 0
    private var enabled = false
    private var inside = false
    private var mode = -1
    private var overBubble = false
    private var hovered: Int?
    private var first: Int?
    private var revision: UInt64 = 0
    private var wheel: CGFloat = 0
    private var measurePress: (point: NSPoint, index: Int)?
    private var bookmarks = ChapterBookmarks()
    private var reactive = false
    private var pitch: CGFloat = 10
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    var canOpen: Bool {
        guard enabled, !isHidden, let w = owner, w.loaded, w.sidebar.isHidden, !w.headings.isEmpty,
            !w.needsPreview, !w.preview.rendering, w.versions == nil, w.viewer == nil, !w.quickInsert.active,
            !w.tableEditor.active,
            w.window?.attachedSheet == nil, !w.writer.hasMarkedText(),
            (w.window?.firstResponder as? NSTextView)?.hasMarkedText() != true
        else { return false }
        return true
    }

    func install(in workspace: Workspace) {
        owner = workspace
        isHidden = true
        wantsLayer = true
        workspace.background.addSubview(self)
        setAccessibilityRole(.button)
        setAccessibilityLabel("临时目录")
        setAccessibilityHelp("移到短线上浏览前后章节，点击标题跳转。也可按 ⌥⌘J 前往章节。")
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
                owner: self, userInfo: nil))
    }

    func loadBookmarks(for key: String?, carrying: Bool = false) {
        bookmarks.load(key, carrying: carrying)
        needsDisplay = true
    }

    func headingsChanged() {
        // WebKit may deliver the visible page before its matching outline.
        // Retain that measurement and clamp it to the new heading count.
        endHover()
        bookmarks.headingsChanged()
    }

    func isSaved(_ index: Int) -> Bool {
        guard let w = owner else { return false }
        return bookmarks.contains(index, in: w)
    }

    // Leave space for context above and below the active row, including
    // at the ends of the rail on a short window.
    static func capacity(_ height: CGFloat) -> Int {
        min(52, max(10, Int(min(height * 0.58, height - 166) / 10) + 1))
    }

    func arrange() {
        guard let w = owner else { return }
        let collapsed = w.sidebar.isHidden
        let music = collapsed && MusicPulse.enabled
        let hover = collapsed && Prefs.hoverOutline && !w.headings.isEmpty
        let viewport = w.mode == 2 ? w.preview.web.frame : w.scroll.frame
        // Only real headings are targets. A short manuscript gets more
        // breathing room; a tall window can show more than 24 headings.
        let count = hover ? min(w.headings.count, Self.capacity(viewport.height)) : MusicSpectrum.count
        let pitch: CGFloat
        switch count {
        case 1: pitch = music ? 54 : 26
        case 2...3: pitch = music ? 30 : 21
        case 4...7: pitch = 18
        case 8...12: pitch = 14
        default: pitch = 10
        }
        let margin = w.mode == 2 ? 26 : w.writer.textContainerInset.width
        let width = min(51, max(18, margin - 2))
        let height = min(max(38, CGFloat(count) * pitch + 8), viewport.height)
        let box = NSRect(
            x: 0,
            y: round(viewport.midY - height / 2), width: width, height: height)
        let hidden = (!hover && !music) || height < 32 || !w.loaded
        if mode != w.mode {
            reset()
        } else if !hover || box != frame || hover != enabled || count != rows || hidden {
            endHover()
        }
        mode = w.mode
        enabled = hover
        rows = count
        self.pitch = pitch
        reactive = music
        if !music { levels = .zero }
        if box != frame { frame = box }
        if isHidden != hidden { isHidden = hidden }
        setAccessibilityElement(hover && !hidden)
        viewportChanged()
        needsDisplay = true
    }

    // The permanent outline and the collapsed index share one reading
    // position. Never change the text selection to reflect scrolling.
    private enum Source { case selection, editor, preview }
    private var source = Source.selection
    private var editorTop: CGFloat?
    private(set) var readingLine: Int?
    private var measuredTitles = 0..<0
    var titlesOnPage: Range<Int> { measuredTitles.clamped(to: 0..<(owner?.headings.count ?? 0)) }
    var current: Int? { owner?.chapter.current }

    func useSelection() {
        source = .selection
        readingLine = nil
        editorTop = owner?.scroll.contentView.bounds.minY
        viewportChanged()
    }

    func viewportChanged(scrolled: Bool = false) {
        guard let w = owner, w.loaded, w.editing else { return }
        let top = w.scroll.contentView.bounds.minY
        if scrolled, let prior = editorTop, top != prior { source = .editor }
        editorTop = top
        guard source != .preview, following == nil, !w.headings.isEmpty else { return }
        following = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
            self?.following = nil
            self?.followViewport()
        }
    }

    func previewChanged(_ page: ChapterPage, scrolled: Bool) {
        guard let w = owner, scrolled || w.mode == 2 || source == .preview else { return }
        if scrolled {
            source = .preview
            following?.cancel()
            following = nil
        }
        displayPage(page, follow: source == .preview, in: w)
    }

    private func displayPage(_ page: ChapterPage, follow: Bool, in w: Workspace) {
        let changed = measuredTitles != page.titles
        measuredTitles = page.titles
        w.setReadingLines(page.lines)
        if follow {
            // The last heading often cannot reach the top of the viewport.
            let line = page.atEnd ? page.lines.upperBound : page.lines.lowerBound
            if readingLine != line {
                readingLine = line
                w.updateChapter(at: line)
            }
        }
        if changed { needsDisplay = true }
        // Actual page movement may carry the reading range outside a long
        // index. Do not remap targets during a click or a burst of clicks.
        if follow, let first, hovered != nil, measurePress == nil {
            let next = pageStart
            if next != first {
                self.first = next
                if panel != nil { present() }
                needsDisplay = true
            }
        }
    }

    private func followViewport() {
        guard let w = owner, w.loaded, w.editing, source != .preview, !w.headings.isEmpty,
            !w.writer.hasMarkedText(), !w.needsPreview
        else { return }
        let viewport = w.writer.visibleRect
        guard let range = w.writer.laidOutCharacters(in: viewport.insetBy(dx: 0, dy: 4)) else { return }
        let firstLine = w.lines.index(at: range.location)
        let lastLine = w.lines.index(at: NSMaxRange(range) - 1)
        let lo = (w.chapterIndex(at: firstLine - 1) ?? -1) + 1
        let hi = (w.chapterIndex(at: lastLine) ?? -1) + 1
        let caret = w.writer.selectedRange().location
        let offPage = caret < range.location || caret > NSMaxRange(range)
        let atEnd = viewport.minY > 0 && viewport.maxY >= w.writer.bounds.maxY - 1
        let page = ChapterPage(lines: firstLine...lastLine, titles: lo..<max(lo, hi), atEnd: atEnd)
        displayPage(page, follow: source == .editor || (offPage && hovered == nil), in: w)
    }

    func setSpectrum(_ values: MusicSpectrum.Levels) {
        guard reactive, values != levels else { return }
        levels = values
        if !isHidden { needsDisplay = true }
    }

    struct Mark {
        let rect: CGRect
        let current: Bool
        let onPage: Bool
        let intensity: CGFloat
        let saved: Bool
        let focused: Bool
    }

    // Hold targets steady through jumps, music and changes to title widths.
    var startIndex: Int { first ?? pageStart }
    private var pageStart: Int {
        guard let w = owner, enabled else { return 0 }
        let count = w.headings.count
        let limit = max(0, count - rows)
        guard limit > 0 else { return 0 }
        // In a long document the dark group travels from the first to the
        // last stroke. Keep all on-screen titles together where possible.
        let seen = titlesOnPage
        let pivot = seen.isEmpty ? (current ?? 0) : seen.lowerBound + seen.count / 2
        let offset = Int((Double(pivot) * Double(limit) / Double(max(1, count - 1))).rounded())
        let lo = max(0, seen.upperBound - rows)
        let hi = min(limit, seen.lowerBound)
        if !seen.isEmpty && lo <= hi { return min(hi, max(lo, offset)) }
        return min(limit, max(0, offset))
    }
    private var step: CGFloat { min(pitch, (bounds.height - 8) / CGFloat(max(rows - 1, 1))) }
    private var top: CGFloat { bounds.midY - CGFloat(rows - 1) * step * 0.5 }
    private func center(_ row: Int) -> CGFloat { round(top + CGFloat(row) * step) }
    func row(at y: CGFloat) -> Int {
        min(rows - 1, max(0, Int(((y - top) / step).rounded())))
    }

    /// Merge bands for sparse outlines, interpolate on taller rails. Adjacent
    /// rows never need to fight over the same pointer hit box.
    private func strength(_ i: Int, of count: Int) -> CGFloat {
        guard reactive else { return 0 }
        let n = MusicSpectrum.count
        if count <= n {
            let a = i * n / count
            let b = (i + 1) * n / count
            var peak: Float = 0
            var sum: Float = 0
            for k in a..<b {
                peak = max(peak, levels[k])
                sum += levels[k]
            }
            // With only one or two headings, a single dominant bass note
            // should not pin every real dash to the same width.
            return CGFloat(peak * 0.72 + sum / Float(b - a) * 0.28)
        }
        let u = Float(i * (n - 1)) / Float(count - 1)
        let k = min(n - 2, Int(u))
        return CGFloat(levels[k] + (levels[k + 1] - levels[k]) * (u - Float(k)))
    }

    private var inset: CGFloat { max(4, min(12, round(bounds.width * 0.18))) }
    private var reach: CGFloat { max(6, bounds.width - inset - 2) }
    func marks() -> [Mark] {
        guard let w = owner, rows > 0, !isHidden else { return [] }
        let heads = w.headings.count
        let first = startIndex
        let seen = titlesOnPage
        let index = heads > 0 ? self.current : nil
        func mapped(_ i: Int) -> Int {
            enabled ? i - first : min(rows - 1, (2 * i + 1) * rows / max(1, 2 * heads))
        }
        let activeRow = index.map(mapped)
        let hover = panel.map { $0.focus - first } ?? hovered
        let left = inset
        // Keep a sliver of paper between the longest dash and the card.
        // The transparent part of the strip remains a continuous hit target.
        let space = hover == nil ? reach : reach - min(6, round(bounds.width * 0.14))
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        var visible = IndexSet()
        if !seen.isEmpty {
            if enabled {
                let slice = seen.clamped(to: first..<(first + rows))
                if !slice.isEmpty {
                    visible.insert(integersIn: (slice.lowerBound - first)..<(slice.upperBound - first))
                }
            } else if heads > rows {
                visible.insert(integersIn: mapped(seen.lowerBound)...mapped(seen.upperBound - 1))
            } else {
                for i in seen { visible.insert(mapped(i)) }
            }
        }
        var result = [Mark]()
        result.reserveCapacity(rows)
        for i in 0..<rows {
            let active = activeRow == i
            let onPage = visible.contains(i)
            let saved = enabled && isSaved(first + i)
            let pos = enabled ? first + i : min(heads - 1, i * heads / rows)
            let depth = pos >= 0 ? w.outline.depth(at: pos) : 2
            let level = strength(i, of: rows)
            let distance = hover.map { abs(i - $0) } ?? Int.max
            let focused = distance == 0
            let quiet = min(space * 0.40, max(4, min(8, space * 0.25) - CGFloat(depth) * 1.25))
            let base = min(space, quiet + (active ? 2 : onPage ? 1 : 0))
            let proximity: CGFloat = distance == 1 ? 0.55 : distance == 2 ? 0.22 : 0
            let gain = hover == nil ? level : max(proximity, level * 0.66)
            let width = focused ? space : min(space, base + (space - base) * gain)
            // Sound changes length. Darkness stays reserved for actual page
            // coverage, so a loud offscreen title cannot look selected.
            let ink: CGFloat = focused ? 1 : onPage ? 0.83 : active && seen.isEmpty ? 0.74 : 0.26 + gain * 0.17
            let h: CGFloat = contrast && (onPage || focused) ? 3 : 2
            let rect = NSRect(x: left, y: center(i) - h / 2, width: round(width * 2) / 2, height: h)
            result.append(
                Mark(
                    rect: rect, current: active, onPage: onPage,
                    intensity: contrast ? 1 : ink, saved: saved, focused: focused))
        }
        return result
    }

    // These hairlines belong to their nearest heading, never additional
    // chapters. They appear only with sound and have no separate hit area.
    func overtones() -> [CGRect] {
        guard reactive, enabled, rows > 0, rows <= 7, levels != .zero, !isHidden else { return [] }
        let radius = rows == 1 ? 4 : rows <= 3 ? 2 : 1
        let unit = 2 * radius + 1
        var result: [CGRect] = []
        let left = inset
        let span = reach
        for row in 0..<rows {
            for offset in -radius...radius where offset != 0 {
                let gain = strength(row * unit + radius + offset, of: unit * rows)
                guard gain > 0.055 else { continue }
                let y = center(row) + CGFloat(offset) * step / CGFloat(unit)
                let width = min(span, (1 + 0.79 * span) * gain)
                if width >= 1 { result.append(CGRect(x: left, y: round(y) - 0.5, width: width, height: 1)) }
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let w = owner, w.sidebar.isHidden else { return }
        let p = w.palette
        p.detail.withAlphaComponent(0.30).setFill()
        for line in overtones() { NSBezierPath(roundedRect: line, xRadius: 0.45, yRadius: 0.45).fill() }
        for mark in marks() {
            let dark = mark.focused || mark.onPage || (mark.current && titlesOnPage.isEmpty)
            let tint = dark ? p.title : p.detail
            tint.withAlphaComponent(mark.intensity).setFill()
            NSBezierPath(roundedRect: mark.rect, xRadius: 0.4, yRadius: 0.4).fill()
            if mark.saved {
                p.bookmark.setFill()
                NSBezierPath(
                    ovalIn: NSRect(x: mark.rect.minX - 3.75, y: mark.rect.midY - 1.25, width: 2.5, height: 2.5)
                ).fill()
            } else if mark.current && !mark.focused && !mark.onPage && titlesOnPage.isEmpty {
                p.bookmark.setFill()
                NSRect(x: mark.rect.minX, y: mark.rect.minY, width: 2, height: 2).fill()
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard canOpen, let w = owner, frame.contains(point) else { return nil }
        // At full reading width the existing drag handle can overlap the
        // drawing. Leave its entire hit area intact.
        if w.mode == 3 && w.instantLeft.frame.contains(point) { return nil }
        // ReadingWidth.js always leaves the outermost 7 pt clear. Its
        // wider tracking zone still sees a hover, but WebKit owns the drag.
        if w.mode == 2 && point.x >= 7 { return nil }
        return self
    }

    override func cursorUpdate(with event: NSEvent) {
        guard canOpen, let parent = superview, hitTest(parent.convert(event.locationInWindow, from: nil)) != nil
        else {
            super.cursorUpdate(with: event)
            return
        }
        InkCursor.action.set()
    }

    private func hold() {
        leaving?.cancel()
        leaving = nil
    }

    private func depart() {
        guard !inside, !overBubble else { return }
        entering?.cancel()
        entering = nil
        guard panel != nil else {
            dismiss()
            return
        }
        guard leaving == nil else { return }
        leaving = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 170_000_000) } catch { return }
            self?.dismiss()
        }
    }

    func overTitle(_ over: Bool) {
        overBubble = over
        if over { hold() } else { depart() }
    }

    override func mouseEntered(with event: NSEvent) {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        arrive(at: row(at: convert(event.locationInWindow, from: nil).y))
    }

    override func mouseMoved(with event: NSEvent) {
        // AppKit delivers drags separately. A delivered move is authoritative,
        // even if a new click is already queued when we handle it.
        let point = convert(event.locationInWindow, from: nil)
        // Allow slight diagonal drift toward the card, but never absorb the
        // centre of an adjacent dash, regardless of speed or row spacing.
        if panel != nil, let hovered, point.x >= bounds.maxX - 6,
            abs(point.y - center(hovered)) < step * 0.7, event.deltaX > abs(event.deltaY)
        {
            arrive(at: hovered)
        } else {
            arrive(at: row(at: point.y))
        }
    }

    func arrive(at row: Int) {
        guard canOpen, (0..<rows).contains(row) else { return }
        hold()
        if first == nil {
            followViewport()
            first = startIndex
            revision = owner?.contentRevision ?? 0
        }
        inside = true
        if hovered == row, let panel, panel.focus != panel.index, let w = owner {
            panel.emphasize(panel.index, in: w)
        }
        guard hovered != row else { return }
        hovered = row
        needsDisplay = true
        if panel != nil {
            present()
            return
        }
        guard entering == nil else { return }
        entering = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 105_000_000) } catch { return }
            self?.entering = nil
            guard self?.inside == true else { return }
            self?.present()
        }
    }

    override func mouseExited(with event: NSEvent) { leaveStrip() }
    func leaveStrip() {
        inside = false
        depart()
    }

    private func present() {
        guard canOpen, let w = owner, let row = hovered, revision == w.contentRevision,
            w.headings.indices.contains(startIndex + row)
        else {
            dismiss()
            return
        }
        let index = startIndex + row
        let position = NSPoint(x: frame.maxX - 1, y: convert(NSPoint(x: 0, y: center(row)), to: w.background).y)
        let tip = panel ?? ChapterPeek(strip: self)
        tip.show(index, in: w, at: position)
        if panel == nil {
            panel = tip
            w.background.addSubview(tip, positioned: .above, relativeTo: nil)
            InkMotion.fadeIn(tip, duration: 0.10)
        }
    }

    func toggleBookmark(at index: Int) {
        guard let w = owner, canOpen, revision == w.contentRevision, panel?.focus == index else { return }
        bookmarks.toggle(index, in: w)
        panel?.emphasize(index, in: w)
        needsDisplay = true
    }

    func jump(to index: Int) {
        guard let w = owner, canOpen, w.headings.indices.contains(index), let hovered,
            revision == w.contentRevision,
            index == startIndex + hovered || panel?.visibleRows.contains(where: { $0.tag == index }) == true
        else {
            dismiss()
            return
        }
        // Keep the same index under the pointer through the scroll. The next
        // dash works immediately, even if the pointer never left the strip.
        let line = w.headings[index].line
        if panel == nil && inside {
            entering?.cancel()
            entering = nil
            present()
        }
        w.jump(line)
        if w.mode == 2 { w.window?.makeFirstResponder(w.preview.web) }
    }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil).y)
        arrive(at: row)
        jump(to: startIndex + row)
    }
    override func accessibilityPerformPress() -> Bool {
        guard canOpen else { return false }
        owner?.showChapters()
        return true
    }

    @discardableResult func shift(by amount: Int) -> Bool {
        guard let w = owner, canOpen, hovered != nil, w.headings.count > rows else { return false }
        let next = min(w.headings.count - rows, max(0, startIndex + amount))
        if next != startIndex {
            first = next
            present()
            needsDisplay = true
        }
        return true
    }

    private func scrollChapters(_ event: NSEvent) -> Bool {
        guard hovered != nil, canOpen, let w = owner, w.headings.count > rows else { return false }
        let stride = event.modifierFlags.contains(.option) ? max(1, rows - 2) : 1
        if event.hasPreciseScrollingDeltas {
            wheel -= event.scrollingDeltaY / pitch
            let n = Int(wheel)
            wheel -= CGFloat(n)
            return shift(by: n * stride)
        }
        return shift(by: event.scrollingDeltaY > 0 ? -stride : event.scrollingDeltaY < 0 ? stride : 0)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let w = owner, !scrollChapters(event) else { return }
        if w.mode == 2 { w.preview.web.scrollWheel(with: event) } else { w.scroll.scrollWheel(with: event) }
    }

    @discardableResult func dismiss() -> Bool {
        hold()
        entering?.cancel()
        entering = nil
        hovered = nil
        overBubble = false
        first = nil
        measurePress = nil
        wheel = 0
        let shown = panel != nil
        panel?.removeFromSuperview()
        panel = nil
        needsDisplay = true
        return shown
    }

    func reset() {
        following?.cancel()
        following = nil
        source = .selection
        editorTop = nil
        readingLine = nil
        measuredTitles = 0..<0
        owner?.setReadingLines(nil)
        endHover()
    }

    func endHover() {
        inside = false
        dismiss()
    }

    func handle(_ event: NSEvent) -> Bool {
        guard panel != nil || entering != nil else { return false }
        // At full reading width the edge belongs to a resize handle. Let
        // the original view receive the entire gesture; only a stationary
        // click on a revealed dash is also a chapter selection.
        if let press = measurePress, event.type == .leftMouseDragged || event.type == .leftMouseUp {
            let point = event.locationInWindow
            if abs(press.point.x - point.x) >= 3 || abs(press.point.y - point.y) >= 3 {
                dismiss()
            } else if event.type == .leftMouseUp {
                measurePress = nil
                jump(to: press.index)
            }
            return false
        }
        switch event.type {
        case .keyDown:
            let consumed = event.keyCode == 53 && panel != nil
            dismiss()
            return consumed
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            let point = superview?.convert(event.locationInWindow, from: nil) ?? .zero
            let overTip = panel?.bubble.contains(point) == true
            if event.type == .scrollWheel, frame.contains(point) || overTip {
                if overTip {
                    scrollWheel(with: event)
                    return true
                }
                if scrollChapters(event) { return true }
            }
            if !overTip && hitTest(point) == nil {
                if event.type == .leftMouseDown, event.clickCount == 1, frame.contains(point),
                    panel != nil, canOpen, !event.modifierFlags.contains(.control)
                {
                    let row = row(at: convert(event.locationInWindow, from: nil).y)
                    arrive(at: row)
                    measurePress = (event.locationInWindow, startIndex + row)
                } else {
                    dismiss()
                }
            }
        default: break
        }
        return false
    }
}

import AppKit

extension NSAttributedString.Key {
    static let moyeHidden = NSAttributedString.Key("Moye.hiddenDelimiter")
    static let moyeBlock = NSAttributedString.Key("Moye.block")
    static let moyeCodeLanguage = NSAttributedString.Key("Moye.codeLanguage")
}

/// Only presentation attributes change. The text system, find bar, undo manager
/// and document always work with the same UTF-16 Markdown buffer.
@MainActor
final class LiveMarkdown: NSObject, @preconcurrency NSLayoutManagerDelegate, @preconcurrency NSTextStorageDelegate {
    private(set) var enabled = false
    var lines = Lines("") { didSet { needsParse = true } }
    var folder: URL?
    private(set) var pictureDraft: (line: Int, width: Int, photo: LivePhoto)?
    func stagePicture(_ photo: LivePhoto, line: Int, width: Int?, view: WritingView) {
        pictureDraft = width.map { (line, $0, photo) }
        styled[line] = nil
        lastVisible = 0..<0
        update(in: view)
    }
    let images = NSCache<NSURL, NSImage>()
    var imageGeneration = 0
    var loading = Set<URL>()
    var failedImages = Set<URL>()
    private var needsParse = true
    private var pendingIndex: Lines?
    func consumeIndex(for value: String) -> Lines {
        defer { pendingIndex = nil }
        if let pendingIndex, pendingIndex.length == (value as NSString).length { return pendingIndex }
        return Lines(value)
    }
    private var edited: NSRange?
    private(set) var blocks = [Int: LiveBlock]()
    var editingTable: Int? { didSet { if editingTable != oldValue { lastVisible = 0..<0 } } }
    #if INTEGRATION
        private(set) var blockParses = 0
        func blockMapMatches(_ text: NSString) -> Bool {
            blocks == LiveBlock.parse(text, lines: lines)
        }
    #endif
    private var styled = [Int: Row]()
    private var lastActive = 0..<0
    private var lastVisible = 0..<0
    private var lastWidth: CGFloat = 0
    private var previousLineCount = 0
    private var scheduled = false
    private var updating = false

    private struct Row: Equatable {
        let text: String
        let kind: LiveBlock
        let active: Bool
        let newline: Bool
    }

    func reset(enabled: Bool) {
        pictureDraft = nil
        self.enabled = enabled
        styled.removeAll()
        blocks.removeAll()
        edited = nil
        pendingIndex = nil
        previousLineCount = 0
        needsParse = true
        lastActive = 0..<0
        lastVisible = 0..<0
    }

    func clearImages() {
        imageGeneration += 1
        loading.removeAll()
        failedImages.removeAll()
        images.removeAllObjects()
        images.totalCostLimit = 48 * 1024 * 1024
    }

    // A pasted replacement may be identical to the old text but have none of
    // its attributes. Keep track of actual edits as well as the parsed rows.
    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        if pendingIndex == nil { pendingIndex = lines }
        pendingIndex?.replace(in: textStorage.string as NSString, edited: editedRange, delta: delta)
        guard enabled else { return }
        var range = editedRange
        if let old = edited {
            range = NSUnionRange(range, NSRange(location: old.location, length: old.length + max(0, delta)))
        }
        edited = range
    }

    private func activeLines(_ selection: NSRange) -> Range<Int> {
        let first = lines.index(at: selection.location)
        let last = lines.index(at: max(selection.location, NSMaxRange(selection) - 1))
        return first..<(last + 1)
    }

    func selectionChanged(in view: WritingView) {
        guard enabled, !updating, !scheduled, activeLines(view.selectedRange()) != lastActive else { return }
        // Defer until AppKit has finished tracking the mouse or updating marked text.
        scheduled = true
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view else { return }
            self.scheduled = false
            self.update(in: view, preservingPosition: true)
        }
    }

    private func visibleLines(in view: WritingView, layout: NSLayoutManager, container: NSTextContainer) -> Range<
        Int
    > {
        if !lines.usesViewport { return 0..<lines.count }
        let rect = view.visibleRect.offsetBy(dx: -view.textContainerOrigin.x, dy: -view.textContainerOrigin.y)
            .insetBy(dx: 0, dy: -800)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        return lines.index(at: chars.location)..<(lines.index(at: NSMaxRange(chars)) + 1)
    }

    // The only multi-line structures in LiveBlock are fences and pipe
    // tables. A change contained in a previously ordinary line can't affect
    // those spans unless it introduces a structural marker. A changed line
    // count, a missing cache entry or editing a known block takes the full path.
    private func needsBlockScan(_ text: NSString, lineDelta: Int) -> Bool {
        guard lineDelta == 0, let edited, NSMaxRange(edited) <= lines.length else { return true }
        let i = lines.index(at: edited.location)
        let range = lines.range(i)
        guard NSMaxRange(edited) <= NSMaxRange(range), blocks[i] == nil, styled[i]?.kind == .body else {
            return true
        }
        for marker in ["|", "```", "~~~"] {
            if text.range(of: marker, options: .literal, range: range).location != NSNotFound { return true }
        }
        return false
    }

    func update(in view: WritingView, preservingPosition: Bool = false) {
        guard enabled, !updating, !view.hasMarkedText(), let storage = view.textStorage,
            let layout = view.layoutManager, let container = view.textContainer,
            storage.length == lines.length, NSMaxRange(view.selectedRange()) <= lines.length
        else { return }
        updating = true
        defer { updating = false }
        let width = max(1, floor(container.containerSize.width - 2 * container.lineFragmentPadding))
        let visible = visibleLines(in: view, layout: layout, container: container)
        let active = editingTable == nil ? activeLines(view.selectedRange()) : 0..<0
        let text = storage.string as NSString
        let resized = lastWidth != width
        let changed = needsParse || edited != nil
        guard changed || resized || lastVisible != visible || lastActive != active else { return }
        let workspace = view.delegate as? Workspace
        let anchor = preservingPosition && lines.usesViewport && !changed ? workspace?.editorAnchor() : nil
        if changed {
            // Rows after an inserted newline keep their attributes, but their
            // cache keys move. This matters for adjacent identical paragraphs.
            let delta = lines.count - previousLineCount
            if delta != 0, let edit = edited {
                let start = lines.index(at: edit.location)
                var shifted = [Int: Row]()
                for (i, row) in styled {
                    if i < start { shifted[i] = row } else if i + delta > start { shifted[i + delta] = row }
                }
                styled = shifted
            }
            previousLineCount = lines.count
            if needsBlockScan(text, lineDelta: delta) {
                blocks = LiveBlock.parse(text, lines: lines)
                #if INTEGRATION
                    blockParses += 1
                #endif
            }
            needsParse = false
        }
        if resized {
            // TextKit wraps ordinary paragraphs automatically. Only images,
            // tables and deeply indented lists have width-dependent styling.
            styled = styled.filter { _, row in
                if case .table = row.kind { return false }
                return !row.text.hasPrefix("!") && !row.text.hasPrefix(" ") && !row.text.hasPrefix("\t")
            }
        }
        var candidates = IndexSet(integersIn: visible)
        if !changed && !resized && visible == lastVisible {
            // Moving within a document only affects the old and new paragraphs.
            candidates = IndexSet(integersIn: active).symmetricDifference(IndexSet(integersIn: lastActive))
            for i in candidates {
                if case .table(let span, _) = blocks[i] { candidates.insert(integersIn: span) }
            }
            candidates.formIntersection(IndexSet(integersIn: visible))
        } else if visible != lastVisible && lines.usesViewport {
            styled = styled.filter { visible.contains($0.key) }
        }
        lastActive = active
        lastVisible = visible
        lastWidth = width
        let dirty = edited
        edited = nil
        let style = LiveStyle(view: view, width: width, live: self)
        var invalid = IndexSet()
        storage.beginEditing()
        for i in candidates {
            let line = lines.range(i)
            let full = NSRange(location: line.location, length: lines.start(i + 1) - line.location)
            guard full.length > 0 else {
                styled[i] = nil
                continue
            }
            let kind = blocks[i] ?? .body
            let reveal: Bool
            if case .table(let span, _) = kind {
                reveal = editingTable != span.lowerBound && span.overlaps(active)
            } else {
                reveal = active.contains(i)
            }
            let row = Row(text: text.substring(with: line), kind: kind, active: reveal, newline: full != line)
            let touched = dirty.map { $0.location <= NSMaxRange(full) && NSMaxRange($0) >= full.location } ?? false
            if !touched && styled[i] == row { continue }
            styled[i] = row
            let rendered = style.render(row.text, newline: row.newline, kind: kind, index: i, active: reveal)
            // Use attributes only. Replacing even identical characters would
            // invalidate undo ranges and interfere with IME composition.
            rendered.enumerateAttributes(in: NSRange(location: 0, length: rendered.length)) { attrs, range, _ in
                storage.setAttributes(
                    attrs, range: NSRange(location: line.location + range.location, length: range.length))
            }
            invalid.insert(integersIn: full.location..<NSMaxRange(full))
        }
        storage.endEditing()
        for range in invalid.rangeView {
            layout.invalidateGlyphs(forCharacterRange: NSRange(range), changeInLength: 0, actualCharacterRange: nil)
        }
        if !invalid.isEmpty {
            view.typingAttributes = view.base
            view.setNeedsDisplay(view.visibleRect)
            if let anchor { workspace?.restoreEditor(anchor) }
        }
    }

    // Control glyphs preserve line ownership even when a whole image or table
    // row is hidden. Null glyphs would attach the prefix to the preceding line.
    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes indices: UnsafePointer<Int>,
        font: NSFont, forGlyphRange range: NSRange
    ) -> Int {
        guard enabled, let storage = layoutManager.textStorage else { return 0 }
        var copy: [NSLayoutManager.GlyphProperty]?
        var span = NSRange()
        var hidden = false
        for i in 0..<range.length {
            let index = indices[i]
            guard index < storage.length else { continue }
            if !NSLocationInRange(index, span) {
                hidden = storage.attribute(.moyeHidden, at: index, effectiveRange: &span) != nil
            }
            if hidden {
                if copy == nil { copy = Array(UnsafeBufferPointer(start: props, count: range.length)) }
                copy?[i] = .controlCharacter
            }
        }
        guard let copy else { return 0 }
        layoutManager.setGlyphs(
            glyphs, properties: copy, characterIndexes: indices, font: font, forGlyphRange: range)
        return range.length
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt index: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = layoutManager.textStorage, index < storage.length,
            storage.attribute(.moyeHidden, at: index, effectiveRange: nil) != nil
        else { return action }
        return .zeroAdvancement
    }
}

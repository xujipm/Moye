import AppKit
import UniformTypeIdentifiers

extension NSColor {
    convenience init(hex: Int) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// Round only the inline code ink. TextKit draws selections, marked text
/// and find feedback with its standard geometry.
private final class InkLayoutManager: NSLayoutManager {
    var inlinePaper: NSColor?
    override func fillBackgroundRectArray(
        _ rectArray: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor
    ) {
        guard let inlinePaper, inlinePaper.isEqual(color) else {
            super.fillBackgroundRectArray(rectArray, count: count, forCharacterRange: range, color: color)
            return
        }
        color.setFill()
        for r in UnsafeBufferPointer(start: rectArray, count: count) {
            let v = min(3, r.height * 0.1)
            let box = r.insetBy(dx: -1.7, dy: v)
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        }
    }
}

final class WritingView: NSTextView {
    var insertImage: ((Data, String) -> Void)?
    var compositionEnded: (() -> Void)?
    let live = LiveMarkdown()
    private var previousBand: NSRect?
    let pictureHandle = PictureHandle()
    var fontSize: CGFloat = 16
    var typography = Typography()
    var mono = true
    var palette = Palette(dark: false, style: "jade")
    var paragraph = NSMutableParagraphStyle()
    var baseFont: NSFont {
        if live.enabled { return typography.prose(fontSize + 1) }
        return mono ? typography.fixed(fontSize) : typography.prose(fontSize)
    }
    var base: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: palette.text, .paragraphStyle: paragraph]
    }
    static func make() -> WritingView {
        let storage = NSTextStorage()
        let layout = InkLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let v = WritingView(frame: NSRect(x: 0, y: 0, width: 500, height: 500), textContainer: container)
        v.isRichText = false
        v.importsGraphics = false
        v.isVerticallyResizable = true
        v.isHorizontallyResizable = false
        v.minSize = NSSize(width: 0, height: 0)
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.autoresizingMask = [.width]
        v.allowsUndo = true
        v.usesFindBar = true
        v.isIncrementalSearchingEnabled = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isAutomaticLinkDetectionEnabled = false
        v.isAutomaticDataDetectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.isGrammarCheckingEnabled = false
        v.isAutomaticTextCompletionEnabled = false
        v.textContainerInset = NSSize(width: 30, height: 31)
        v.setAccessibilityLabel("Markdown 编辑区")
        v.setAccessibilityIdentifier("source")
        v.registerForDraggedTypes([.fileURL, .png, .tiff, .string])
        v.addSubview(v.pictureHandle)
        v.addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [
                    .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow,
                ], owner: v, userInfo: nil))
        return v
    }
    func configure(_ colors: Palette, size: CGFloat, useMono: Bool, instant: Bool = false) {
        guard let storage = textStorage, let layout = layoutManager, !hasMarkedText() else { return }
        let all = NSRange(location: 0, length: storage.length)
        let changing = live.enabled != instant
        pictureHandle.clear()
        live.reset(enabled: instant)
        layout.delegate = instant ? live : nil
        // Track the UTF-16 line index in every mode, including marked input.
        storage.delegate = live
        if changing {
            for key in [NSAttributedString.Key.foregroundColor, .font, .backgroundColor] {
                layout.removeTemporaryAttribute(key, forCharacterRange: all)
            }
        }
        (layout as? InkLayoutManager)?.inlinePaper = colors.inline
        palette = colors
        typography = Typography()
        fontSize = size
        mono = useMono
        paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = max(4, round(size * (instant ? 0.45 : 0.36)))
        paragraph.defaultTabInterval = baseFont.maximumAdvancement.width * 4
        paragraph.tabStops = []
        paragraph.lineBreakMode = .byWordWrapping
        backgroundColor = instant ? palette.preview : palette.editor
        insertionPointColor = palette.accent
        selectedTextAttributes = [.backgroundColor: palette.accent.withAlphaComponent(0.2)]
        defaultParagraphStyle = paragraph
        typingAttributes = base
        storage.setAttributes(base, range: all)
        if changing {
            layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        }
        setAccessibilityLabel(instant ? "Markdown 即时渲染编辑区" : "Markdown 编辑区")
        highlight()
        setNeedsDisplay(visibleRect)
    }
    private static let patterns: [NSRegularExpression] = [
        #"(?m)^\s{0,3}>[^\n]*"#,
        #"(?m)^(?:[ \t]*)(?:[-+*]|\d+[.)])(?=\s)|^#{1,6}(?=\s)|\[[xX ]\](?=\s)|^[-*_]{3,}$"#,
        #"(?m)^#{1,6}[ \t]+[^\n]*"#,
        #"\*\*[^*\n]+\*\*|__[^_\n]+__"#,
        #"(?<!\*)\*[^*\n]+\*(?!\*)|~~[^\n~]+~~"#,
        #"!?\[[^\]\n]*\]\([^\n)]*\)"#,
        #"`[^`\n]+`"#,
        #"(?ms)^ {0,3}```[^\n]*\n.*?(?:^ {0,3}```[ \t]*$|\z)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    func highlight() {
        guard let layout = layoutManager, !hasMarkedText() else { return }
        defer { (delegate as? Workspace)?.codeTools.highlight() }
        if live.enabled {
            live.update(in: self)
            return
        }
        let source = string
        let length = (source as NSString).length
        let all = NSRange(location: 0, length: length)
        guard length > 0 else { return }
        let range: NSRange
        if layout.allowsNonContiguousLayout, let container = textContainer {
            let area = visibleRect.insetBy(dx: 0, dy: -500)
            let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
            range = (source as NSString).lineRange(
                for: layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        } else {
            range = all
        }
        for key in [NSAttributedString.Key.foregroundColor, .font, .backgroundColor] {
            layout.removeTemporaryAttribute(key, forCharacterRange: range)
        }
        let colors = [
            palette.detail, palette.accent, palette.accent, palette.strong, palette.strong, palette.accent,
            palette.code, palette.code,
        ]
        let bold =
            mono ? typography.fixed(fontSize, weight: .semibold) : typography.prose(fontSize, weight: .semibold)
        for (i, re) in Self.patterns.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: colors[i]]
            if i == 2 || i == 3 { attrs[.font] = bold }
            if i == 6 {
                attrs[.backgroundColor] = palette.inline
                attrs[.font] = typography.fixed(fontSize)
            }
            re.enumerateMatches(in: source, range: range) { match, _, _ in
                if let m = match { layout.addTemporaryAttributes(attrs, forCharacterRange: m.range) }
            }
        }
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        if let w = delegate as? Workspace, w.loaded, !hasMarkedText() {
            w.quickInsert.typed((string as? NSAttributedString)?.string ?? (string as? String ?? ""))
        }
    }
    override func doCommand(by selector: Selector) {
        if let w = delegate as? Workspace, w.quickInsert.handle(selector) { return }
        super.doCommand(by: selector)
    }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if let w = delegate as? Workspace { w.quickInsert.schedule() }
    }
    override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked { compositionEnded?() }
    }
    // Follow just the visual line at the insertion point, including a wrapped
    // continuation or the empty line after a final newline. Never write into
    // the text storage and never cover selected or marked text.
    var activeLineBand: NSRect? {
        guard !live.enabled, window?.firstResponder === self, selectedRange().length == 0,
            !hasMarkedText(), let layout = layoutManager, let storage = textStorage, storage.length > 0,
            selectedRange().location <= storage.length
        else { return nil }
        let location = selectedRange().location
        let fragment: NSRect
        if location == storage.length && layout.extraLineFragmentTextContainer != nil {
            fragment = layout.extraLineFragmentRect
        } else {
            let glyph = layout.glyphIndexForCharacter(at: min(location, storage.length - 1))
            guard glyph < layout.numberOfGlyphs else { return nil }
            fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        let margin = max(8, textContainerOrigin.x - 11)
        return NSRect(
            x: margin, y: fragment.minY + textContainerOrigin.y, width: max(0, bounds.width - 2 * margin),
            height: fragment.height)
    }
    func updateLineBand() {
        if let previousBand { setNeedsDisplay(previousBand.insetBy(dx: -3, dy: -3)) }
        previousBand = nil
        if !live.enabled, let band = activeLineBand { setNeedsDisplay(band.insetBy(dx: -3, dy: -3)) }
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { setNeedsDisplay(visibleRect) }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { setNeedsDisplay(visibleRect) }
        return accepted
    }
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if live.enabled {
            live.drawBackground(in: self, rect: rect)
            return
        }
        guard let band = activeLineBand, rect.intersects(band) else { return }
        previousBand = band
        palette.lineWash.setFill()
        NSBezierPath(roundedRect: band, xRadius: 6, yRadius: 6).fill()
        let height = min(16, band.height * 0.58)
        palette.accent.withAlphaComponent(0.46).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: band.minX, y: round(band.midY - height / 2), width: 2, height: height),
            xRadius: 1, yRadius: 1
        ).fill()
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if live.enabled { live.draw(in: self, rect: dirtyRect) }
        if let owner = delegate as? Workspace {
            owner.search.drawMatches(dirtyRect)
            guard textStorage?.length == 0, !hasMarkedText(), owner.loaded else { return }
            let font = typography.prose(min(fontSize, 16))
            let rect = NSRect(
                x: textContainerOrigin.x + 4, y: textContainerOrigin.y,
                width: max(0, bounds.width - 2 * textContainerOrigin.x - 6), height: fontSize + 6)
            ChromeText.draw(
                rect.width < 240 ? "输入 / 选择格式" : "从这里落笔，或输入 / 选择格式", in: rect, font: font,
                color: palette.detail, alignment: .left)
        }
    }
    override func mouseMoved(with event: NSEvent) {
        if live.enabled && !hasMarkedText() {
            pictureHandle.hover(live.pictureHit(convert(event.locationInWindow, from: nil), view: self))
        }
        super.mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        pictureHandle.hover(nil)
        super.mouseExited(with: event)
    }
    override func mouseDown(with event: NSEvent) {
        if live.enabled, event.modifierFlags.contains(.command), !hasMarkedText(),
            let hit = live.pictureHit(convert(event.locationInWindow, from: nil), view: self),
            let owner = delegate as? Workspace
        {
            owner.showPicture(line: hit.line)
            return
        }
        if live.enabled, !hasMarkedText(), event.modifierFlags.intersection([.shift, .command, .option]).isEmpty,
            live.handleClick(convert(event.locationInWindow, from: nil), in: self)
        {
            return
        }
        super.mouseDown(with: event)
    }
    @discardableResult func apply(_ edit: Edit, at range: NSRange? = nil, keepSelection: Bool = false) -> Bool {
        if hasMarkedText() { unmarkText() }
        guard let change = Change.make(edit, in: string, selection: range ?? selectedRange()) else { return false }
        return replace(change, keepSelection: keepSelection)
    }
    @discardableResult func replace(_ change: Change, keepSelection: Bool = false) -> Bool {
        breakUndoCoalescing()
        let old = selectedRange()
        guard shouldChangeText(in: change.range, replacementString: change.value) else { return false }
        textStorage?.replaceCharacters(
            in: change.range, with: NSAttributedString(string: change.value, attributes: base))
        if keepSelection {
            let end = NSMaxRange(change.range)
            let size = change.value.utf16.count
            func mapped(_ offset: Int) -> Int {
                if offset <= change.range.location { return offset }
                if offset >= end { return offset + size - change.range.length }
                return min(change.range.location + size, offset)
            }
            let start = mapped(old.location)
            let selection = NSRange(location: start, length: mapped(NSMaxRange(old)) - start)
            let buffer = string as NSString
            // An edit may leave an old UTF-16 offset inside a composed character.
            if selection.length == 0, start < buffer.length {
                setSelectedRange(
                    NSRange(location: buffer.rangeOfComposedCharacterSequence(at: start).location, length: 0))
            } else if selection.length == 0 {
                setSelectedRange(selection)
            } else {
                setSelectedRange(buffer.rangeOfComposedCharacterSequences(for: selection))
            }
        } else {
            setSelectedRange(change.selected)
        }
        typingAttributes = base
        didChangeText()
        breakUndoCoalescing()
        if !keepSelection { scrollRangeToVisible(selectedRange()) }
        return true
    }
    override func insertNewline(_ sender: Any?) {
        if hasMarkedText() || !apply(.newline) { super.insertNewline(sender) }
    }
    override func insertTab(_ sender: Any?) {
        if selectedRange().length > 0 {
            apply(.indent)
        } else {
            insertText("    ", replacementRange: selectedRange())
        }
    }
    override func insertBacktab(_ sender: Any?) { apply(.outdent) }
    private func acceptImage(_ pb: NSPasteboard) -> Bool {
        if let url = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first,
            LocalFiles.imageTypes[url.pathExtension.lowercased()] != nil,
            let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        {
            insertImage?(data, url.pathExtension.lowercased())
            return true
        }
        if pb.string(forType: .string) != nil { return false }
        if let png = pb.data(forType: .png) {
            insertImage?(png, "png")
            return true
        }
        if let data = pb.data(forType: .tiff), let image = NSBitmapImageRep(data: data),
            let png = image.representation(using: .png, properties: [:])
        {
            insertImage?(png, "png")
            return true
        }
        return false
    }
    override func paste(_ sender: Any?) {
        (delegate as? Workspace)?.quickInsert.dismiss()
        if !pasteContent(.general) { super.pasteAsPlainText(sender) }
    }
    @discardableResult func pasteContent(_ pb: NSPasteboard) -> Bool {
        if acceptImage(pb) { return true }
        if hasMarkedText() { unmarkText() }
        if let markdown = RichPaste.markdown(from: pb), replace(Change(selectedRange(), markdown)) {
            undoManager?.setActionName("粘贴为 Markdown")
            return true
        }
        return false
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.types?.contains(.fileURL) == true { return .copy }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.types?.contains(.fileURL) == true { return .copy }
        return super.draggingUpdated(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        {
            let docs = urls.filter { ["md", "mdown", "markdown", "txt"].contains($0.pathExtension.lowercased()) }
            if !docs.isEmpty {
                for url in docs {
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                        if let error { NSApp.presentError(error) }
                    }
                }
                return true
            }
        }
        if sender.draggingPasteboard.types?.contains(.fileURL) == true {
            let offset = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            setSelectedRange(NSRange(location: offset, length: 0))
            if acceptImage(sender.draggingPasteboard) { return true }
        }
        return super.performDragOperation(sender)
    }
    func verticalOffset(for offset: Int) -> CGFloat {
        guard let layout = layoutManager, let container = textContainer else { return 0 }
        let length = (string as NSString).length
        if offset >= length { return max(0, layout.usedRect(for: container).maxY) }
        let glyph = layout.glyphIndexForCharacter(at: max(0, offset))
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }
    func linePosition(_ lines: Lines, scrollY: CGFloat) -> CGFloat {
        guard let layout = layoutManager, let container = textContainer, lines.length > 0 else { return 0 }
        let char = layout.characterIndex(
            for: NSPoint(x: 1, y: max(0, scrollY)), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let i = lines.index(at: char)
        let top = verticalOffset(for: lines.start(i))
        let height = max(1, verticalOffset(for: lines.start(i + 1)) - top)
        return CGFloat(i) + min(1, max(0, (scrollY - top) / height))
    }
}

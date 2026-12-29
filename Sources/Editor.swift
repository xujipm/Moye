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
    var tagRadius: CGFloat = 4
    override func fillBackgroundRectArray(
        _ rectArray: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor
    ) {
        guard let inlinePaper, inlinePaper.isEqual(color) else {
            super.fillBackgroundRectArray(rectArray, count: count, forCharacterRange: range, color: color)
            return
        }
        color.setFill()
        // A fence reserves space above its label. Center the small lozenge
        // on the glyphs, not on the full paragraph fragment.
        if count == 1, let storage = textStorage, range.location < storage.length,
            storage.attribute(.moyeCodeLanguage, at: range.location, effectiveRange: nil) != nil,
            let face = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        {
            let rect = rectArray[0]
            let baseline = location(forGlyphAt: glyphIndexForCharacter(at: range.location)).y
            let height = min(rect.height - 2, ceil(face.pointSize * 1.5))
            let top = min(rect.height - height - 1, max(1, round(baseline - face.xHeight * 0.63 - height / 2)))
            let box = NSRect(x: rect.minX - 4, y: rect.minY + top, width: rect.width + 8, height: height)
            NSBezierPath(roundedRect: box, xRadius: tagRadius, yRadius: tagRadius).fill()
            return
        }
        for r in UnsafeBufferPointer(start: rectArray, count: count) {
            let v = min(3, r.height * 0.1)
            let box = r.insetBy(dx: -1.7, dy: v)
            NSBezierPath(roundedRect: box, xRadius: tagRadius, yRadius: tagRadius).fill()
        }
    }
}

final class WritingView: NSTextView {
    var insertImage: ((Data, String) -> Void)?
    var compositionEnded: (() -> Void)?
    let live = LiveMarkdown()
    let motion = WritingMotion()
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
                    .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect, .activeInKeyWindow,
                ], owner: v, userInfo: nil))
        return v
    }
    func configure(_ colors: Palette, size: CGFloat, useMono: Bool, instant: Bool = false) {
        guard let storage = textStorage, let layout = layoutManager, !hasMarkedText() else { return }
        let all = NSRange(location: 0, length: storage.length)
        motion.cancel()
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
        (layout as? InkLayoutManager)?.tagRadius = colors.theme.radius.tag
        palette = colors
        typography = Typography()
        fontSize = size
        mono = useMono
        paragraph = NSMutableParagraphStyle()
        let leading = colors.theme.leading(Prefs.spacing(for: colors.theme))
        paragraph.lineSpacing = leading.lineGap(size: size, instant: instant)
        paragraph.defaultTabInterval = baseFont.maximumAdvancement.width * 4
        paragraph.tabStops = []
        paragraph.lineBreakMode = .byWordWrapping
        backgroundColor = instant ? palette.preview : palette.editor
        insertionPointColor = palette.seal
        selectedTextAttributes = [.backgroundColor: palette.accent.withAlphaComponent(0.2)]
        defaultParagraphStyle = paragraph
        typingAttributes = base
        storage.setAttributes(base, range: all)
        if !instant, let w = delegate as? Workspace {
            styleSourceHeadings(w.headings, lines: w.lines)
        }
        if changing {
            layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        }
        setAccessibilityLabel(instant ? "Markdown 即时渲染编辑区" : "Markdown 编辑区")
        highlight()
        setNeedsDisplay(visibleRect)
        motion.follow(self)
    }
    private static let patterns: [NSRegularExpression] = [
        #"(?m)^\s{0,3}>[^\n]*"#,
        #"(?m)^(?:[ \t]*)(?:[-+*]|\d+[.)])(?=\s)|\[[xX ]\](?=\s)|^[-*_]{3,}$"#,
        #"(?m)^ {0,3}#{1,6}(?=[ \t]|$)"#,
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
            palette.detail, palette.detail, palette.detail, palette.strong, palette.strong, palette.accent,
            palette.code, palette.code,
        ]
        let bold =
            mono ? typography.fixed(fontSize, weight: .semibold) : typography.prose(fontSize, weight: .semibold)
        for (i, re) in Self.patterns.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: colors[i]]
            if i == 2 { attrs[.font] = baseFont }
            if i == 3 { attrs[.font] = bold }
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
        motion.cancel()
        updateLineBand()
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if let w = delegate as? Workspace { w.quickInsert.schedule() }
    }
    override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked {
            updateLineBand()
            compositionEnded?()
            motion.follow(self)
        }
    }
    // Asking TextKit to lay out an offscreen caret can resize a long
    // manuscript and scroll the clip view during a drawing pass.
    func laidOutCharacters(in rect: NSRect) -> NSRange? {
        guard let layout = layoutManager, let container = textContainer else { return nil }
        let box = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: box, in: container)
        guard glyphs.length > 0 else { return nil }
        let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        return range.length > 0 && range.location != NSNotFound ? range : nil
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
        if layout.allowsNonContiguousLayout {
            guard let visible = laidOutCharacters(in: visibleRect),
                location >= visible.location, min(location, storage.length - 1) < NSMaxRange(visible)
            else { return nil }
        }
        let fragment: NSRect
        let written: CGFloat
        if location == storage.length && layout.extraLineFragmentTextContainer != nil {
            fragment = layout.extraLineFragmentRect
            written = 0
        } else {
            let glyph = layout.glyphIndexForCharacter(at: min(location, storage.length - 1))
            guard glyph < layout.numberOfGlyphs else { return nil }
            fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            written = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).maxX
        }
        let margin = max(8, textContainerOrigin.x - 11)
        return NSRect(
            x: margin, y: fragment.minY + textContainerOrigin.y + 0.75,
            width: min(max(fontSize * 8, written + fontSize * 5), max(0, bounds.width - 2 * margin)),
            height: max(0, fragment.height - 1.5))
    }
    func updateLineBand() {
        if let previousBand { setNeedsDisplay(previousBand.insetBy(dx: -3, dy: -3)) }
        previousBand = nil
        if !live.enabled, let band = activeLineBand { setNeedsDisplay(band.insetBy(dx: -3, dy: -3)) }
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            setNeedsDisplay(visibleRect)
            motion.follow(self)
        }
        return accepted
    }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        motion.realign(self)
    }
    override func resignFirstResponder() -> Bool {
        motion.cancel()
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
        NSGraphicsContext.saveGraphicsState()
        let radius = min(5, palette.theme.radius.block)
        NSBezierPath(roundedRect: band, xRadius: radius, yRadius: radius).addClip()
        let ink = palette.lineWash
        let fade = min(band.width, fontSize * 7)
        ink.setFill()
        NSRect(x: band.minX, y: band.minY, width: band.width - fade, height: band.height).fill()
        NSGradient(starting: ink, ending: ink.withAlphaComponent(0))?.draw(
            in: NSRect(x: band.maxX - fade, y: band.minY, width: fade, height: band.height), angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if live.enabled { live.draw(in: self, rect: dirtyRect) }
        if let owner = delegate as? Workspace {
            owner.search.drawMatches(dirtyRect)
            guard textStorage?.length == 0, !hasMarkedText(), owner.loaded else { return }
            if InkArt.visible && owner.sidebar.isHidden && visibleRect.height > 278 {
                let width = min(470, visibleRect.width * 0.65, (visibleRect.height - 128) * 2)
                let trailing = palette.theme == .jade || palette.theme == .mono
                let right = visibleRect.maxX - width - (palette.theme == .jade ? 35 : 0)
                let margin: CGFloat = palette.theme == .paper ? 0 : 26
                InkArt.draw(
                    in: NSRect(
                        x: trailing ? right : 0, y: visibleRect.maxY - width * 0.46 - margin, width: width,
                        height: width * 0.46),
                    palette: palette, opacity: palette.theme == .mono ? 0.33 : 0.54)
            }
            let font = typography.prose(min(fontSize, 16))
            let rect = NSRect(
                x: textContainerOrigin.x + 4, y: textContainerOrigin.y,
                width: max(0, bounds.width - 2 * textContainerOrigin.x - 6), height: fontSize + 6)
            ChromeText.draw(
                rect.width < 240 ? "输入 / 选择格式" : "从这里落笔，或输入 / 选择格式", in: rect, font: font,
                color: palette.detail, alignment: .left)
        }
    }
    override func resetCursorRects() {
        if InkCursor.enabled {
            addCursorRect(visibleRect, cursor: InkCursor.text)
        } else {
            super.resetCursorRects()
        }
    }
    override func cursorUpdate(with event: NSEvent) { updatePointer(event) }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updatePointer(event)
    }
    private func updatePointer(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let root = window?.contentView,
            root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
                === self
        else { return }
        guard live.enabled, !hasMarkedText() else {
            InkCursor.text.set()
            return
        }
        let hit = live.pointerHit(point, view: self)
        pictureHandle.hover(hit.photo)
        if hit.action {
            InkCursor.action.set()
        } else if hit.photo != nil, event.modifierFlags.contains(.command) {
            if #available(macOS 15, *) { NSCursor.zoomIn.set() } else { NSCursor.pointingHand.set() }
        } else {
            InkCursor.text.set()
        }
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
        // When noncontiguous layout resolves estimated line heights above the
        // viewport, TextKit moves the clip origin to keep the same text visible.
        // Measure both the probe and the line in the resulting coordinates.
        let origin = visibleRect.minY
        let char = layout.characterIndex(
            for: NSPoint(x: 1, y: max(0, scrollY)), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let i = lines.index(at: char)
        let top = verticalOffset(for: lines.start(i))
        let height = max(1, verticalOffset(for: lines.start(i + 1)) - top)
        let y = scrollY + (visibleRect.minY - origin)
        return CGFloat(i) + min(1, max(0, (y - top) / height))
    }
}

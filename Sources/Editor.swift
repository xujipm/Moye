import AppKit
import UniformTypeIdentifiers

extension NSColor {
    convenience init(hex: Int) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

struct Palette {
    let dark: Bool
    let style: String
    var accent: NSColor {
        switch style {
        case "paper": return NSColor(hex: dark ? 0xffb18b : 0xa34b2e)
        case "mono": return NSColor(hex: dark ? 0xe0e0e0 : 0x414141)
        default: return NSColor(hex: dark ? 0x61d8c7 : 0x087d77)
        }
    }
    var editor: NSColor {
        NSColor(hex: style == "paper" ? (dark ? 0x211e1b : 0xf9f5ec) : (dark ? 0x181a1d : 0xf7f9fa))
    }
    var preview: NSColor {
        NSColor(hex: style == "paper" ? (dark ? 0x27231f : 0xfffaf1) : (dark ? 0x1d2023 : 0xffffff))
    }
    var text: NSColor { NSColor(hex: dark ? 0xe0e3e7 : 0x26343d) }
    var detail: NSColor { NSColor(hex: dark ? 0x98a8b2 : 0x60727e) }
    var symbol: NSColor { NSColor(hex: dark ? 0x9baab7 : 0x778b98) }
    var code: NSColor { NSColor(hex: dark ? 0xccaef9 : 0x815398) }
    var strong: NSColor { NSColor(hex: dark ? 0x93b9ff : 0x325f9b) }
}

final class WritingView: NSTextView {
    var insertImage: ((Data, String) -> Void)?
    var compositionEnded: (() -> Void)?
    let live = LiveMarkdown()
    var fontSize: CGFloat = 16
    var mono = true
    var palette = Palette(dark: false, style: "jade")
    var paragraph = NSMutableParagraphStyle()
    var baseFont: NSFont {
        if live.enabled { return .systemFont(ofSize: fontSize + 1) }
        return mono ? .monospacedSystemFont(ofSize: fontSize, weight: .regular) : .systemFont(ofSize: fontSize)
    }
    var base: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: palette.text, .paragraphStyle: paragraph]
    }
    static func make() -> WritingView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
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
        return v
    }
    func configure(_ colors: Palette, size: CGFloat, useMono: Bool, instant: Bool = false) {
        guard let storage = textStorage, let layout = layoutManager, !hasMarkedText() else { return }
        let all = NSRange(location: 0, length: storage.length)
        let changing = live.enabled != instant
        live.reset(enabled: instant)
        layout.delegate = instant ? live : nil
        storage.delegate = instant ? live : nil
        if changing {
            for key in [NSAttributedString.Key.foregroundColor, .font, .backgroundColor] {
                layout.removeTemporaryAttribute(key, forCharacterRange: all)
            }
        }
        palette = colors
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
            mono
            ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
            : NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        for (i, re) in Self.patterns.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: colors[i]]
            if i == 2 || i == 3 { attrs[.font] = bold }
            if i == 6 { attrs[.backgroundColor] = palette.code.withAlphaComponent(0.075) }
            re.enumerateMatches(in: source, range: range) { match, _, _ in
                if let m = match { layout.addTemporaryAttributes(attrs, forCharacterRange: m.range) }
            }
        }
    }
    override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked { compositionEnded?() }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if live.enabled { live.draw(in: self, rect: dirtyRect) }
    }
    override func mouseDown(with event: NSEvent) {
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
        setSelectedRange(keepSelection ? old : change.selected)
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
        if !acceptImage(.general) { super.pasteAsPlainText(sender) }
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

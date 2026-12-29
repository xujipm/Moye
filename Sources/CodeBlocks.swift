import AppKit
import JavaScriptCore

@MainActor enum CodeClipboard {
    #if INTEGRATION
        static let board = NSPasteboard.withUniqueName()
    #else
        static let board = NSPasteboard.general
    #endif
    static func put(_ text: String) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }
}

struct CodeFence: Equatable {
    let opening: Int
    let end: Int
    let language: String
    let indent: Int
    var body: Range<Int> { (opening + 1)..<end }
    func sourceRange(_ lines: Lines) -> NSRange {
        let start = lines.start(opening + 1)
        guard !body.isEmpty else { return NSRange(location: start, length: 0) }
        return NSRange(location: start, length: NSMaxRange(lines.range(end - 1)) - start)
    }
    func code(in text: NSString, lines: Lines, row: Int? = nil) -> String? {
        if let row, !body.contains(row) { return nil }
        let value = text.substring(with: row.map { lines.range($0) } ?? sourceRange(lines))
        if indent == 0 { return value }
        return value.split(separator: "\n", omittingEmptySubsequences: false).map {
            String($0.dropFirst($0.prefix(indent).prefix(while: { $0 == " " }).count))
        }.joined(separator: "\n")
    }
    private static let pattern = try! NSRegularExpression(pattern: #"(?m)^ {0,3}(`{3,}|~{3,})([^\n]*)"#)
    static func scan(_ text: NSString, lines: Lines) -> [Self] {
        guard lines.length == text.length,
            text.range(of: "```").location != NSNotFound || text.range(of: "~~~").location != NSNotFound
        else { return [] }
        var open: (line: Int, mark: String, lang: String, indent: Int)?
        var result = [Self]()
        pattern.enumerateMatches(in: text as String, range: NSRange(location: 0, length: text.length)) { m, _, _ in
            guard let m else { return }
            let mark = text.substring(with: m.range(at: 1))
            let info = text.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let i = lines.index(at: m.range.location)
            if let started = open {
                if mark.hasPrefix(started.mark) && info.isEmpty {
                    result.append(
                        Self(opening: started.line, end: i, language: started.lang, indent: started.indent))
                    open = nil
                }
            } else if mark.first != "`" || !info.contains("`") {
                let lang =
                    info.split(whereSeparator: \.isWhitespace).first.map { String($0.prefix(64)).lowercased() }
                    ?? ""
                open = (i, mark, lang, m.range(at: 1).location - m.range.location)
            }
        }
        if let open {
            result.append(Self(opening: open.line, end: lines.count, language: open.lang, indent: open.indent))
        }
        return result
    }
}

private struct SyntaxRun: Sendable {
    let range: NSRange
    let kind: String
    func color(_ palette: Palette) -> NSColor? {
        switch kind {
        case "keyword", "selector-tag", "literal", "section", "doctag": return palette.keyword
        case "string", "regexp", "addition", "template-variable": return palette.string
        case "number", "symbol", "variable", "meta", "params": return palette.number
        case "title", "tag", "built_in", "name", "type", "attr", "attribute", "property": return palette.function
        case "comment", "quote": return palette.comment
        case "deletion": return palette.removed
        default: return nil
        }
    }
}

private actor CodeParser {
    static let shared = CodeParser()
    private var function: JSValue?
    func parse(_ code: String, language: String) -> [SyntaxRun] {
        if function == nil {
            guard let context = JSContext() else { return [] }
            context.evaluateScript(Asset.text("render.min.js"))
            function = context.objectForKeyedSubscript("moyeCodeTokens")
        }
        guard let result = function?.call(withArguments: [code, language])?.toArray() as? [[Any]] else { return [] }
        let length = code.utf16.count
        return result.compactMap { value in
            guard value.count == 3, let offset = value[0] as? Int, let n = value[1] as? Int,
                let kind = value[2] as? String,
                offset >= 0, n > 0, n <= length, offset <= length - n
            else { return nil }
            return SyntaxRun(range: NSRange(location: offset, length: n), kind: kind)
        }
    }
}

@MainActor final class CodeTools: NSObject {
    unowned let owner: Workspace
    let copyLine = InkButton()
    let copyBlock = InkButton()
    private var rendered: UInt64?
    private var worker: Task<Void, Never>?
    private(set) var fences = [CodeFence]()
    private var target: (CodeFence, Int)?
    private var output = [(NSRange, [SyntaxRun])]()
    private var visibleRegion = NSRange(location: 0, length: 0)
    private var cached = [TokenKey: [SyntaxRun]]()
    private var feedback: DispatchWorkItem?
    private struct TokenKey: Hashable {
        let source: String
        let language: String
    }
    init(_ w: Workspace) {
        owner = w
        super.init()
        for (b, label, tag) in [(copyLine, "复制此行", 0), (copyBlock, "复制代码块", 1)] {
            b.title = tag == 0 ? "" : " 复制代码"
            b.tag = tag
            b.action = #selector(copyPressed(_:))
            b.target = self
            b.bezelStyle = .inline
            b.isBordered = false
            b.font = .systemFont(ofSize: 12, weight: .medium)
            b.imagePosition = tag == 0 ? .imageOnly : .imageLeading
            b.toolTip = label
            b.setAccessibilityLabel(label)
            b.wantsLayer = true
            b.layer?.cornerRadius = 5
            b.refusesFirstResponder = true
            b.setButtonType(.momentaryChange)
            b.isHidden = true
        }
        resetFeedback()
    }
    private func resetFeedback() {
        feedback?.cancel()
        copyLine.image = symbol("doc.on.doc", "复制此行").withSymbolConfiguration(
            .init(pointSize: 11.5, weight: .medium))
        copyBlock.image = copyLine.image
        copyBlock.title = " 复制代码"
    }
    func hide() {
        if target != nil { resetFeedback() }
        target = nil
        copyLine.isHidden = true
        copyBlock.isHidden = true
    }
    func reset() {
        worker?.cancel()
        hide()
        rendered = nil
        output.removeAll()
        cached.removeAll()
    }
    func highlight() {
        let writer = owner.writer
        let lines = owner.lines
        guard owner.loaded, !writer.hasMarkedText(), let layout = writer.layoutManager,
            let container = writer.textContainer, lines.length == writer.textStorage?.length
        else { return }
        let revision = owner.contentRevision
        let changed = rendered != revision
        if changed {
            hide()
            rendered = revision
            if writer.live.enabled, !output.isEmpty {
                layout.removeTemporaryAttribute(
                    .foregroundColor, forCharacterRange: NSRange(location: 0, length: lines.length))
            }
            fences = CodeFence.scan(writer.string as NSString, lines: lines)
        }
        let area = writer.visibleRect.insetBy(dx: 0, dy: -650).offsetBy(
            dx: -writer.textContainerOrigin.x, dy: -writer.textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let visible =
            lines.usesViewport
            ? layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            : NSRange(location: 0, length: lines.length)
        if !changed && visible == visibleRegion {
            apply()
            return
        }
        visibleRegion = visible
        worker?.cancel()
        output.removeAll()
        guard !fences.isEmpty else {
            cached.removeAll()
            return
        }
        let text = writer.string as NSString
        var jobs = [(NSRange, TokenKey)]()
        for fence in fences where !fence.language.isEmpty {
            let range = fence.sourceRange(lines)
            guard range.length > 0, range.length <= 60000, NSIntersectionRange(visible, range).length > 0 else {
                continue
            }
            let key = TokenKey(source: text.substring(with: range), language: fence.language)
            if let runs = cached[key] { output.append((range, runs)) } else { jobs.append((range, key)) }
        }
        apply()
        guard !jobs.isEmpty else { return }
        worker = Task { [weak self] in
            for (range, key) in jobs {
                guard !Task.isCancelled else { return }
                let runs = await CodeParser.shared.parse(key.source, language: key.language)
                guard let self, !Task.isCancelled, self.owner.loaded, self.owner.contentRevision == revision else {
                    return
                }
                if self.cached.count >= 24 { self.cached.removeAll() }
                self.cached[key] = runs
                self.output.append((range, runs))
            }
            self?.apply()
        }
    }
    private func apply() {
        guard let layout = owner.writer.layoutManager, !owner.writer.hasMarkedText(),
            rendered == owner.contentRevision
        else { return }
        let palette = owner.palette
        if !owner.writer.live.enabled && !owner.writer.mono {
            let font = owner.writer.typography.fixed(owner.writer.fontSize)
            for fence in fences {
                let range = NSIntersectionRange(visibleRegion, fence.sourceRange(owner.lines))
                if range.length > 0 { layout.addTemporaryAttribute(.font, value: font, forCharacterRange: range) }
            }
        }
        for (body, runs) in output where !runs.isEmpty && NSMaxRange(body) <= owner.lines.length {
            layout.addTemporaryAttribute(.foregroundColor, value: palette.text, forCharacterRange: body)
            for token in runs {
                guard let color = token.color(palette) else { continue }
                let span = NSRange(location: body.location + token.range.location, length: token.range.length)
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: span)
            }
        }
    }

    func hover(_ point: NSPoint) {
        let writer = owner.writer
        guard owner.editing, owner.loaded, owner.versions == nil, !owner.quickInsert.visible,
            !owner.tableEditor.active, !writer.hasMarkedText(),
            rendered == owner.contentRevision, !fences.isEmpty, writer.visibleRect.contains(point),
            let layout = writer.layoutManager, let container = writer.textContainer
        else {
            hide()
            return
        }
        if [copyLine, copyBlock].contains(where: { !$0.isHidden && $0.frame.contains(point) }) { return }
        let origin = writer.textContainerOrigin
        let lines = owner.lines
        let y = point.y - origin.y
        guard y >= 0 else {
            hide()
            return
        }
        let pos = layout.characterIndex(
            for: NSPoint(x: 1, y: y), in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let row = lines.index(at: pos)
        guard let block = fences.first(where: { $0.opening <= row && row <= $0.end }),
            !block.body.isEmpty, point.x >= origin.x - 3, point.x <= writer.bounds.width - origin.x + 24
        else {
            hide()
            return
        }
        let top = writer.verticalOffset(for: lines.start(block.opening)) + origin.y
        let bottom = writer.verticalOffset(for: lines.start(block.end + 1)) + origin.y
        guard point.y >= top - 1 && point.y <= bottom + 1 else {
            hide()
            return
        }
        if target?.1 != row { resetFeedback() }
        target = (block, row)
        for b in [copyLine, copyBlock] {
            if b.superview == nil { writer.addSubview(b) }
            b.contentTintColor = owner.palette.accent
            b.layer?.backgroundColor = NSColor.clear.cgColor
        }
        let footer = writer.verticalOffset(for: lines.start(block.end)) + origin.y
        let ideal = block.end < lines.count ? floor((footer + bottom - 21) / 2) : bottom + 1
        // Never pin a floating button over the last visible line of a tall block.
        // Place it on the closing fence, or just below an unfinished block.
        let right = writer.bounds.width - origin.x
        copyBlock.frame = NSRect(x: right - 92, y: ideal, width: 86, height: 21)
        copyBlock.isHidden = copyBlock.frame.minY < top || !writer.visibleRect.contains(copyBlock.frame)
        copyLine.isHidden = !block.body.contains(row)
        if !copyLine.isHidden {
            // Place the icon beside the visual continuation under the pointer.
            // The click still copies the complete logical source line.
            let glyph = layout.glyphIndexForCharacter(at: min(lines.length - 1, pos))
            let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            copyLine.frame = NSRect(
                x: writer.live.enabled ? right - 27 : min(writer.bounds.width - 22, right + 2),
                y: floor(rect.midY + origin.y - 10), width: 21, height: 21)
            copyLine.toolTip = "复制第 \(row-block.opening) 行"
            copyLine.setAccessibilityLabel(copyLine.toolTip)
        }
    }
    @objc private func copyPressed(_ button: NSButton) {
        guard let (block, row) = target, rendered == owner.contentRevision,
            let text = block.code(
                in: owner.writer.string as NSString, lines: owner.lines, row: button.tag == 0 ? row : nil),
            CodeClipboard.put(text)
        else { return }
        resetFeedback()
        button.image = symbol("checkmark", "已复制").withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        if button === copyBlock { button.title = " 已复制" }
        let restore = DispatchWorkItem { [weak self] in self?.resetFeedback() }
        feedback = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: restore)
    }
    func selectedCode(whole: Bool) -> String? {
        let writer = owner.writer
        guard owner.editing, owner.window?.firstResponder === writer, !writer.hasMarkedText() else { return nil }
        if rendered != owner.contentRevision { highlight() }
        let row = owner.lines.index(at: writer.selectedRange().location)
        guard let block = fences.first(where: { $0.opening <= row && row <= $0.end }), !block.body.isEmpty else {
            return nil
        }
        return block.code(in: writer.string as NSString, lines: owner.lines, row: whole ? nil : row)
    }
}

extension Workspace {
    @objc func copySourceCode(_ item: NSMenuItem) {
        guard let text = codeTools.selectedCode(whole: item.tag == 1), CodeClipboard.put(text) else { return }
        announce(item.tag == 1 ? "已复制整段代码" : "已复制这一行", seconds: 1.25)
    }
}

import AppKit

/// A styled paragraph always contains the exact original string, including
/// its newline. Delimiters are a glyph-level choice, never a text conversion.
@MainActor struct LiveStyle {
    let view: WritingView
    let width: CGFloat
    let live: LiveMarkdown
    private var colors: Palette { view.palette }
    private var size: CGFloat { view.fontSize + 1 }
    private var fixed: NSFont { view.typography.fixed(size * 0.91) }
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})(?:[ \t]+|$)"#)
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}(?:>[ \t]?)+"#)
    static let list = try! NSRegularExpression(
        pattern: #"^([ \t]*)([-+*]|\d+[.)])[ \t]+(?:\[([ xX])\](?:[ \t]+|$))?"#)
    private static let rule = try! NSRegularExpression(pattern: #"^ {0,3}(?:([-*_])(?:[ \t]*\1){2,})[ \t]*$"#)
    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible, appliesSourcePositionAttributes: true)
    private static let inlineTokens = CharacterSet(charactersIn: "*_~`[<\\")

    private func marker(_ range: NSRange, in result: NSMutableAttributedString, active: Bool) {
        guard range.length > 0 else { return }
        if active {
            result.addAttribute(.foregroundColor, value: colors.symbol, range: range)
        } else {
            result.addAttributes([.moyeHidden: true, .foregroundColor: NSColor.clear], range: range)
        }
    }

    func render(_ text: String, newline: Bool, kind: LiveBlock, index: Int, active: Bool) -> NSAttributedString {
        let s = text as NSString
        let result = NSMutableAttributedString(string: text + (newline ? "\n" : ""), attributes: view.base)
        let line = NSRange(location: 0, length: s.length)
        let all = NSRange(location: 0, length: result.length)
        let paragraph = view.paragraph.mutableCopy() as! NSMutableParagraphStyle
        let first = NSRange(location: 0, length: 1)
        func block(_ value: LiveDecoration) { result.addAttribute(.moyeBlock, value: value, range: first) }
        func reserve(_ height: CGFloat) {
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
            paragraph.lineSpacing = 0
            marker(line, in: result, active: false)
        }
        defer { result.addAttribute(.paragraphStyle, value: paragraph, range: all) }
        switch kind {
        case .code, .fence:
            paragraph.firstLineHeadIndent = 14
            paragraph.headIndent = 14
            // Leave the trailing edge free for the transient line-copy control.
            paragraph.tailIndent = -34
            paragraph.lineSpacing = 5
            block(.code)
            result.addAttributes([.font: fixed, .foregroundColor: colors.text], range: all)
            if kind == .fence {
                let prefix = text.prefix { $0 == "`" || $0 == "~" || $0 == " " }
                if active {
                    marker(line, in: result, active: true)
                } else if prefix.count == text.count {
                    reserve(27)
                } else {
                    paragraph.minimumLineHeight = max(31, size * 1.65)
                    marker(NSRange(location: 0, length: prefix.utf16.count), in: result, active: false)
                    result.addAttributes(
                        [
                            .font: view.typography.fixed(size * 0.76, weight: .medium),
                            .foregroundColor: colors.accent,
                        ], range: all)
                    let language = NSRange(location: prefix.utf16.count, length: line.length - prefix.utf16.count)
                    result.addAttributes(
                        [.backgroundColor: colors.inline, .moyeCodeLanguage: true], range: language)
                }
            }
            return result
        case .table(let span, let alignments):
            if active || width / CGFloat(alignments.count) < 48 {
                result.addAttributes([.font: fixed, .foregroundColor: colors.detail], range: all)
                return result
            }
            if index == span.lowerBound + 1 {
                reserve(1)
            } else {
                let row = LiveTableRow(
                    text: text, alignments: alignments, width: width, header: index == span.lowerBound,
                    size: size, cellText: tableCell)
                block(.table(row))
                reserve(row.height)
            }
            return result
        case .body: break
        }
        guard !text.isEmpty else {
            // Keep blank-line caret targets while avoiding double paragraph spacing.
            if !active {
                paragraph.lineSpacing = 0
                paragraph.maximumLineHeight = max(9, size * 0.72)
            }
            return result
        }
        var offset = 0
        var font = view.baseFont
        if let match = Self.heading.firstMatch(in: text, range: line) {
            let level = match.range(at: 1).length
            let heading = colors.theme.heading
            let points = max(level == 6 ? 11 : 12, round(size * colors.theme.headingScale(level)))
            font =
                level < 4
                ? view.typography.headline(points, weight: level < 3 ? .bold : .semibold)
                : view.typography.prose(points, weight: colors.theme.literary ? .regular : .medium)
            if heading.tracking > 0 {
                result.addAttribute(.kern, value: font.pointSize * heading.tracking, range: line)
            }
            result.addAttribute(.font, value: font, range: all)
            result.addAttribute(.foregroundColor, value: colors.headingInk(level), range: all)
            let before: CGFloat = level <= 2 ? 0.85 : level == 3 ? 0.55 : 0.22
            paragraph.paragraphSpacingBefore = index > 0 ? round(size * before) : 0
            paragraph.paragraphSpacing = round(size * (level <= 2 ? 0.32 : level == 3 ? 0.22 : 0.12))
            marker(match.range, in: result, active: active)
            offset = match.range.length
        } else if let match = Self.quote.firstMatch(in: text, range: line) {
            result.addAttribute(.foregroundColor, value: colors.detail, range: all)
            // Keep the same vertical rhythm on entering and leaving the quote.
            paragraph.paragraphSpacingBefore = round(size * 0.55)
            paragraph.paragraphSpacing = round(size * 0.22)
            if !active {
                paragraph.firstLineHeadIndent = 18
                paragraph.headIndent = 18
                paragraph.tailIndent = -18
                block(.quote)
            }
            marker(match.range, in: result, active: active)
            offset = match.range.length
        } else if Self.rule.firstMatch(in: text, range: line) != nil {
            if !active {
                block(.rule)
                reserve(24)
            } else {
                marker(line, in: result, active: true)
            }
            return result
        } else if let m = Self.list.firstMatch(in: text, range: line) {
            let prefix = s.substring(with: m.range(at: 2))
            let isTask = m.range(at: 3).location != NSNotFound
            let indent = min(width / 3, CGFloat(m.range(at: 1).length) * size * 0.55)
            if !active && (isTask || prefix.count == 1) {
                paragraph.firstLineHeadIndent = indent + size * 1.55
                paragraph.headIndent = paragraph.firstLineHeadIndent
                if isTask {
                    let checked = s.substring(with: m.range(at: 3)) != " "
                    block(.task(checked, indent))
                    if checked {
                        result.addAttributes(
                            [
                                .foregroundColor: colors.detail,
                                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                            ],
                            range: NSRange(location: m.range.length, length: s.length - m.range.length))
                    }
                } else {
                    block(.bullet(indent))
                }
                marker(m.range, in: result, active: false)
            } else {
                paragraph.headIndent = view.listIndent(s.substring(with: m.range), available: width)
                result.addAttribute(.foregroundColor, value: colors.symbol, range: m.range)
            }
            offset = m.range.length
        } else if !active, let ref = PictureReference(text) {
            let draft = live.pictureDraft.flatMap { $0.line == index ? $0 : nil }
            if let image = draft?.photo ?? LivePhoto(ref.path, folder: live.folder) {
                let target = PictureReference.target(
                    image.size, available: width, preferred: draft?.width ?? ref.width)
                block(.photo(image, target))
                reserve(target.height + 10)
            } else {
                // Keep missing, external or disallowed paths editable and visible.
                result.addAttribute(.foregroundColor, value: colors.detail, range: line)
            }
            return result
        }
        if offset < s.length {
            inline(s.substring(from: offset), into: result, offset: offset, font: font, active: active)
        }
        return result
    }

    func tableCell(_ text: String, font: NSFont, paragraph: NSParagraphStyle) -> NSAttributedString {
        let source = NSMutableAttributedString(
            string: text, attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: colors.text])
        inline(text, into: source, offset: 0, font: font, active: false)
        // Table cells are drawn independently of the editor's layout manager.
        let visible = NSMutableAttributedString()
        source.enumerateAttribute(.moyeHidden, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            if value == nil { visible.append(source.attributedSubstring(from: range)) }
        }
        return visible
    }

    private func inline(
        _ text: String, into result: NSMutableAttributedString, offset: Int, font: NSFont,
        active: Bool, inLink: Bool = false
    ) {
        guard text.rangeOfCharacter(from: Self.inlineTokens) != nil || text.contains("://"),
            let parsed = try? AttributedString(markdown: text, options: Self.inlineOptions)
        else { return }
        // Foundation's source columns are 1-based UTF-8 bytes with inclusive ends.
        // Convert at scalar boundaries; never use byte offsets to edit NSString.
        let bytes = text.utf8
        let raw = text as NSString
        func mapped(_ position: AttributedString.MarkdownSourcePosition?) -> NSRange? {
            guard let position, position.startColumn > 0, position.endColumn >= position.startColumn,
                let start = bytes.index(
                    bytes.startIndex, offsetBy: position.startColumn - 1, limitedBy: bytes.endIndex),
                let end = bytes.index(bytes.startIndex, offsetBy: position.endColumn, limitedBy: bytes.endIndex),
                let from = start.samePosition(in: text.utf16), let to = end.samePosition(in: text.utf16)
            else { return nil }
            let lo = from.utf16Offset(in: text)
            return NSRange(location: lo, length: to.utf16Offset(in: text) - lo)
        }
        var cursor = offset
        var gaps = [NSRange]()
        for run in parsed.runs {
            // An automatically detected URL can have no position, or overlap
            // its neighbouring run. Match that visible text literally instead.
            let value = String(parsed[run.range].characters)
            let next = cursor - offset
            let local: NSRange
            if let span = mapped(run.markdownSourcePosition), span.location >= next {
                let written = raw.substring(with: span)
                if written != value && (written.hasPrefix(value) || written.contains("://")) {
                    local = raw.range(
                        of: value, options: .literal, range: NSRange(location: next, length: raw.length - next))
                } else {
                    local = span
                }
            } else {
                local = raw.range(
                    of: value, options: .literal, range: NSRange(location: next, length: raw.length - next))
            }
            guard local.location != NSNotFound, local.length > 0 else { return }
            let lo = offset + local.location
            let hi = offset + NSMaxRange(local)
            if lo > cursor { gaps.append(NSRange(location: cursor, length: lo - cursor)) }
            cursor = hi
            let range = NSRange(location: lo, length: hi - lo)
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.stronglyEmphasized) {
                result.addAttribute(
                    .font, value: view.typography.prose(font.pointSize, weight: .bold), range: range)
            }
            if intent.contains(.emphasized) { result.addAttribute(.obliqueness, value: 0.18, range: range) }
            if intent.contains(.strikethrough) {
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if intent.contains(.code) {
                result.addAttributes(
                    [
                        .font: fixed, .foregroundColor: colors.code,
                        .backgroundColor: colors.inline,
                    ], range: range)
            }
            if run.link != nil || run.imageURL != nil {
                result.addAttributes(
                    [.foregroundColor: colors.accent, .underlineStyle: NSUnderlineStyle.single.rawValue],
                    range: range)
                let label = raw.substring(with: local)
                if !inLink && label != value {
                    inline(label, into: result, offset: lo, font: font, active: active, inLink: true)
                }
            }
        }
        guard cursor > offset else { return }
        let end = offset + text.utf16.count
        if cursor < end { gaps.append(NSRange(location: cursor, length: end - cursor)) }
        for gap in gaps {
            let syntax = raw.substring(with: NSRange(location: gap.location - offset, length: gap.length))
            // An imprecise source map must never make ordinary text disappear.
            if syntax.contains("](") || syntax.allSatisfy({ "*_~`[]!<>".contains($0) }) {
                marker(gap, in: result, active: active)
            }
        }
    }
}

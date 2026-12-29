import AppKit

private let sourceHeading = NSAttributedString.Key("Moye.sourceHeading")
private let sourceList = NSAttributedString.Key("Moye.sourceList")

extension WritingView {
    /// Use the renderer's actual headings, not a second approximation that
    /// would also style comments inside fenced code. Keep one point size for
    /// source columns. The font weight, ink and paragraph rhythm do the work.
    func styleSourceHeadings(_ headings: [Heading], lines: Lines) {
        guard !live.enabled, !hasMarkedText(), let storage = textStorage,
            storage.length == lines.length, storage.length > 0
        else { return }
        var desired = [NSRange: Int]()
        var previous: NSRange?
        for heading in headings where !heading.embedded && (0..<lines.count).contains(heading.line) {
            let start = lines.start(heading.line)
            var range = NSRange(location: start, length: lines.start(heading.line + 1) - start)
            guard range.length > 0 else { continue }
            // TextKit coalesces adjacent runs of the same level.
            if let previous, NSMaxRange(previous) == start, desired[previous] == heading.level {
                desired.removeValue(forKey: previous)
                range = NSUnionRange(previous, range)
            }
            desired[range] = heading.level
            previous = range
        }
        // Use the parser's item starts. A line such as "- foo" in a code
        // fence or an indented literal must never gain a hanging indent.
        var indents = sourceIndents(lines: lines, text: storage.string as NSString)
        var obsoleteLists = [NSRange]()
        storage.enumerateAttribute(sourceList, in: NSRange(location: 0, length: storage.length)) {
            value, range, _ in
            guard let width = value as? CGFloat else { return }
            if indents[range] == width { indents.removeValue(forKey: range) } else { obsoleteLists.append(range) }
        }
        var obsolete = [NSRange]()
        storage.enumerateAttribute(sourceHeading, in: NSRange(location: 0, length: storage.length)) {
            value, range, _ in
            guard let level = value as? Int else { return }
            if desired[range] == level { desired.removeValue(forKey: range) } else { obsolete.append(range) }
        }
        guard !obsolete.isEmpty || !desired.isEmpty || !indents.isEmpty || !obsoleteLists.isEmpty else { return }
        storage.beginEditing()
        for range in obsoleteLists {
            storage.removeAttribute(sourceList, range: range)
            storage.addAttribute(.paragraphStyle, value: paragraph, range: range)
        }
        let normal = base
        for range in obsolete {
            storage.removeAttribute(sourceHeading, range: range)
            storage.addAttributes(normal, range: range)
        }
        var styles = [Int: [NSAttributedString.Key: Any]]()
        for (range, level) in desired {
            if styles[level] == nil {
                let para = paragraph.mutableCopy() as! NSMutableParagraphStyle
                let extra: CGFloat = level <= 2 ? 0.49 : level == 3 ? 0.28 : 0.06
                para.paragraphSpacingBefore = round(fontSize * extra)
                let weight: NSFont.Weight = level <= 2 ? .bold : level == 3 ? .semibold : .regular
                let face =
                    mono ? typography.fixed(fontSize, weight: weight) : typography.prose(fontSize, weight: weight)
                styles[level] = [
                    sourceHeading: level, .font: face, .foregroundColor: palette.headingInk(level),
                    .paragraphStyle: para,
                ]
            }
            if let attrs = styles[level] { storage.addAttributes(attrs, range: range) }
        }
        var hangs = [CGFloat: NSParagraphStyle]()
        for (range, indent) in indents {
            if hangs[indent] == nil {
                let style = paragraph.mutableCopy() as! NSMutableParagraphStyle
                style.headIndent = indent
                hangs[indent] = style
            }
            if let style = hangs[indent] {
                storage.addAttributes([.paragraphStyle: style, sourceList: indent], range: range)
            }
        }
        storage.endEditing()
        typingAttributes = base
        updateLineBand()
    }

    private func sourceIndents(lines: Lines, text: NSString) -> [NSRange: CGFloat] {
        guard let owner = delegate as? Workspace, !owner.listLines.isEmpty else { return [:] }
        let available = max(1, textContainer?.containerSize.width ?? bounds.width)
        var desired = [NSRange: CGFloat]()
        var previous: NSRange?
        var cache = [String: CGFloat]()
        for index in owner.listLines where index >= 0 && index < lines.count {
            var range = lines.range(index)
            // Measure only the prefix, never a full long paragraph.
            let start = text.substring(with: NSRange(location: range.location, length: min(128, range.length)))
            guard let marker = LiveStyle.list.firstMatch(
                in: start, range: NSRange(location: 0, length: (start as NSString).length))
            else { continue }
            let prefix = (start as NSString).substring(with: marker.range)
            let width = cache[prefix] ?? listIndent(prefix, available: available)
            cache[prefix] = width
            range.length = lines.start(index + 1) - range.location
            if let previous, NSMaxRange(previous) == range.location, desired[previous] == width {
                desired.removeValue(forKey: previous)
                range = NSUnionRange(previous, range)
            }
            desired[range] = width
            previous = range
        }
        return desired
    }

    func listIndent(_ prefix: String, available: CGFloat) -> CGFloat {
        let tab = max(1, paragraph.defaultTabInterval)
        let attrs: [NSAttributedString.Key: Any] = [.font: baseFont]
        var advance: CGFloat = 0
        for (i, part) in prefix.components(separatedBy: "\t").enumerated() {
            if i > 0 { advance = (floor(advance / tab) + 1) * tab }
            advance += (part as NSString).size(withAttributes: attrs).width
        }
        // Preserve a usable text column at large sizes and deep nesting.
        return min(advance, max(0, min(available * 0.58, available - 4 * fontSize)))
    }

    func isBlankItem(_ range: NSRange) -> Bool {
        guard range.length > 0, range.length <= 128, let storage = textStorage,
            NSMaxRange(range) <= storage.length else { return false }
        let value = (storage.string as NSString).substring(with: range)
        let line = value.trimmingCharacters(in: .whitespaces)
        if line == "-" || line == "+" || line == "*" { return true }
        guard let last = line.last, last == "." || last == ")" else { return false }
        return (2...10).contains(line.count) && line.dropLast().allSatisfy { $0.isASCII && $0.isNumber }
    }
}

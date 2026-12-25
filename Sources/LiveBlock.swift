import AppKit

/// Only multiline constructs need document-wide context. Inline parsing and
/// presentation can be limited to changed or newly visible paragraphs.
enum LiveBlock: Equatable {
    case body, code, fence
    case table(Range<Int>, [NSTextAlignment])

    private static let fencePattern = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})(.*)$"#)
    private static let divider = try! NSRegularExpression(pattern: #"^:?-+:?$"#)
    private static let pipe = try! NSRegularExpression(pattern: #"(?<!\\)\|"#)

    static func cells(_ source: String) -> [String] {
        var text = source.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        let split = pipe.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "\u{0}")
        return split.components(separatedBy: "\u{0}").map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|")
        }
    }

    static func parse(_ source: NSString, lines: Lines) -> [Int: LiveBlock] {
        var blocks = [Int: LiveBlock]()
        var fence: String?
        var i = 0
        while i < lines.count {
            defer { i += 1 }
            let range = lines.range(i)
            var pos = range.location
            while pos < NSMaxRange(range), pos - range.location < 3, source.character(at: pos) == 32 { pos += 1 }
            let head = pos < NSMaxRange(range) ? source.character(at: pos) : 0
            if head == 96 || head == 126 {
                let line = source.substring(with: range)
                if let m = fencePattern.firstMatch(in: line, range: NSRange(location: 0, length: range.length)) {
                    let token = (line as NSString).substring(with: m.range(at: 1))
                    let rest = (line as NSString).substring(with: m.range(at: 2))
                    if let opening = fence {
                        if token.hasPrefix(opening), rest.trimmingCharacters(in: .whitespaces).isEmpty {
                            fence = nil
                            blocks[i] = .fence
                            continue
                        }
                    } else if token.first == "~" || !rest.contains("`") {
                        fence = token
                        blocks[i] = .fence
                        continue
                    }
                }
            }
            if fence != nil {
                blocks[i] = .code
                continue
            }
            guard i > 0, blocks[i - 1] == nil, head == 124 || head == 45 || head == 58,
                source.range(of: "|", options: .literal, range: range).location != NSNotFound,
                source.range(of: "|", options: .literal, range: lines.range(i - 1)).location != NSNotFound
            else { continue }
            let columns = cells(source.substring(with: range))
            guard !columns.isEmpty, columns.count <= MarkdownTable.maxColumns,
                columns.allSatisfy({
                    divider.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil
                }), cells(source.substring(with: lines.range(i - 1))).count == columns.count
            else { continue }
            let alignments: [NSTextAlignment] = columns.map {
                $0.hasSuffix(":") ? ($0.hasPrefix(":") ? .center : .right) : .left
            }
            var end = i + 1
            while end < lines.count {
                let line = source.substring(with: lines.range(end))
                if !line.contains("|") || cells(line).count > columns.count { break }
                end += 1
            }
            let span = (i - 1)..<end
            for row in span { blocks[row] = .table(span, alignments) }
            i = end - 1
        }
        return blocks
    }
}

import Foundation

/// Row zero is the Markdown header. The separator is column metadata, never a
/// data row. Individual edits replace one row. Structural edits replace the block.
struct MarkdownTable: Equatable {
    static let maxColumns = 128
    static let maxCells = 100_000
    var rows: [[String]]
    var rules: [String]
    var indentation = ""
    var width: Int { rules.count }
    var height: Int { rows.count }

    static var empty: Self {
        Self(rows: [["", ""], ["", ""]], rules: ["---", "---"])
    }

    struct Source {
        let grid: MarkdownTable
        let span: Range<Int>
        let range: NSRange
        func row(for line: Int) -> Int { max(0, line - span.lowerBound - 1) }

        func column(in text: NSString, line: NSRange, caret: Int) -> Int {
            let end = min(NSMaxRange(line), max(line.location, caret))
            var first = true
            var column = 0
            for i in line.location..<end {
                let ch = text.character(at: i)
                if first && (ch == 32 || ch == 9) { continue }
                if ch == 124 && !first && text.character(at: i - 1) != 92 { column += 1 }
                first = false
            }
            return min(column, grid.width - 1)
        }
        func cellRange(in text: NSString, line: NSRange, column: Int) -> NSRange {
            let end = NSMaxRange(line)
            let target = max(0, min(column, grid.width - 1))
            func blank(_ i: Int) -> Bool { text.character(at: i) == 32 || text.character(at: i) == 9 }
            var start = line.location
            while start < end, blank(start) { start += 1 }
            if start < end, text.character(at: start) == 124 { start += 1 }
            var col = 0
            for i in start...end {
                guard i == end || (text.character(at: i) == 124 && (i == start || text.character(at: i - 1) != 92))
                else { continue }
                if col == target {
                    var stop = i
                    while start < stop, blank(start) { start += 1 }
                    while stop > start, blank(stop - 1) { stop -= 1 }
                    return NSRange(location: start, length: stop - start)
                }
                start = i + 1
                col += 1
            }
            return NSRange(location: end, length: 0)
        }
    }
    static func source(_ text: NSString, lines: Lines, line: Int) -> Source? {
        guard text.length == lines.length, line >= 0, line < lines.count,
            case .table(let span, _) = LiveBlock.parse(text, lines: lines)[line],
            span.count >= 2
        else { return nil }
        func raw(_ i: Int) -> String { text.substring(with: lines.range(i)) }
        let rules = LiveBlock.cells(raw(span.lowerBound + 1))
        guard !rules.isEmpty, rules.count <= maxColumns, (span.count - 1) * rules.count <= maxCells else {
            return nil
        }
        var rows = [[String]]()
        for i in span where i != span.lowerBound + 1 {
            let cells = LiveBlock.cells(raw(i))
            guard cells.count <= rules.count else { return nil }
            rows.append(cells + Array(repeating: "", count: rules.count - cells.count))
        }
        let indent = raw(span.lowerBound).prefix { $0 == " " || $0 == "\t" }
        let range = NSUnionRange(lines.range(span.lowerBound), lines.range(span.upperBound - 1))
        return Source(grid: Self(rows: rows, rules: rules, indentation: String(indent)), span: span, range: range)
    }

    func encodedRow(_ values: [String]) -> String {
        let content = values.map {
            $0.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\r\n", with: "&#10;")
                .replacingOccurrences(of: "\n", with: "&#10;")
                .replacingOccurrences(of: "\r", with: "&#10;")
                .replacingOccurrences(of: "\t", with: "&#9;")
        }
        return indentation + "| " + content.joined(separator: " | ") + " |"
    }
    var markdown: String {
        var output = rows.map(encodedRow)
        output.insert(encodedRow(rules), at: 1)
        return output.joined(separator: "\n")
    }

    mutating func insertRow(after row: Int) {
        guard rows.indices.contains(row), (height + 1) * width <= Self.maxCells else { return }
        rows.insert(Array(repeating: "", count: width), at: row + 1)
    }
    mutating func insertColumn(after column: Int) {
        guard rules.indices.contains(column), width < Self.maxColumns, (width + 1) * height <= Self.maxCells else {
            return
        }
        rules.insert("---", at: column + 1)
        for i in rows.indices { rows[i].insert("", at: column + 1) }
    }
    mutating func removeRow(_ row: Int) {
        guard row > 0, rows.indices.contains(row) else { return }
        rows.remove(at: row)
    }
    mutating func removeColumn(_ column: Int) {
        guard width > 1, rules.indices.contains(column) else { return }
        rules.remove(at: column)
        for i in rows.indices { rows[i].remove(at: column) }
    }

    /// Parse tab-separated clipboard data, including Excel's quoted cells,
    /// escaped quotes, embedded newlines, trailing empty cells and CRLF.
    static func clipboard(_ text: String) -> [[String]]? {
        guard text.utf8.count <= 4_000_000, !text.contains("\0") else { return nil }
        let value = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result = [[String]]()
        var row = [String]()
        var field = ""
        var index = value.startIndex
        var quoted = false
        var atStart = true
        var count = 0
        while index < value.endIndex {
            let c = value[index]
            value.formIndex(after: &index)
            if quoted {
                if c != "\"" {
                    field.append(c)
                } else if index < value.endIndex && value[index] == "\"" {
                    field.append("\"")
                    value.formIndex(after: &index)
                } else {
                    quoted = false
                }
            } else if atStart && c == "\"" {
                quoted = true
                atStart = false
            } else if c == "\t" || c == "\n" {
                row.append(field)
                count += 1
                guard count <= maxCells, row.count <= maxColumns else { return nil }
                field = ""
                atStart = true
                if c == "\n" {
                    result.append(row)
                    row = []
                }
            } else {
                field.append(c)
                atStart = false
            }
        }
        guard !quoted else { return nil }
        if !value.hasSuffix("\n") {
            row.append(field)
            guard row.count <= maxColumns, count < maxCells else { return nil }
            result.append(row)
        }
        return result.isEmpty ? nil : result
    }

    @discardableResult mutating func paste(_ text: String, row: Int, column: Int) -> Bool {
        guard rows.indices.contains(row), rules.indices.contains(column),
            let incoming = Self.clipboard(text)
        else { return false }
        let columns = max(width, column + (incoming.map(\.count).max() ?? 0))
        let total = max(height, row + incoming.count)
        guard columns <= Self.maxColumns, total * columns <= Self.maxCells else { return false }
        if columns > width {
            let more = columns - width
            rules += Array(repeating: "---", count: more)
            for i in rows.indices { rows[i] += Array(repeating: "", count: more) }
        }
        while height < total { rows.append(Array(repeating: "", count: columns)) }
        for (i, data) in incoming.enumerated() {
            for (j, value) in data.enumerated() { rows[row + i][column + j] = value }
        }
        return true
    }
}

import Foundation

struct TextFile {
    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { "无法读取此文稿。请确认它是 UTF-8 或带字节序标记的 UTF-16 文本。" }
    }
    var text = ""
    var eol = "\n"
    var encoding = String.Encoding.utf8
    var bom = Data()

    init() {}
    init(data: Data) throws {
        if data.starts(with: [0xFF, 0xFE]) {
            encoding = .utf16LittleEndian
            bom = data.prefix(2)
        } else if data.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16BigEndian
            bom = data.prefix(2)
        } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            bom = data.prefix(3)
        }
        guard let s = String(data: data.dropFirst(bom.count), encoding: encoding), !s.contains("\0") else {
            throw Failure.unsupported
        }
        if s.contains("\r\n") { eol = "\r\n" } else if s.contains("\r") { eol = "\r" }
        text = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    func encode() throws -> Data {
        let value = eol == "\n" ? text : text.replacingOccurrences(of: "\n", with: eol)
        guard let bytes = value.data(using: encoding) else { throw Failure.unsupported }
        return bom + bytes
    }
}

struct Lines {
    private(set) var starts = [0]
    private(set) var length: Int
    var count: Int { starts.count }
    var usesViewport: Bool { length > 30000 || count > 800 }
    init(_ s: String) {
        var position = 0
        for unit in s.utf16 {
            position += 1
            if unit == 10 { starts.append(position) }
        }
        length = position
    }
    /// TextKit supplies a UTF-16 range in the *new* buffer. Only scan that
    /// fragment. A line start belongs to the preceding newline, including
    /// when a selection ends just before the first character of a line.
    mutating func replace(in value: NSString, edited: NSRange, delta: Int) {
        let oldSize = edited.length - delta
        guard edited.location >= 0, edited.location <= value.length, oldSize >= 0,
            edited.length <= value.length - edited.location, length + delta == value.length
        else {
            self = Lines(value as String)
            return
        }
        let lower = index(at: edited.location) + 1
        let upper = index(at: edited.location + oldSize) + 1
        var inserted = [Int]()
        for i in edited.location..<NSMaxRange(edited) where value.character(at: i) == 10 {
            inserted.append(i + 1)
        }
        if delta != 0 {
            for i in upper..<starts.count { starts[i] += delta }
        }
        if upper != lower || !inserted.isEmpty {
            starts.replaceSubrange(lower..<upper, with: inserted)
        }
        length = value.length
    }
    func index(at offset: Int) -> Int {
        var lo = 0
        var hi = count
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid }
        }
        return lo
    }
    func start(_ i: Int) -> Int {
        i < count ? starts[max(0, i)] : length
    }
    func range(_ i: Int) -> NSRange {
        NSRange(location: start(i), length: max(0, start(i + 1) - start(i) - (i + 1 < count ? 1 : 0)))
    }
}

enum Edit {
    case wrap(String, String, String)
    case header(Int)
    case prefix(String)
    case link, code, table, rule, newline, indent, outdent, toggleTask
}

struct Change {
    let range: NSRange
    let value: String
    let selected: NSRange
    init(_ range: NSRange, _ value: String, _ offset: Int? = nil, _ length: Int = 0) {
        self.range = range
        self.value = value
        selected = NSRange(location: range.location + (offset ?? value.utf16.count), length: length)
    }

    static func make(_ edit: Edit, in source: String, selection sel: NSRange) -> Change? {
        let s = source as NSString
        guard sel.location != NSNotFound, sel.location >= 0, NSMaxRange(sel) <= s.length else { return nil }
        let chosen = s.substring(with: sel)
        var range = s.lineRange(for: sel)
        if range.length > 0, s.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let block = s.substring(with: range)
        switch edit {
        case .wrap(let a, let b, let placeholder):
            let left = a.utf16.count
            let right = b.utf16.count
            if sel.location >= left, NSMaxRange(sel) + right <= s.length,
                s.substring(with: NSRange(location: sel.location - left, length: left)) == a,
                s.substring(with: NSRange(location: NSMaxRange(sel), length: right)) == b
            {
                return Change(
                    NSRange(location: sel.location - left, length: left + sel.length + right), chosen, 0, sel.length
                )
            }
            if chosen.hasPrefix(a), chosen.hasSuffix(b), sel.length >= left + right {
                let inner = (chosen as NSString).substring(
                    with: NSRange(location: left, length: sel.length - left - right))
                return Change(sel, inner, 0, inner.utf16.count)
            }
            let value = chosen.isEmpty ? placeholder : chosen
            return Change(sel, a + value + b, left, value.utf16.count)
        case .link:
            let label = chosen.isEmpty ? "链接文字" : chosen
            return Change(sel, "[\(label)](https://)", label.utf16.count + 3, 8)
        case .code, .table, .rule:
            let before = sel.location > 0 && s.character(at: sel.location - 1) != 10 ? "\n\n" : ""
            let after = NSMaxRange(sel) < s.length && s.character(at: NSMaxRange(sel)) != 10 ? "\n\n" : "\n"
            switch edit {
            case .code:
                let body = chosen.isEmpty ? "代码" : chosen
                return Change(
                    sel, before + "```\n" + body + "\n```" + after, before.utf16.count + 4, body.utf16.count)
            case .table:
                return Change(
                    sel, before + "| 项目 | 说明 |\n| --- | --- |\n| 内容 | 内容 |" + after, before.utf16.count + 2, 2)
            default: return Change(sel, before + "---\n" + after)
            }
        case .newline:
            guard sel.length == 0, sel.location >= range.location else { return nil }
            let line =
                s.substring(with: NSRange(location: range.location, length: sel.location - range.location))
                as NSString
            let re = try! NSRegularExpression(pattern: #"^(\s*)([-*+] \[[xX ]\] |[-*+] |\d{1,8}[.)] |> )(.*)$"#)
            guard let m = re.firstMatch(in: line as String, range: NSRange(location: 0, length: line.length)) else {
                return nil
            }
            let indent = line.substring(with: m.range(at: 1))
            let marker = line.substring(with: m.range(at: 2))
            if line.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces).isEmpty {
                guard sel.location == NSMaxRange(range) else { return nil }
                return Change(range, "")
            }
            var next = marker
            if let n = Int(marker.dropLast(2)) { next = String(n + 1) + String(marker.suffix(2)) }
            if marker.contains("[") { next = String(marker.prefix(2)) + "[ ] " }
            return Change(sel, "\n" + indent + next)
        case .toggleTask:
            guard
                let match = block.range(
                    of: #"^\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[[ xX]\]"#, options: .regularExpression)
            else { return nil }
            let offset = range.location + NSRange(match, in: block).length - 2
            return Change(NSRange(location: offset, length: 1), s.character(at: offset) == 32 ? "x" : " ")
        case .header, .prefix, .indent, .outdent:
            let lines = block.components(separatedBy: "\n")
            let remove: Bool
            if case .prefix(let p) = edit { remove = lines.allSatisfy { $0.hasPrefix(p) } } else { remove = false }
            let result = lines.enumerated().map { i, line -> String in
                switch edit {
                case .header(let level):
                    let clean = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                    return (level > 0 ? String(repeating: "#", count: level) + " " : "") + clean
                case .indent: return "    " + line
                case .outdent:
                    return line.replacingOccurrences(of: #"^( {1,4}|\t)"#, with: "", options: .regularExpression)
                case .prefix(let p):
                    if remove { return String(line.dropFirst(p.count)) }
                    return (p == "1. " ? "\(i+1). " : p) + line
                default: return line
                }
            }.joined(separator: "\n")
            let n = result.utf16.count
            if sel.length == 0 {
                return Change(range, result, min(n, max(0, sel.location - range.location + n - range.length)))
            }
            return Change(range, result, 0, n)
        }
    }
}

enum LocalFiles {
    static let imageTypes = [
        "png": "png", "jpg": "jpeg", "jpeg": "jpeg", "webp": "webp", "gif": "gif", "avif": "avif",
    ]
    static func resolve(_ raw: String, in folder: URL, extensions: Set<String>) -> URL? {
        guard let path = raw.removingPercentEncoding, !path.hasPrefix("/"), !path.contains(":"),
            !path.contains("\0"),
            !path.split(separator: "/").contains(where: { $0.first == "." && $0 != "." })
        else { return nil }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let url = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/"), extensions.contains(url.pathExtension.lowercased()),
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return nil }
        return url
    }
    static func image(_ path: String, in folder: URL) -> String? {
        guard let url = resolve(path, in: folder, extensions: Set(imageTypes.keys)),
            let kind = imageTypes[url.pathExtension.lowercased()],
            let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16 * 1024 * 1024,
            let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { return nil }
        return "data:image/\(kind);base64," + data.base64EncodedString()
    }
}

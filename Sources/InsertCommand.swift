import Foundation

struct InsertCommand: Equatable {
    enum Kind: Equatable {
        case table, code, task, quote, rule, bullet, ordered, link, image
        case heading(Int)
    }
    let kind: Kind
    let title: String
    let symbol: String
    let hint: String
    let aliases: [String]
    init(_ kind: Kind, _ title: String, _ symbol: String, _ hint: String, _ aliases: String) {
        self.kind = kind
        self.title = title
        self.symbol = symbol
        self.hint = hint
        self.aliases = aliases.split(separator: " ").map(String.init)
    }
    static let all: [Self] =
        [
            Self(.table, "表格", "tablecells", "⇧⌘T", "table grid biaoge bg 表 excel"),
            Self(.code, "代码块", "chevron.left.forwardslash.chevron.right", "⇧⌘C", "code fence daima dmk 代码"),
            Self(.task, "任务列表", "checklist", "⇧⌘L", "todo task checkbox renwu daiban 清单 任务 待办"),
            Self(.quote, "引用", "text.quote", ">", "quote blockquote yinyong yy 引用块"),
            Self(.rule, "分隔线", "minus", "---", "divider hr line rule fengexian fgx 水平线 分割线"),
            Self(.bullet, "无序列表", "list.bullet", "-", "list bullet ul wuxu wxlb 列表"),
            Self(.ordered, "有序列表", "list.number", "1.", "number ordered ol youxu yxlb 序号 编号"),
            Self(.link, "链接", "link", "⌘K", "link url lianjie lj 超链接"),
            Self(.image, "图片", "photo", "![]()", "image img photo tupian tp 照片"),
        ]
        + ["一", "二", "三", "四", "五", "六"].enumerated().map { i, n in
            Self(
                .heading(i + 1), n + "级标题", "textformat.size", String(repeating: "#", count: i + 1),
                "h\(i+1) title heading heading\(i+1) 标题\(i+1) biaoti bt\(i+1)")
        }

    struct Request: Equatable {
        let range: NSRange
        let query: String
        var rows = 3, columns = 3
        var language = ""
        var matches = [InsertCommand]()
        var specified = false
        static func parse(_ text: NSString, lines: Lines, selection: NSRange) -> Self? {
            guard selection.length == 0, selection.location <= lines.length, text.length == lines.length else {
                return nil
            }
            let line = lines.index(at: selection.location)
            let range = lines.range(line)
            guard (1...60).contains(range.length), NSMaxRange(range) == selection.location else { return nil }
            let raw = text.substring(with: range)
            let leading = raw.prefix(while: { $0 == " " })
            let command = raw.dropFirst(leading.count)
            guard leading.count < 4, command.first == "/" || command.first == "／" else { return nil }
            let query = String(command.dropFirst()).folding(
                options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")
            )
            .trimmingCharacters(in: .whitespaces)
            guard !query.contains("/"), !query.contains("\\") else { return nil }
            var result = Self(range: range, query: query)
            let compact = query.replacingOccurrences(of: " ", with: "")
            let delimiters = CharacterSet(charactersIn: "xX×*")
            for prefix in ["table", "表格", "biaoge", "bg", "表", ""] where compact.hasPrefix(prefix) {
                let rest = String(compact.dropFirst(prefix.count))
                guard rest.first?.isNumber == true else { continue }
                let parts = rest.components(separatedBy: delimiters)
                guard parts.count <= 2, let rows = Int(parts[0]), rows > 0, rows <= 1000 else { return nil }
                let columns = parts.count == 2 && !parts[1].isEmpty ? (Int(parts[1]) ?? 0) : 3
                guard (1...MarkdownTable.maxColumns).contains(columns), rows * columns <= MarkdownTable.maxCells
                else { return nil }
                result.rows = rows
                result.columns = columns
                result.specified = true
                result.matches = all.filter { $0.kind == .table }
                return result
            }
            for prefix in ["code ", "代码块 ", "代码 "] where query.hasPrefix(prefix) {
                let lang = String(query.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                guard lang.range(of: #"^[a-z0-9_#+.\-]{1,32}$"#, options: .regularExpression) != nil else {
                    return nil
                }
                result.language = lang
                result.matches = all.filter { $0.kind == .code }
                return result
            }
            result.matches = all.filter { item in
                query.isEmpty || item.title.contains(query) || item.aliases.contains(where: { $0.hasPrefix(query) })
                    || item.hint == query
            }
            if !query.isEmpty, result.matches.isEmpty,
                let language = CodeLanguage.choices.first(where: { $0.matches(query) })
            {
                result.language = language.id
                result.matches = all.filter { $0.kind == .code }
            }
            return result
        }
    }

    func change(_ request: Request, in text: NSString) -> Change {
        let range = request.range
        func placeholder(_ value: String, _ selection: String) -> Change {
            let r = (value as NSString).range(of: selection)
            return Change(range, value, r.location, r.length)
        }
        let before = range.location > 1 && text.character(at: range.location - 2) != 10 ? "\n" : ""
        let end = NSMaxRange(range)
        let after = end == text.length || (end + 1 < text.length && text.character(at: end + 1) != 10) ? "\n" : ""
        switch kind {
        case .table:
            let cells = Array(repeating: "", count: request.columns)
            let table = MarkdownTable(
                rows: Array(repeating: cells, count: request.rows),
                rules: Array(repeating: "---", count: request.columns))
            return Change(range, before + table.markdown + after, before.utf16.count + 2)
        case .code:
            let prefix = before + "```" + request.language + "\n"
            return Change(range, prefix + "\n```" + after, prefix.utf16.count)
        case .task: return Change(range, "- [ ] ")
        case .quote: return Change(range, "> ")
        case .rule: return Change(range, before + "---\n")
        case .bullet: return Change(range, "- ")
        case .ordered: return Change(range, "1. ")
        case .heading(let n): return Change(range, String(repeating: "#", count: n) + " ")
        case .image: return placeholder("![图片说明](图片地址)", "图片地址")
        case .link: return placeholder("[链接文字](https://)", "https://")
        }
    }
}

struct CodeLanguage {
    let id: String
    let name: String
    let aliases: [String]
    init(_ id: String, _ name: String, _ aliases: String = "") {
        self.id = id
        self.name = name
        self.aliases = aliases.split(separator: " ").map(String.init)
    }
    func matches(_ token: String) -> Bool {
        id == token || name.lowercased() == token || aliases.contains(token)
    }
    // Only show a shorter way to insert this language. Repeating a lowercase
    // version of its name adds no information to the picker.
    var quickHint: String {
        guard !id.isEmpty, let short = aliases.first(where: { $0.count < name.count && $0.count <= 3 }) else {
            return ""
        }
        return "/" + short
    }
    static let choices = [
        CodeLanguage("", "纯文本", "plain plaintext txt text"),
        CodeLanguage("python", "Python", "py"), CodeLanguage("javascript", "JavaScript", "js jsx"),
        CodeLanguage("typescript", "TypeScript", "ts tsx"), CodeLanguage("swift", "Swift"),
        CodeLanguage("go", "Go", "golang"), CodeLanguage("bash", "Shell", "shell sh zsh"),
        CodeLanguage("sql", "SQL"), CodeLanguage("json", "JSON"), CodeLanguage("yaml", "YAML", "yml"),
        CodeLanguage("html", "HTML"), CodeLanguage("css", "CSS"), CodeLanguage("xml", "XML"),
        CodeLanguage("java", "Java"), CodeLanguage("c", "C"), CodeLanguage("cpp", "C++", "c++"),
        CodeLanguage("rust", "Rust", "rs"), CodeLanguage("csharp", "C#", "cs c#"), CodeLanguage("php", "PHP"),
        CodeLanguage("kotlin", "Kotlin", "kt"), CodeLanguage("ruby", "Ruby", "rb"),
        CodeLanguage("diff", "Diff", "patch"),
        CodeLanguage("markdown", "Markdown", "md"), CodeLanguage("dockerfile", "Dockerfile", "docker"),
        CodeLanguage("lua", "Lua"),
    ]
}

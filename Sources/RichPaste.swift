import AppKit

/// Inspect the clipboard locally. Never display pasted HTML in a web view or
/// ask an attributed-string HTML importer to load external resources.
@MainActor enum RichPaste {
    static let maximum = 4 * 1024 * 1024
    static func markdown(from pb: NSPasteboard) -> String? {
        let plain = pb.string(forType: .string)
        if let data = pb.data(forType: .html), data.count <= maximum,
            let raw = String(data: data, encoding: .utf8) ?? pb.string(forType: .html),
            let output = html(raw), !output.isEmpty
        {
            if output == plain { return nil }
            return output
        }
        if let data = pb.data(forType: .rtf), data.count <= maximum,
            let value = NSAttributedString(rtf: data, documentAttributes: nil)
        {
            return rtf(value)
        }
        return nil
    }

    private static func target(_ url: String) -> String? {
        let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.hasPrefix("//"), !raw.hasPrefix("/"),
            raw.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        if let scheme = URLComponents(string: raw)?.scheme?.lowercased(),
            !["https", "http", "mailto"].contains(scheme)
        {
            return nil
        }
        if raw.contains(":") && !["https://", "http://", "mailto:"].contains(where: raw.lowercased().hasPrefix) {
            return nil
        }
        return raw.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
            .replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
            .replacingOccurrences(of: "\\", with: "%5C")
    }
    private static func decorated(_ text: String, marker: String, link: String? = nil) -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return text }
        let lead = text.prefix(while: \.isWhitespace)
        let tail = text.dropFirst(lead.count + value.count)
        var output = value
        if !marker.isEmpty
            && !(output.hasPrefix(marker) && output.hasSuffix(marker) && output.count > marker.count * 2)
        {
            output = marker + value + String(marker.reversed())
        }
        if let link, let url = target(link) {
            output = "[" + output.replacingOccurrences(of: "]", with: "\\]") + "](" + url + ")"
        }
        return String(lead) + output + String(tail)
    }
    private static func rtf(_ value: NSAttributedString) -> String? {
        var result = ""
        var formatted = false
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attrs, range, _ in
            let text = (value.string as NSString).substring(with: range).replacingOccurrences(
                of: "\u{fffc}", with: "")
            let font = attrs[.font] as? NSFont
            let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
            let marker =
                ((attrs[.strikethroughStyle] as? Int ?? 0) != 0 ? "~~" : "")
                + (traits.contains(.boldFontMask) ? "**" : "") + (traits.contains(.italicFontMask) ? "*" : "")
            let link = (attrs[.link] as? URL)?.absoluteString ?? attrs[.link] as? String
            if !marker.isEmpty || link != nil { formatted = true }
            result += text.components(separatedBy: "\n").map { decorated($0, marker: marker, link: link) }.joined(
                separator: "\n")
        }
        return formatted && !result.isEmpty ? result : nil
    }
    static func html(_ input: String) -> String? {
        guard input.utf8.count <= maximum, !input.contains("\0"),
            input.range(of: "<!ENTITY", options: .caseInsensitive) == nil
        else { return nil }
        var fragment = input
        if let a = input.range(of: "<!--StartFragment-->", options: .caseInsensitive),
            let b = input.range(
                of: "<!--EndFragment-->", options: .caseInsensitive, range: a.upperBound..<input.endIndex)
        {
            fragment = String(input[a.upperBound..<b.lowerBound])
        } else if let start = input.range(of: #"(?i)<body\b[^>]*>"#, options: .regularExpression) {
            let end =
                input.range(of: "</body", options: [.caseInsensitive, .backwards])?.lowerBound ?? input.endIndex
            guard end >= start.upperBound else { return nil }
            fragment = String(input[start.upperBound..<end])
        }
        fragment = fragment.replacingOccurrences(
            of: #"(?is)<(script|style|head|template|iframe|object|noscript|xml)\b[^>]*>.*?</\1\s*>"#, with: "",
            options: .regularExpression
        )
        .replacingOccurrences(
            of: #"(?is)<!--.*?-->|<!DOCTYPE[^>]*>|<\?.*?\?>"#, with: "", options: .regularExpression)
        let markup =
            "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\"></head><body>"
            + fragment + "</body></html>"
        guard
            let doc = try? XMLDocument(
                data: Data(markup.utf8),
                options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]),
            let body = doc.rootElement()?.children?.first(where: { $0.name?.lowercased() == "body" })
        else { return nil }
        var converter = Converter()
        let result = converter.render(body, depth: 0).trimmingCharacters(in: .whitespacesAndNewlines)
        return !converter.tooLarge && converter.semantic && !result.isEmpty ? result : nil
    }

    @MainActor private struct Converter {
        var tooLarge = false
        var semantic = false
        var visited = 0
        private func attr(_ e: XMLElement, _ key: String) -> String {
            e.attribute(forName: key)?.stringValue ?? ""
        }
        private func tidy(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        private func block(_ text: String) -> String {
            let value = tidy(text)
            return value.isEmpty ? "" : value + "\n\n"
        }
        private func fence(_ value: String, minimum: Int) -> String {
            var count = 0
            var maximum = minimum
            for ch in value {
                count = ch == "`" ? count + 1 : 0
                maximum = max(maximum, count + 1)
            }
            return String(repeating: "`", count: maximum)
        }
        private mutating func children(_ element: XMLNode, depth: Int) -> String {
            var result = ""
            for child in element.children ?? [] {
                let value = render(child, depth: depth + 1)
                if value == " " && (result.isEmpty || result.last?.isWhitespace == true) { continue }
                if result.hasSuffix("\n\n") && value.hasPrefix("\n\n") { result.removeLast(2) }
                result += value
                if tooLarge || result.utf8.count > RichPaste.maximum * 3 {
                    tooLarge = true
                    break
                }
            }
            return result
        }
        private mutating func list(_ element: XMLElement, depth: Int, ordered: Bool) -> String {
            var number = max(1, min(Int(attr(element, "start")) ?? 1, 99_999_999))
            var rows = [String]()
            for case let li as XMLElement in element.children ?? [] where li.name?.lowercased() == "li" {
                let marker = ordered ? "\(number). " : "- "
                number += 1
                var parts = [String]()
                for child in li.children ?? [] {
                    let nested = child.name == "ul" || child.name == "ol"
                    let text = render(child, depth: depth + 1)
                    if nested { parts.append("\n" + tidy(text)) } else { parts.append(text) }
                }
                let body = tidy(parts.joined()).split(separator: "\n").map { tidy(String($0)) }.filter {
                    !$0.isEmpty
                }
                if !body.isEmpty {
                    rows.append(marker + body.joined(separator: "\n" + String(repeating: " ", count: marker.count)))
                }
            }
            return block(rows.joined(separator: "\n"))
        }
        private mutating func table(_ element: XMLElement, depth: Int) -> String {
            var rows = [[String]]()
            var rules = [String]()
            var trs = [XMLElement]()
            for case let node as XMLElement in element.children ?? [] {
                if node.name == "tr" { trs.append(node) }
                if ["thead", "tbody", "tfoot"].contains(node.name ?? "") {
                    trs += (node.children ?? []).compactMap { $0.name == "tr" ? $0 as? XMLElement : nil }
                }
            }
            for tr in trs {
                var row = [String]()
                for case let cell as XMLElement in tr.children ?? [] where cell.name == "td" || cell.name == "th" {
                    let content = tidy(children(cell, depth: depth + 1)).split(separator: "\n").joined(
                        separator: " ")
                    let span = min(128, max(1, Int(attr(cell, "colspan")) ?? 1))
                    row.append(content)
                    if span > 1 { row += Array(repeating: "", count: span - 1) }
                    if row.count > MarkdownTable.maxColumns {
                        tooLarge = true
                        return ""
                    }
                    while rules.count < row.count {
                        let style = attr(cell, "align") + " " + attr(cell, "style").lowercased()
                        rules.append(style.contains("center") ? ":---:" : style.contains("right") ? "---:" : "---")
                    }
                }
                if !row.isEmpty { rows.append(row) }
                if rows.count * rules.count > MarkdownTable.maxCells {
                    tooLarge = true
                    return ""
                }
            }
            guard !rows.isEmpty else { return "" }
            for i in rows.indices { rows[i] += Array(repeating: "", count: rules.count - rows[i].count) }
            return block(MarkdownTable(rows: rows, rules: rules).markdown)
        }
        mutating func render(_ node: XMLNode, depth: Int) -> String {
            visited += 1
            if depth > 64 || visited > 100000 {
                tooLarge = true
                return ""
            }
            if node.kind == .text {
                return (node.stringValue ?? "").replacingOccurrences(
                    of: #"[\s\u00a0]+"#, with: " ", options: .regularExpression)
            }
            guard let element = node as? XMLElement else { return "" }
            let tag = (element.name ?? "").lowercased()
            if [
                "script", "style", "head", "img-script", "template", "object", "iframe", "form", "button", "svg",
                "noscript",
            ].contains(tag) {
                return ""
            }
            let style = attr(element, "style").lowercased().replacingOccurrences(of: " ", with: "")
            if style.contains("display:none") || style.contains("visibility:hidden")
                || style.contains("mso-list:ignore")
            {
                return ""
            }
            let cl = attr(element, "class").lowercased()
            switch tag {
            case "br": return "  \n"
            case "hr":
                semantic = true
                return "---\n\n"
            case "pre":
                semantic = true
                let raw = (element.stringValue ?? "").trimmingCharacters(in: .newlines)
                let mark = fence(raw, minimum: 3)
                return block(mark + "\n" + raw + "\n" + mark)
            case "code", "kbd", "samp":
                semantic = true
                let raw = tidy(element.stringValue ?? "")
                let mark = fence(raw, minimum: 1)
                let padding = raw.hasPrefix("`") || raw.hasSuffix("`") ? " " : ""
                return mark + padding + raw + padding + mark
            case "ol", "ul":
                semantic = true
                return list(element, depth: depth, ordered: tag == "ol")
            case "table":
                semantic = true
                return table(element, depth: depth)
            case "img":
                let alt = attr(element, "alt").replacingOccurrences(of: "]", with: "\\]")
                guard let src = RichPaste.target(attr(element, "src")), !src.isEmpty else { return alt }
                semantic = true
                return "![" + alt + "](" + src + ")"
            default: break
            }
            var value = children(element, depth: depth)
            if tag == "a", !attr(element, "href").isEmpty {
                semantic = true
                return RichPaste.decorated(value, marker: "", link: attr(element, "href"))
            }
            if tag == "blockquote" {
                semantic = true
                return block(tidy(value).components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"))
            }
            let level =
                tag.hasPrefix("h")
                ? Int(tag.dropFirst())
                : cl.hasPrefix("msoheading")
                    ? Int(cl.dropFirst("msoheading".count).prefix(1)) : (cl == "msotitle" ? 1 : nil)
            if let level, (1...6).contains(level) {
                semantic = true
                let title = tidy(value)
                return block(String(repeating: "#", count: level) + " " + title)
            }
            if tag == "p" && (cl.contains("msolistparagraph") || style.contains("mso-list:")) {
                semantic = true
                let line = tidy(value)
                let stripped = line.replacingOccurrences(
                    of: #"^(?:[\-•·●○]|\d+[.)、])\s*"#, with: "", options: .regularExpression)
                let ordered = line.first?.isNumber == true
                return (ordered ? "1. " : "- ") + stripped + "\n"
            }
            let bold =
                ["b", "strong"].contains(tag)
                || ["font-weight:bold", "font-weight:700", "font-weight:800", "font-weight:900"].contains(
                    where: style.contains)
            let italic = ["i", "em"].contains(tag) || style.contains("font-style:italic")
            let strike = ["s", "strike", "del"].contains(tag) || style.contains("line-through")
            let marker = (strike ? "~~" : "") + (bold ? "**" : "") + (italic ? "*" : "")
            if !marker.isEmpty {
                semantic = true
                value = RichPaste.decorated(value, marker: marker)
            }
            if ["p", "div", "section", "article", "figure", "figcaption", "address", "header", "footer"].contains(
                tag)
            {
                return block(value)
            }
            return value
        }
    }
}

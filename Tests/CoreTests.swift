import Foundation

@main struct CoreTests {
    static func main() throws {
        var total = 0
        func check(_ result: Bool, _ label: String) {
            guard result else { fatalError("FAIL: " + label) }
            total += 1
        }
        let text = "你好，墨页 🏝️\r\n\r\n**保存**\r\n"
        for (encoding, bom) in [
            (String.Encoding.utf8, [UInt8]()), (.utf8, [0xef, 0xbb, 0xbf]), (.utf16LittleEndian, [0xff, 0xfe]),
            (.utf16BigEndian, [0xfe, 0xff]),
        ] {
            let data = Data(bom) + text.data(using: encoding)!
            let f = try TextFile(data: data)
            check(!f.text.contains("\r"), "normalized")
            check(try f.encode() == data, "byte round trip")
        }
        check((try? TextFile(data: Data([0, 1, 2]))) == nil, "binary refused")
        let lines = Lines("🪶\n一\n")
        check(lines.starts == [0, 3, 5], "UTF16 line starts")
        check(lines.index(at: 4) == 1 && lines.range(2).length == 0, "end")
        func edited(_ s: String, _ op: Edit, _ start: Int? = nil, _ length: Int = 0) -> String {
            let change = Change.make(
                op, in: s, selection: NSRange(location: start ?? s.utf16.count, length: length))!
            let value = (s as NSString).replacingCharacters(in: change.range, with: change.value)
            check(NSMaxRange(change.selected) <= value.utf16.count, "selection bounds")
            return value
        }
        check(edited("🌊海", .wrap("**", "**", ""), 2, 1) == "🌊**海**", "bold")
        check(edited("**海**", .wrap("**", "**", ""), 2, 1) == "海", "unbold")
        check(edited("1. 列表", .newline) == "1. 列表\n2. ", "ordered")
        check(edited("- [x] 写作", .newline) == "- [x] 写作\n- [ ] ", "task return")
        check(edited("- [ ] ", .newline) == "", "empty task")
        check(edited("  - [ ] 你好", .toggleTask) == "  - [x] 你好", "toggle")
        check(edited("## 旧标题", .header(1)) == "# 旧标题", "header")
        check(edited("一\n二\n", .prefix("1. "), 0, 4) == "1. 一\n2. 二\n", "multiline")
        check(edited("中文", .link, 0, 2) == "[中文](https://)", "link")
        var buffer = "🌊\n\n中文\n海边\n"
        var index = Lines(buffer)
        var seed = UInt32(46)
        func random(_ n: Int) -> Int {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return Int(seed) % n
        }
        let inserts = ["", "\n", "\n\n", "🌊", "中\n国", "\t", "📖\n", "a", "e\u{301}"]
        for _ in 0..<700 {
            let start = buffer.index(buffer.startIndex, offsetBy: random(buffer.count + 1))
            let end = buffer.index(start, offsetBy: random(buffer[start...].count + 1))
            let range = NSRange(start..<end, in: buffer)
            let insertion = inserts[random(inserts.count)]
            buffer.replaceSubrange(start..<end, with: insertion)
            let size = insertion.utf16.count
            index.replace(
                in: buffer as NSString, edited: NSRange(location: range.location, length: size),
                delta: size - range.length)
            precondition(index.starts == Lines(buffer).starts && index.length == buffer.utf16.count)
        }
        check(index.starts.first == 0, "700 incremental edits match full UTF-16 scans")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1, 2]).write(to: folder.appendingPathComponent("青 山.png"))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("bad.png"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        for path in ["../a.png", "file:///etc/hosts", "%2e%2e/file.png", "bad.png", "/foo.png", ".abc.png"] {
            check(LocalFiles.image(path, in: folder) == nil, "blocked " + path)
        }
        check(LocalFiles.image("青%20山.png", in: folder) == "data:image/png;base64,AQI=", "image")
        print("PASS: \(total) Swift checks")
    }
}

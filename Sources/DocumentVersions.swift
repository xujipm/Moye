import CryptoKit
import Foundation

/// App-private snapshots are local to a single document path. Do not put the
/// snapshots, document names, or paths in preferences or beside a shared file.
struct DocumentVersions: Sendable {
    enum Kind: String, Sendable {
        case original, saved, automatic, manual, recovery
        var label: String {
            switch self {
            case .original: return "保存前"
            case .saved: return "已保存"
            case .automatic: return "自动保存"
            case .manual: return "手动快照"
            case .recovery: return "恢复前"
            }
        }
    }
    struct Entry: Equatable, Sendable {
        let url: URL
        let date: Date
        let kind: Kind
        let size: Int
        func data() throws -> Data {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, let bytes = values.fileSize,
                bytes <= maxSize
            else { throw CocoaError(.fileReadTooLarge) }
            return try Data(contentsOf: url)
        }
    }
    static let limit = 30
    static let maxSize = 16 * 1024 * 1024
    static let maxBytes = 2 * maxSize
    static let preference = "keepLocalVersions"
    static var enabled: Bool { UserDefaults.standard.object(forKey: preference) as? Bool ?? true }
    private static let io = DispatchQueue(label: "me.xuji.moye.versions", qos: .utility)
    let folder: URL
    init?(_ url: URL?) {
        guard let url, url.isFileURL else { return nil }
        // The final file may not exist yet. Resolve the containing directory
        // separately so the key is identical before and after an atomic save.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let name = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false).path
            .precomposedStringWithCanonicalMapping
        let hash = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        #if INTEGRATION
            let root = URL(
                fileURLWithPath: ProcessInfo.processInfo.environment["MOYE_TEST_PROJECT"]
                    ?? FileManager.default.currentDirectoryPath
            )
            .appendingPathComponent(".build/TestVersions", isDirectory: true)
        #else
            guard
                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            else { return nil }
            let root = support.appendingPathComponent("Moye/Versions", isDirectory: true)
        #endif
        folder = root.appendingPathComponent(hash, isDirectory: true)
    }
    private func entries() throws -> [Entry] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return [] }
        guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil else {
            throw CocoaError(.fileReadNoPermission)
        }
        let items = try fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
        return items.compactMap { url in
            guard url.pathExtension == "snapshot" else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, let time = Int64(parts[0]), let kind = Kind(rawValue: String(parts[1])),
                UUID(uuidString: String(parts[2])) != nil,
                let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]),
                v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize
            else { return nil }
            return Entry(
                url: url, date: Date(timeIntervalSince1970: Double(time) / 1_000_000), kind: kind, size: size)
        }.sorted { $0.date > $1.date }
    }
    func list() throws -> [Entry] { try Self.io.sync { try entries() } }
    private func write(_ data: Data, kind: Kind) throws -> Bool {
        guard data.count <= Self.maxSize else { throw CocoaError(.fileReadTooLarge) }
        let fm = FileManager.default
        let current = try entries()
        if let first = current.first, first.size == data.count, (try? first.data()) == data { return false }
        let perms: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: perms)
        guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        var dir = folder
        try? dir.setResourceValues(attributes)
        let time = max(
            Int64(Date().timeIntervalSince1970 * 1_000_000),
            Int64((current.first?.date.timeIntervalSince1970 ?? 0) * 1_000_000) + 1)
        let url = folder.appendingPathComponent("\(time)_\(kind.rawValue)_\(UUID().uuidString).snapshot")
        try data.write(to: url, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var bytes = data.count
        for (i, entry) in current.enumerated() {
            bytes += entry.size
            if i >= Self.limit - 1 || bytes > Self.maxBytes { try fm.removeItem(at: entry.url) }
        }
        return true
    }
    @discardableResult func store(_ data: Data, kind: Kind) throws -> Bool {
        try Self.io.sync { try write(data, kind: kind) }
    }
    func afterSave(before: Data?, after: Data, automatic: Bool, failed: @escaping @MainActor @Sendable () -> Void) {
        guard Self.enabled else { return }
        Self.io.async {
            do {
                if automatic, let last = try entries().first(where: { $0.kind == .automatic }),
                    Date().timeIntervalSince(last.date) < 300
                {
                    return
                }
                if let before, before != after { _ = try write(before, kind: .original) }
                _ = try write(after, kind: automatic ? .automatic : .saved)
            } catch {
                DispatchQueue.main.async { failed() }
            }
        }
    }
    func clear() throws {
        try Self.io.sync {
            for entry in try entries() { try FileManager.default.removeItem(at: entry.url) }
        }
    }
    static func finishWrites() { io.sync {} }
}

/// Compare a selected snapshot (−) to the current draft (+). Bound both
/// difference computation and the text drawn for very large replacements.
struct VersionDiff: Sendable {
    struct Row: Sendable {
        enum Kind: Sendable { case normal, addition, removal, gap }
        let kind: Kind
        let line: Int
        let text: String
    }
    var rows = [Row]()
    var added = 0, removed = 0
    var limited = false
    init(_ original: String, _ draft: String) {
        guard original != draft else { return }
        func lines(_ text: String) -> [Substring] {
            text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false)
        }
        let a = lines(original)
        let b = lines(draft)
        var start = 0
        var tail = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while tail < min(a.count, b.count) - start, a[a.count - tail - 1] == b[b.count - tail - 1] { tail += 1 }
        let old = a[start..<(a.count - tail)]
        let new = b[start..<(b.count - tail)]
        let large = old.count * new.count > 1_000_000 || old.count + new.count > 8000
        var ins = Set<Int>()
        var del = Set<Int>()
        if large {
            limited = true
            added = new.count
            removed = old.count
        } else {
            let diff = new.difference(from: old)
            for item in diff {
                switch item {
                case .insert(let n, _, _): ins.insert(n + start)
                case .remove(let n, _, _): del.insert(n + start)
                }
            }
            added = ins.count
            removed = del.count
        }
        func append(_ kind: Row.Kind, _ n: Int, _ text: Substring) {
            if rows.count >= 2500 {
                limited = true
                return
            }
            let short = String(text.prefix(500))
            if short.utf8.count < text.utf8.count { limited = true }
            rows.append(Row(kind: kind, line: n + 1, text: short + (short.utf8.count < text.utf8.count ? "…" : "")))
        }
        func gap(_ count: Int) {
            if count > 0 { rows.append(Row(kind: .gap, line: 0, text: "⋯  \(count) 行未更改")) }
        }
        gap(start - 3)
        for n in max(0, start - 3)..<start { append(.normal, n, a[n]) }
        var i = start
        var j = start
        while i < old.endIndex || j < new.endIndex, rows.count < 2500 {
            if i < old.endIndex && (large || del.contains(i)) {
                append(.removal, i, a[i])
                i += 1
            } else if j < new.endIndex && (large || ins.contains(j)) {
                append(.addition, j, b[j])
                j += 1
            } else if i < old.endIndex && j < new.endIndex {
                append(.normal, j, b[j])
                i += 1
                j += 1
            } else {
                limited = true
                break
            }
        }
        if i < old.endIndex || j < new.endIndex {
            limited = true
            return
        }
        for n in 0..<min(tail, 3) { append(.normal, j + n, b[j + n]) }
        gap(tail - 3)
    }
}

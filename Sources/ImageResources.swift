import AppKit
import ImageIO
import JavaScriptCore

struct ImageResource {
    let path: String
    let line: Int
    let count: Int
    let url: URL?
    var title: String { path.removingPercentEncoding ?? path }

    @MainActor private static let parser: JSValue? = {
        guard let context = JSContext() else { return nil }
        context.evaluateScript(Asset.text("render.min.js"))
        return context.objectForKeyedSubscript("moyeImageSources")
    }()
    @MainActor static func list(_ text: String, in folder: URL?) throws -> [Self] {
        guard text.contains("![") else { return [] }
        guard let records = parser?.call(withArguments: [text])?.toArray() as? [[String: Any]] else {
            throw ResourceError("找不到图片地址，请检查文中的图片标记。")
        }
        return records.compactMap { item in
            guard let path = item["path"] as? String, let line = item["line"] as? Int,
                let count = item["count"] as? Int
            else { return nil }
            let url = folder.flatMap {
                LocalFiles.resolve(path, in: $0, extensions: Set(LocalFiles.imageTypes.keys))
            }
            return Self(path: path, line: line, count: count, url: url)
        }
    }
}
struct ResourceError: LocalizedError {
    let detail: String
    init(_ text: String) { detail = text }
    var errorDescription: String? { detail }
}

/// Copies only local image references for Save As / Save a Copy. The Markdown
/// stays byte-for-byte identical. Never replace an existing destination asset.
@MainActor final class ImageMigration {
    private var created = [(URL, URL, Date)]()
    private var directories = [URL]()
    private let fm = FileManager.default
    private(set) var missing = 0
    var copied: Int { created.count }
    private func blocked(_ name: String) -> ResourceError {
        ResourceError("无法复制图片「\(name)」。此处已有同名文件或链接。请另选文件夹，原文件会保留。")
    }
    func prepare(_ source: URL?, to destination: URL, text: String) throws {
        guard let source, source.isFileURL, destination.isFileURL else { return }
        let old = source.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let root = destination.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard old.path != root.path else { return }
        var seen = Set<String>()
        do {
            for item in try ImageResource.list(text, in: old) {
                guard let original = item.url else {
                    missing += 1
                    continue
                }
                let components = item.title.split(separator: "/").filter { $0 != "." }.map(String.init)
                guard let filename = components.last, !components.contains(".."),
                    !components.contains(where: { $0.hasPrefix(".") })
                else { continue }
                let relative = components.joined(separator: "/")
                guard seen.insert(relative).inserted else { continue }
                // Check the file type before copying anything from a document's directory.
                guard let image = CGImageSourceCreateWithURL(original as CFURL, nil),
                    CGImageSourceGetCount(image) > 0
                else {
                    missing += 1
                    continue
                }
                var parent = root
                for part in components.dropLast() {
                    parent = parent.appendingPathComponent(part, isDirectory: true)
                    guard (try? fm.destinationOfSymbolicLink(atPath: parent.path)) == nil,
                        parent.resolvingSymlinksInPath().path == parent.path
                    else { throw blocked(relative) }
                    var directory: ObjCBool = false
                    if fm.fileExists(atPath: parent.path, isDirectory: &directory) {
                        if !directory.boolValue { throw blocked(relative) }
                    } else {
                        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
                        directories.append(parent)
                    }
                }
                let target = parent.appendingPathComponent(filename)
                guard target.path != destination.standardizedFileURL.path,
                    (try? fm.destinationOfSymbolicLink(atPath: target.path)) == nil,
                    target.resolvingSymlinksInPath().path == target.path
                else { throw blocked(relative) }
                if fm.fileExists(atPath: target.path) {
                    guard (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                        fm.contentsEqual(atPath: target.path, andPath: original.path)
                    else { throw blocked(relative) }
                    continue
                }
                try fm.copyItem(at: original, to: target)
                if let date = try? target.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
                {
                    created.append((target, original, date))
                }
            }
        } catch {
            rollback()
            throw error
        }
    }
    func rollback() {
        for (target, source, date) in created.reversed() {
            guard target.resolvingSymlinksInPath().path == target.path,
                (try? target.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    == date,
                fm.contentsEqual(atPath: source.path, andPath: target.path)
            else { continue }
            _ = unlink(target.path)
        }
        for directory in directories.reversed() where directory.resolvingSymlinksInPath().path == directory.path {
            _ = rmdir(directory.path)  // Only succeeds if the directory is still empty.
        }
        created.removeAll()
        directories.removeAll()
    }
}

extension Workspace {
    func populateImages(_ menu: NSMenu) {
        guard let resources = try? ImageResource.list(writer.string, in: preview.folder) else {
            menu.addItem(withTitle: "无法读取图片引用", action: nil, keyEquivalent: "")
            return
        }
        let missing = resources.filter { $0.url == nil }.count
        let summary =
            resources.isEmpty
            ? "文中还没有本地图片" : "\(resources.count) 张本地图片" + (missing == 0 ? "" : " · \(missing) 张不可用")
        menu.addItem(withTitle: summary, action: nil, keyEquivalent: "")
        if !resources.isEmpty { menu.divider() }
        for item in resources {
            let label = item.title + (item.count > 1 ? "  × \(item.count)" : "")
            let sub = menu.sub(label)
            menu.items.last?.image = symbol(item.url == nil ? "exclamationmark.triangle" : "photo", label)
            if let url = item.url {
                let show = sub.command("在访达中显示", #selector(revealPicture(_:)), target: self)
                show.representedObject = url
                show.toolTip = url.path
            } else {
                sub.addItem(withTitle: "请检查文件与路径", action: nil, keyEquivalent: "")
            }
            if item.line >= 0 {
                sub.command("前往第 \(item.line+1) 行", #selector(locatePicture(_:)), target: self, tag: item.line)
            }
        }
        if doc?.fileURL != nil {
            menu.divider()
            menu.command("刷新图片", #selector(refreshPictures), target: self)
        }
    }
    @objc func revealPicture(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    @objc func locatePicture(_ item: NSMenuItem) {
        tableEditor.finish()
        jump(item.tag)
    }
    @objc func refreshPictures() { refreshURL() }
}

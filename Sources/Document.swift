import AppKit

@objc(MoyeDocument) final class MoyeDocument: NSDocument {
    var file = TextFile()
    private var savedBytes: Data?
    weak var workspace: Workspace?
    override class var autosavesInPlace: Bool { true }
    override var fileURL: URL? {
        didSet {
            if fileURL != oldValue { workspace?.refreshURL() }
        }
    }
    override func makeWindowControllers() {
        let controller = Workspace()
        addWindowController(controller)
        workspace = controller
        controller.loadFile(file.text)
    }
    override func data(ofType typeName: String) throws -> Data {
        workspace?.tableEditor.endGroup()
        return try file.encode()
    }
    override func read(from data: Data, ofType typeName: String) throws {
        file = try TextFile(data: data)
        savedBytes = data.count <= DocumentVersions.maxSize ? data : nil
        workspace?.loadFile(file.text)
    }
    override func save(
        to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let migration = ImageMigration()
        if operation == .saveAsOperation || operation == .saveToOperation {
            do { try migration.prepare(fileURL, to: url, text: file.text) } catch {
                completionHandler(error)
                return
            }
        }
        let records =
            operation == .saveOperation || operation == .saveAsOperation || operation == .autosaveInPlaceOperation
        let previous = fileURL?.standardizedFileURL == url.standardizedFileURL ? savedBytes : nil
        let saved = records && file.text.utf8.count <= DocumentVersions.maxSize ? try? file.encode() : nil
        super.save(to: url, ofType: typeName, for: operation) { [weak self] error in
            if error == nil && records {
                self?.savedBytes = saved
                if let saved, let versions = DocumentVersions(url) {
                    versions.afterSave(
                        before: previous, after: saved, automatic: operation == .autosaveInPlaceOperation
                    ) { [weak self] in
                        self?.workspace?.announce("文稿已保存，未能写入版本历史", seconds: 5)
                    }
                }
            }
            if error != nil {
                migration.rollback()
            } else if migration.copied > 0 || migration.missing > 0 {
                let note = migration.missing == 0 ? "" : " · \(migration.missing) 张未找到，可在「文件」的「图片资源」中查看"
                self?.workspace?.announce("已复制 \(migration.copied) 张图片" + note, seconds: 5)
            }
            completionHandler(error)
            self?.workspace?.refreshCaption()
        }
    }
    override func prepareSavePanel(_ panel: NSSavePanel) -> Bool {
        let result = super.prepareSavePanel(panel)
        panel.isExtensionHidden = false
        if fileURL == nil, let first = file.text.split(separator: "\n").first, first.hasPrefix("# ") {
            let title = first.dropFirst(2).trimmingCharacters(in: .whitespaces).replacingOccurrences(
                of: "/", with: "-"
            ).replacingOccurrences(of: ":", with: "-")
            if !title.isEmpty { panel.nameFieldStringValue = String(title.prefix(80)) + ".md" }
        }
        return result
    }
}

import AppKit

@objc(MoyeDocument) final class MoyeDocument: NSDocument {
    var file = TextFile()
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
    override func data(ofType typeName: String) throws -> Data { try file.encode() }
    override func read(from data: Data, ofType typeName: String) throws {
        file = try TextFile(data: data)
        workspace?.loadFile(file.text)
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

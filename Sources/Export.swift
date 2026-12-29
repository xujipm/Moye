import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

enum ExportFormat: Int {
    case html, pdf, png

    var type: UTType {
        switch self {
        case .html: return .html
        case .pdf: return .pdf
        case .png: return .png
        }
    }
    var footerKey: String { "exportFooter." + type.identifier }
    var footer: PageTheme? {
        guard self != .html, let key = Prefs.defaults.string(forKey: footerKey) else { return nil }
        return PageTheme(rawValue: key)
    }
}

extension Workspace {
    @objc func insertPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LocalFiles.imageTypes.keys.compactMap { UTType(filenameExtension: $0) }
        panel.beginSheetModal(for: window!) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                self?.storeImage(try Data(contentsOf: url, options: .mappedIfSafe), url.pathExtension.lowercased())
            } catch { NSApp.presentError(error) }
        }
    }
    func storeImage(_ data: Data, _ ext: String) {
        guard data.count <= 16 * 1024 * 1024 else {
            notice("图片超过 16 MB", "请先缩小图片，或换一张再试。")
            return
        }
        guard let doc else { return }
        guard let url = doc.fileURL else {
            let alert = NSAlert()
            alert.messageText = "插入图片前，先保存文稿"
            alert.informativeText = "图片会放在文稿旁的 images 文件夹里。另存为时，文中的本地图片也会一同复制。"
            alert.addButton(withTitle: "保存文稿…")
            alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: window!) { [weak self] response in
                guard response == .alertFirstButtonReturn, let self else { return }
                self.deferredImage = (data, ext)
                doc.save(
                    withDelegate: self, didSave: #selector(self.imageSaveCompleted(_:didSave:contextInfo:)),
                    contextInfo: nil)
            }
            return
        }
        do {
            let root = url.deletingLastPathComponent().resolvingSymlinksInPath()
            let folder = root.appendingPathComponent("images", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard folder.resolvingSymlinksInPath().path == folder.path else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let name = "image-" + UUID().uuidString.prefix(12).lowercased() + "." + ext
            try data.write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
            if !editing { setMode(1) }
            window?.makeFirstResponder(writer)
            writer.replace(Change(writer.selectedRange(), "![图片](images/" + name + ")"))
        } catch { NSApp.presentError(error) }
    }
    @objc func imageSaveCompleted(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        defer { deferredImage = nil }
        if didSave, document.fileURL != nil, let image = deferredImage { storeImage(image.0, image.1) }
    }
    func notice(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.beginSheetModal(for: window!)
    }
    @objc func outputMenu() {
        let menu = NSMenu()
        Self.outputs(menu)
        pop(menu)
    }
    static func outputs(_ menu: NSMenu) {
        menu.command("导出 HTML…", #selector(exportFile), "h", [.command, .shift], tag: ExportFormat.html.rawValue)
        menu.command("导出 PDF…", #selector(exportFile), "p", [.command, .shift], tag: ExportFormat.pdf.rawValue)
        menu.command("导出 PNG 长图…", #selector(exportFile), "e", [.command, .shift], tag: ExportFormat.png.rawValue)
        menu.divider()
        menu.command("打印…", #selector(printPreview), "p")
    }
    var baseName: String { doc?.fileURL?.deletingPathExtension().lastPathComponent ?? "未命名" }
    @objc func exportFile(_ sender: NSMenuItem) {
        guard preview.ready, let window, let format = ExportFormat(rawValue: sender.tag) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = baseName + "." + (format.type.preferredFilenameExtension ?? "html")
        panel.allowedContentTypes = [format.type]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        let picker = format == .html ? nil : ExportFooterPicker(selection: format.footer)
        panel.accessoryView = picker
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let url = panel.url else { return }
            let chosen = picker?.selection
            Task { @MainActor in
                do {
                    try await self.export(to: url, format: format, footer: chosen)
                } catch { NSApp.presentError(error) }
            }
        }
    }
    func export(to url: URL, format: ExportFormat, footer: PageTheme? = nil) async throws {
        render(forExport: true)
        let html = try await preview.export(title: baseName)
        let data: Data
        switch format {
        case .html: data = Data(html.utf8)
        case .pdf: data = try await Pagination().make(html, footer: footer)
        case .png: data = try await Pagination().image(html, footer: footer)
        }
        try data.write(to: url, options: .atomic)
        // A cancelled or failed save must not change the next panel.
        if format != .html { Prefs.defaults.set(footer?.rawValue, forKey: format.footerKey) }
    }
    @objc func printPreview() {
        render(forExport: true)
        Task {
            do {
                let html = try await preview.export(title: baseName)
                let data = try await Pagination().make(html)
                guard let document = PDFDocument(data: data),
                    let op = document.printOperation(
                        for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true)
                else { throw CocoaError(.fileWriteUnknown) }
                op.runModal(for: window!, delegate: nil, didRun: nil, contextInfo: nil)
            } catch { NSApp.presentError(error) }
        }
    }
}

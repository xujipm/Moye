import AppKit
import PDFKit

extension Integration {
    static func verifyExport(_ dir: URL) async throws {
        let png = ExportFormat.png
        let pdf = ExportFormat.pdf
        let keys = [png.footerKey, pdf.footerKey, "mode", "theme", "viewMode", "showIllustration"]
        let old = keys.map { ($0, Prefs.defaults.object(forKey: $0)) }
        defer {
            for (key, value) in old { Prefs.defaults.set(value, forKey: key) }
            Prefs.appearance()
        }
        Prefs.defaults.removeObject(forKey: png.footerKey)
        Prefs.defaults.removeObject(forKey: pdf.footerKey)
        let menu = NSMenu()
        Workspace.outputs(menu)
        let formats = menu.items.filter { $0.action == #selector(Workspace.exportFile(_:)) }
        check(
            formats.map(\.tag) == [0, 1, 2] && formats.last?.keyEquivalent == "e",
            "the file and toolbar export menu includes PNG alongside PDF and HTML")
        check(png.footer == nil && pdf.footer == nil, "both outputs start without ornaments")
        let picker = ExportFooterPicker(selection: .ink)
        let buttons = picker.subviews.compactMap { $0 as? NSButton }
        check(
            buttons.count == 5 && buttons.filter { $0.state == .on }.map(\.title) == ["远山"],
            "the save panel restores a single illustration selection")
        for button in buttons {
            _ = button.sendAction(button.action, to: button.target)
            check(
                picker.selection == ExportFooterPicker.choices[button.tag]
                    && buttons.filter { $0.state == .on } == [button], "choose \(button.title) before saving")
        }
        check(png.footer == nil && pdf.footer == nil, "dismissing a choice has no preference side effects")
        check(
            (try? Pagination.imageScale(height: 1200)) == 2
                && (try? Pagination.imageScale(height: 19000)) == 1
                && (try? Pagination.imageScale(height: 50000)) == nil,
            "long images stay within the memory limit without losing the ending")
        Prefs.set("mode", "dark")
        Prefs.set("theme", "ink")
        Prefs.set("showIllustration", false)
        Prefs.defaults.set(3, forKey: "viewMode")
        let text = """
            # 山中一日

            雨过天青，循着水声走了一段石阶。

            ![海岸](coast.png)

            | 所至 | 随记 |
            | --- | --- |
            | 山门 | 松影满衣 |
            | 碧潭 | 鱼在云间 |

            > 溪声远去，暮色渐深。
            """
        let url = dir.appendingPathComponent("山中一日.md")
        try Data(text.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        let originalSelection = w.writer.selectedRange()
        let filename = { (name: String) in dir.appendingPathComponent(name) }
        func picture(_ name: String, _ art: PageTheme?) async throws -> NSBitmapImageRep {
            let file = filename(name)
            try await w.export(to: file, format: .png, footer: art)
            guard let pixels = NSBitmapImageRep(data: try Data(contentsOf: file)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return pixels
        }
        let plain = try await picture("留白.png", nil)
        let lake = try await picture("远山.png", .ink)
        check(
            plain.pixelsWide == 1280 && lake.pixelsWide == 1280 && lake.pixelsHigh == plain.pixelsHigh + 264,
            "a PNG uses its own continuous width and reserves room for the selected footer")
        check(
            plain.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB)?.redComponent ?? 0 > 0.9,
            "a dark editing window exports a light sheet")
        func ink(_ bitmap: NSBitmapImageRep, below: Int) -> Int {
            var marks = 0
            for y in stride(from: below, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 400, to: bitmap.pixelsWide - 400, by: 4) {
                    if let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.redComponent < 0.84 {
                        marks += 1
                    }
                }
            }
            return marks
        }
        check(
            ink(plain, below: plain.pixelsHigh - 60) == 0 && ink(lake, below: plain.pixelsHigh) > 50,
            "a chosen motif is visible even with sidebar artwork disabled, and plain stays blank")
        let clean = filename("素页.pdf")
        let decorated = filename("疏梅.pdf")
        try await w.export(to: clean, format: .pdf)
        try await w.export(to: decorated, format: .pdf, footer: .paper)
        let a = try Data(contentsOf: clean)
        let b = try Data(contentsOf: decorated)
        let original = PDFDocument(data: a)
        let copy = PDFDocument(data: b)
        check(
            original?.string == copy?.string && copy?.string?.components(separatedBy: "山中一日").count == 2
                && copy?.string?.contains("暮色渐深") == true && a != b,
            "PDF artwork preserves searchable text, including the last line")
        check(
            original?.pageCount == copy?.pageCount
                && copy?.page(at: 0)?.bounds(for: .mediaBox).width.rounded() == 595,
            "decorating the PDF keeps the same A4 pages")
        check(png.footer == .ink && pdf.footer == .paper, "PNG and PDF retain independent choices")
        var failed = false
        do {
            try await w.export(to: filename("不存在的目录/文稿.pdf"), format: .pdf, footer: .mono)
        } catch {
            failed = true
        }
        check(
            failed && pdf.footer == .paper && png.footer == .ink,
            "a failed write does not remember an uncommitted choice")
        try await w.export(to: filename("留白.html"), format: .html, footer: .paper)
        let html = try String(contentsOf: filename("留白.html"), encoding: .utf8)
        check(
            html.contains("data:image/png") && !html.contains("Plum.png") && !html.contains("页尾小景")
                && pdf.footer == .paper && png.footer == .ink, "HTML embeds the document image only")
        check(
            w.writer.string == text && !doc.isDocumentEdited && w.writer.selectedRange() == originalSelection
                && (try? Data(contentsOf: url)) == Data(text.utf8) && w.mode == 3,
            "export leaves the instant editor, selection and source bytes intact")

        let bands = """
            <html><head></head><body><article><div style="height:4100px;background:#225544"></div>
            <div style="height:30px;background:#ae2030"></div></article></body></html>
            """
        let strips = try await Pagination().image(bands, footer: nil)
        guard let sheet = NSBitmapImageRep(data: strips) else { throw CocoaError(.fileReadCorruptFile) }
        let seams = [4095, 4096, 4097, 8191, 8192, 8193]
        check(
            sheet.pixelsHigh == (4130 + 88) * 2
                && seams.allSatisfy {
                    guard let color = sheet.colorAt(x: 320, y: $0)?.usingColorSpace(.sRGB) else { return false }
                    return color.redComponent < 0.2 && color.greenComponent > 0.26 && color.greenComponent < 0.42
                }, "a continuous PNG has no white rule between WebKit fragments")
        let last = sheet.colorAt(x: 320, y: sheet.pixelsHigh - 105)?.usingColorSpace(.sRGB)
        check(
            (last?.redComponent ?? 0) > 0.55 && (last?.greenComponent ?? 1) < 0.3,
            "the last band of a long image is present")
    }
}

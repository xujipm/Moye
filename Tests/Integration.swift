import AppKit
import PDFKit
import WebKit

@MainActor enum Integration {
    static var failures = 0
    static var count = 0
    // WebKit still needs a real window and a view hierarchy. Keep them
    // invisible even if AppKit constrains a sheet to the visible desktop.
    static func keepOffscreen(_ window: NSWindow) {
        guard NSApp.activationPolicy() == .prohibited, !NSApp.isActive else { exit(2) }
        window.isRestorable = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.hasShadow = false
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        let right = NSScreen.screens.map(\.frame.maxX).max() ?? 8192
        window.setFrameOrigin(NSPoint(x: right + 128, y: 0))
    }
    static func check(_ passed: Bool, _ title: String) {
        count += 1
        if !passed { failures += 1 }
        print(passed ? "PASS" : "FAIL", title)
        fflush(stdout)
    }
    static func pause(_ ms: UInt64 = 220) async {
        // AppKit closes groupsByEvent undo groups as it processes input events.
        for _ in 0..<2 {
            try? await Task.sleep(nanoseconds: ms * 500_000)
            if let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, subtype: 0,
                data1: 0, data2: 0)
            {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }
    // Generated locally so the complete layout and pagination suite works from
    // a fresh clone, without requiring any personal documents.
    static func tableFixture() -> Data {
        var text = "# 海岛观察记录\n\n"
        for section in 1...6 {
            text += "## 第 \(section) 天\n\n"
            text += "| 站点 | 时间 | 风力 | 云量 | 潮位 | 浪高 | 能见度 | 备注 |\n"
            text += "| --- | --- | --- | --- | --- | --- | --- | --- |\n"
            for row in 1...12 {
                text += "| 海湾 \(row) | \(row+6):00 | 微风 | 少云 | 低 | 0.5 m | 远 | 观察远处的白帆 |\n"
            }
            text += "\n"
            if section.isMultiple(of: 3) { text += "![观测点 \(section)](unavailable-\(section).png)\n\n" }
        }
        return Data(text.utf8)
    }
    static func run() async {
        do {
            check(
                NSApp.activationPolicy() == .prohibited && !NSApp.isActive, "tests cannot activate the application")
            if let stage = ProcessInfo.processInfo.environment["MOYE_HISTORY_TEST"] {
                try await verifyHistory(stage)
                print("HISTORY", stage, count, "FAILED", failures)
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            if let stage = ProcessInfo.processInfo.environment["MOYE_LAYOUT_TEST"] {
                try await verifyLayout(stage)
                print("LAYOUT", stage, count, "FAILED", failures)
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            LayoutPreferences.reset()
            Prefs.set("theme", "jade")
            Prefs.set("mode", "light")
            let fm = FileManager.default
            let root = ProcessInfo.processInfo.environment["MOYE_TEST_PROJECT"] ?? fm.currentDirectoryPath
            let dir = URL(fileURLWithPath: root).appendingPathComponent(
                ".build/QA-" + UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            print("Fixtures", dir.path)
            let url = dir.appendingPathComponent("海边手记.md")
            try fm.copyItem(at: Asset.url("海边手记.md"), to: url)
            try fm.copyItem(at: Asset.url("coast.png"), to: dir.appendingPathComponent("coast.png"))
            let docs = NSDocumentController.shared
            if ProcessInfo.processInfo.environment["MOYE_WIDGET_TEST"] != "1" {
                try await verifyChapterStrip(dir)
                try await verifyIteration(dir)
                if ProcessInfo.processInfo.environment["MOYE_ITER_TEST"] == "1" {
                    print("TOTAL", count, "FAILED", failures)
                    fflush(stdout)
                    exit(failures == 0 ? 0 : 1)
                }
            }
            try await verifyExport(dir)
            verifyUpdateMenu()
            try await verifyTable(dir)
            try await verifyPictures(dir)
            try await verifyBlockUpdates(dir)
            if ProcessInfo.processInfo.environment["MOYE_WIDGET_TEST"] == "1" {
                print("WIDGETS", count, "FAILED", failures)
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            let doc =
                try docs.makeDocument(withContentsOf: url, ofType: "net.daringfireball.markdown") as! MoyeDocument
            docs.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
            let w = doc.workspace!
            let editor = w.writer
            let p = w.preview
            for _ in 0..<80 {
                if p.ready && !w.headings.isEmpty { break }
                await pause(100)
            }
            check(p.ready && w.lastPreviewError == nil, "WebKit ready \(w.lastPreviewError ?? "")")
            check(w.headings.count == 4, "outline")
            try await p.awaitAssets()
            let pixel = try await p.run("return document.querySelector('img')?.naturalWidth") as? Int
            check(pixel == 1600, "relative image loaded")
            check(editor.string == doc.file.text, "original source")
            check(!doc.isDocumentEdited, "clean document")
            print(
                "Layout", w.background.bounds, w.scroll.frame, editor.frame, p.web.frame,
                w.scroll.contentView.bounds)
            check(w.scroll.contentView.bounds.minY < 1, "initial top")
            check((try await p.run("return scrollY") as? Double ?? 0) < 1, "initial preview top")
            _ = try await p.run("window.originalPicture=document.images[0];return true")
            w.render()
            try await p.awaitAssets()
            let reused = try await p.run("return document.images[0]===window.originalPicture") as? Bool
            check(reused == true, "unchanged image stays in the document while rendering")
            w.refresh()
            try await p.awaitAssets()
            check(
                try await p.run(
                    "return document.images[0]!==window.originalPicture && document.images[0].naturalWidth===1600")
                    as? Bool == true, "manual refresh re-reads pictures")
            try await verifyLive(w, doc: doc, directory: dir)
            if ProcessInfo.processInfo.environment["MOYE_LIVE_ONLY"] == "1" {
                print("LIVE", count, "FAILED", failures)
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            for ratio in [0.26, 0.72, 0.5] {
                w.setSplit(ratio)
                let immediate = w.scroll.contentView.bounds.minY
                await pause(180)
                let sourceY = w.scroll.contentView.bounds.minY
                let previewY = try await p.run("return scrollY") as? Double ?? -100
                print("Split position", ratio, immediate, sourceY, previewY)
                check(abs(sourceY) < 1 && abs(previewY) < 1, "split keeps both panes at the top \(ratio)")
            }
            if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
                try await proof(w, to: dir.appendingPathComponent("window.png"))
                w.setSplit(0.26)
                await pause()
                _ = try await p.run(
                    """
                    let handle=document.querySelector('.reading-edge.right')
                    let x=handle.getBoundingClientRect().left+16
                    handle.dispatchEvent(new PointerEvent('pointerdown',{pointerId:2,clientX:x,clientY:300}))
                    handle.dispatchEvent(new PointerEvent('pointermove',{pointerId:2,clientX:x-30,clientY:300}))
                    return true
                    """)
                await pause()
                let handles =
                    try await p.run(
                        """
                        const active=document.querySelector('.reading-edge.active')
                        const style=getComputedStyle(active,'::after')
                        const badge=document.querySelector('.measure-readout')
                        return active.dataset.side==='right'
                          && getComputedStyle(document.querySelector('.reading-edge.left'),'::after').opacity==='0'
                          && parseFloat(style.width)<=3 && style.height==='24px' && parseFloat(style.opacity)>0
                          && (matchMedia('(prefers-contrast:more)').matches || parseFloat(style.opacity)<0.5)
                          && Math.abs(parseFloat(style.top)-288)<2
                          && getComputedStyle(active,'::before').content==='none'
                          && !badge.hidden && badge.textContent.includes('px')
                          && getComputedStyle(badge).boxShadow==='none'
                        """) as? Bool
                check(handles == true, "only the active edge shows a short, muted handle and small readout")
                try await proof(w, to: dir.appendingPathComponent("reading.png"))
                _ = try await p.run(
                    "document.querySelector('.reading-edge.right').dispatchEvent(new PointerEvent('pointercancel',{pointerId:2})); return true"
                )
                w.setSplit(0.5)
                await pause()
                w.toggleOutline()
                await pause()
                try await proof(w, to: dir.appendingPathComponent("outline.png"))
                w.toggleOutline()
            }
            check(w.sidebar.isHidden, "outline hidden at start")
            w.window?.makeKeyAndOrderFront(nil)
            w.window?.makeMain()
            // Tests may run in an inactive app. In that case walk this specific
            // window's responder chain without redirecting the user's focus.
            func commandTarget(_ selector: Selector) -> AnyObject? {
                if NSApp.keyWindow === w.window { return NSApp.target(forAction: selector) as AnyObject? }
                var responder = w.window?.firstResponder
                while let next = responder {
                    if next.responds(to: selector) { return next }
                    responder = next.nextResponder
                }
                // NSDocument's commands are resolved via the window controller.
                if let d = w.document as? NSDocument, d.responds(to: selector) { return d }
                return nil
            }
            print("Window active", NSApp.isActive)
            check(w.window?.firstResponder === editor, "document focuses editor")
            for action in [
                #selector(Workspace.viewMenu(_:)), #selector(Workspace.format(_:)),
                #selector(Workspace.exportFile(_:)), #selector(Workspace.findText(_:)),
                #selector(NSDocument.save(_:)),
            ] {
                check(commandTarget(action) != nil, "responder " + NSStringFromSelector(action))
            }
            let beforeTheme = editor.string
            Prefs.set("mode", "dark")
            Prefs.set("theme", "paper")
            await pause()
            check(w.palette.dark && w.palette.style == "paper", "dark theme native")
            check(
                (try await p.run("return document.documentElement.dataset.dark") as? String) == "true",
                "dark theme web")
            if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
                try await proof(w, to: dir.appendingPathComponent("dark.png"))
            }
            Prefs.set("mode", "light")
            Prefs.set("theme", "jade")
            await pause()
            check(editor.string == beforeTheme && !doc.isDocumentEdited, "themes do not edit source")
            let wbefore = w.scroll.contentView.bounds.minY
            w.toggleOutline()
            await pause()
            check(abs(wbefore - w.scroll.contentView.bounds.minY) < 1, "outline preserves top")
            w.toggleOutline()
            w.toggleOutline()
            check(w.toc.numberOfRows == 4 && !w.sidebar.isHidden, "outline opened")
            w.jump(w.headings[2].line)
            check(editor.selectedRange().location == w.lines.start(w.headings[2].line), "heading jump")
            w.toggleOutline()
            for i in [2, 0, 1] {
                w.setMode(i)
                check(w.scroll.isHidden == (i == 2) && p.web.isHidden == (i == 0), "mode \(i)")
            }
            w.jump(0)
            await pause()
            let original = editor.string
            check(try String(contentsOf: url, encoding: .utf8) == original, "open UTF-8")
            let f = NSMenuItem(title: "test", action: #selector(Workspace.format(_:)), keyEquivalent: "")
            f.tag = 10
            editor.setSelectedRange(NSRange(location: 2, length: 4))
            w.window?.makeKeyAndOrderFront(nil)
            let route = #selector(Workspace.format(_:))
            check(
                NSApp.sendAction(route, to: NSApp.keyWindow === w.window ? nil : commandTarget(route), from: f),
                "format menu routing")
            await pause()
            check(doc.file.text.hasPrefix("# **海边手记**"), "native formatting and model")
            check(doc.isDocumentEdited, "dirty after edit")
            check(doc.undoManager?.canUndo == true, "undo enabled")
            doc.undoManager?.undo()
            await pause()
            check(editor.string == original && doc.file.text == original, "undo restores source")
            check(!doc.isDocumentEdited, "clean after undo")
            doc.undoManager?.redo()
            await pause()
            check(editor.string.hasPrefix("# **海边手记**"), "redo")
            doc.undoManager?.undo()
            await pause()
            _ = try await p.run("document.querySelectorAll('input')[1].click();return true")
            await pause()
            check(editor.string.contains("- [x] 去灯塔"), "checkbox updates Markdown")
            check(doc.isDocumentEdited, "dirty after checkbox")
            try await doc.save(to: url, ofType: "net.daringfireball.markdown", for: .saveOperation)
            check(try String(contentsOf: url, encoding: .utf8) == editor.string, "save round trip")
            check(!doc.isDocumentEdited, "clean after save")
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            editor.insertText("\n\n## 写作试验 🌊\n", replacementRange: editor.selectedRange())
            await pause(300)
            check(w.headings.last?.title == "写作试验 🌊", "live typing")
            check(doc.hasUnautosavedChanges, "autosave pending")
            try await doc.autosave(withImplicitCancellability: false)
            check(try String(contentsOf: url, encoding: .utf8) == editor.string, "autosave persisted")
            let reopened =
                try docs.makeDocument(withContentsOf: url, ofType: "net.daringfireball.markdown") as! MoyeDocument
            check(reopened.file.text == editor.string, "reopen persisted Markdown")
            reopened.close()
            let html = dir.appendingPathComponent("export.html")
            try await w.export(to: html, format: .html)
            let exported = try String(contentsOf: html, encoding: .utf8)
            check(exported.contains("data:image/png;base64,") && !exported.contains("<script"), "portable HTML")
            check(exported.contains("写作试验") && !exported.contains(dir.path), "export current source")
            let pdf = dir.appendingPathComponent("export.pdf")
            try await w.export(to: pdf, format: .pdf)
            let pdfDoc = PDFDocument(url: pdf)
            print("PDF", pdfDoc?.pageCount ?? -1, pdfDoc?.string?.prefix(80) ?? "empty")
            check(
                (pdfDoc?.pageCount ?? 0) >= 1
                    && pdfDoc?.string?.precomposedStringWithCompatibilityMapping.contains("海边手记") == true,
                "PDF content")
            check(pdfDoc?.string?.contains("写作试验") == true, "PDF last heading")
            for i in 0..<(pdfDoc?.pageCount ?? 0) {
                if let img = pdfDoc?.page(at: i)?.thumbnail(of: NSSize(width: 500, height: 710), for: .mediaBox),
                    let imageData = img.tiffRepresentation,
                    let png = NSBitmapImageRep(data: imageData)?.representation(using: .png, properties: [:])
                {
                    try png.write(to: dir.appendingPathComponent("page-\(i).png"))
                }
            }
            let before = editor.string
            w.storeImage(try Data(contentsOf: Asset.url("coast.png")), "png")
            await pause()
            check(
                editor.string.contains("![图片](images/") && editor.string.count > before.count,
                "native image insertion")
            check(try await p.run("return document.images.length") as? Int == 2, "preview two images")
            let long = (1...85).map { "## 第 \($0) 节\n\n测试行 \($0)\n\n- 甲\n- 乙\n\n" }.joined()
            editor.insertText(long, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            await pause(550)
            check(w.headings.count == 85, "long document")
            try await verifyReflow(w)
            w.scroll.contentView.scroll(to: .zero)
            await pause()
            w.scroll.contentView.scroll(to: NSPoint(x: 0, y: 1300))
            await pause()
            check((try await p.run("return scrollY") as? Double ?? 0) > 300, "editor to preview scroll")
            var positions = [Double]()
            for percent in [20, 45, 65, 85, 97, 100] {
                let target = (editor.bounds.height - w.scroll.contentSize.height) * CGFloat(percent) / 100
                w.scroll.contentView.scroll(to: NSPoint(x: 0, y: target))
                var y: Double = -1
                let previous = positions.last ?? 0
                for _ in 0..<15 {
                    await pause(45)
                    y = try await p.run("return scrollY") as? Double ?? -1
                    if y > previous { break }
                }
                positions.append(y)
            }
            print("Scroll offsets", positions)
            check(zip(positions, positions.dropFirst()).allSatisfy { $0 < $1 }, "continuous scroll forward")
            w.scroll.contentView.scroll(to: .zero)
            await pause()
            for _ in 0..<12 {
                if try await p.run("return document.hidden") as? Bool == false { break }
                await pause(80)
            }
            let occluded = try await p.run("return document.hidden") as? Bool == true
            print("WebKit visibility", occluded ? "hidden" : "visible")
            _ = try await p.run("window.scrollTo(0,document.body.scrollHeight);return true")
            if occluded {
                // AppKit may keep test windows behind a full-screen Space.
                // WebKit then defers scroll events until focus returns.
                _ = try await p.run("window.dispatchEvent(new Event('focus'));return true")
            }
            for _ in 0..<15 {
                if w.scroll.contentView.bounds.minY > editor.bounds.height * 0.80 { break }
                await pause(60)
            }
            check(w.scroll.contentView.bounds.minY > editor.bounds.height * 0.80, "preview to editor scroll")
            // Refocus in the same JS turn as the movement, before WebKit can
            // emit a scroll event. The recovered position must work both ways.
            _ = try await p.run("scrollTo(0,0); window.dispatchEvent(new Event('focus'));return scrollY")
            for _ in 0..<15 {
                if w.scroll.contentView.bounds.minY < 2 { break }
                await pause(60)
            }
            check(w.scroll.contentView.bounds.minY < 2, "refocusing reconciles an undelivered web scroll")
            let pdf2 = dir.appendingPathComponent("multi.pdf")
            try await w.export(to: pdf2, format: .pdf)
            let longPDF = PDFDocument(url: pdf2)
            check(
                (longPDF?.pageCount ?? 0) > 3 && longPDF?.string?.contains("85") == true,
                "multi-page PDF \(longPDF?.pageCount ?? 0) pages")
            w.setMode(0)
            try await w.export(to: dir.appendingPathComponent("hidden.html"), format: .html)
            check(
                try String(contentsOf: dir.appendingPathComponent("hidden.html"), encoding: .utf8).contains(
                    "第 85 节"), "export with hidden preview")
            doc.close()
            let empty = try docs.openUntitledDocumentAndDisplay(true) as! MoyeDocument
            await pause(300)
            check(empty.fileType == "net.daringfireball.markdown", "new file default type \(empty.fileType ?? "-")")
            check(empty.workspace?.writer.string == "" && !empty.isDocumentEdited, "new blank")
            let fresh = empty.workspace!.writer
            fresh.insertText("# 测试文稿🌱", replacementRange: fresh.selectedRange())
            await pause()
            let newURL = dir.appendingPathComponent("新文稿.md")
            try await empty.save(to: newURL, ofType: "net.daringfireball.markdown", for: .saveOperation)
            check(try String(contentsOf: newURL, encoding: .utf8) == "# 测试文稿🌱", "new document save")
            check(
                empty.workspace?.preview.folder?.standardizedFileURL.path == dir.standardizedFileURL.path,
                "preview follows first save")
            print("Saved folder", empty.workspace?.preview.folder?.path ?? "none", empty.fileURL?.path ?? "none")
            fresh.setSelectedRange(NSRange(location: fresh.string.utf16.count, length: 0))
            fresh.insertNewline(nil)
            fresh.insertText("- [ ] 测试", replacementRange: fresh.selectedRange())
            fresh.insertNewline(nil)
            await pause()
            check(fresh.string.hasSuffix("测试\n- [ ] "), "editor continues list")
            fresh.insertNewline(nil)
            await pause()
            check(fresh.string.hasSuffix("测试\n"), "editor ends list")
            let alternate = dir.appendingPathComponent("另存为.md")
            try await empty.save(to: alternate, ofType: "net.daringfireball.markdown", for: .saveAsOperation)
            check(try String(contentsOf: alternate, encoding: .utf8) == fresh.string, "save as")
            check(try String(contentsOf: newURL, encoding: .utf8) == "# 测试文稿🌱", "original retained after save as")
            empty.close()
            var inputs = [tableFixture()]
            if let path = ProcessInfo.processInfo.environment["MOYE_SAMPLE"] {
                inputs.append(try Data(contentsOf: URL(fileURLWithPath: path)))
            }
            for (index, bytes) in inputs.enumerated() {
                let report = MoyeDocument()
                try report.read(from: bytes, ofType: "net.daringfireball.markdown")
                docs.addDocument(report)
                report.makeWindowControllers()
                report.showWindows()
                let win = report.workspace!
                win.setMode(1)
                win.window?.setContentSize(NSSize(width: 1140, height: 760))
                let view = win.preview
                for _ in 0..<80 {
                    if view.ready && !win.headings.isEmpty { break }
                    await pause(100)
                }
                try await view.awaitAssets()
                let tableCount = try await view.run("return document.querySelectorAll('table').length") as? Int
                let missing = try await view.run("return document.querySelectorAll('.missing').length") as? Int
                let overflow =
                    try await view.run("return document.documentElement.scrollWidth>innerWidth+1") as? Bool
                print("Input statistics", win.headings.count, tableCount ?? -1, missing ?? -1)
                if index == 0 {
                    check(tableCount == 6 && win.headings.count == 7, "report headings and tables")
                    check(missing == 2, "report missing image placeholders")
                }
                check(overflow == false, "report viewport width")
                check(try report.file.encode() == bytes, "report exact round trip")
                let wide =
                    try await view.run(
                        "let t=document.querySelector('table.dense')?.parentElement;return t ? t.scrollWidth>t.clientWidth : null"
                    ) as? Bool
                if index == 0 || wide != nil { check(wide == true, "wide table scroll container") }
                let html = try await view.export(title: "文稿")
                let data = try await Pagination().make(html)
                let pdf = PDFDocument(data: data)!
                let all = (pdf.string ?? "").precomposedStringWithCompatibilityMapping
                func simple(_ s: String) -> String {
                    s.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
                }
                let text = simple(all)
                let matches = win.headings.filter { text.contains(simple($0.title)) }.count
                if index == 0 { check(pdf.pageCount > 1, "wide tables span multiple pages") }
                print("Input pagination", pdf.pageCount, "headings recovered", matches)
                check(matches == win.headings.count, "report PDF all headings")
                let blank = (0..<pdf.pageCount).filter { (pdf.page(at: $0)?.string ?? "").isEmpty }
                check(blank.isEmpty, "no blank PDF pages")
                let originalHeadings = win.headings
                win.setMode(3)
                await pause(140)
                check(win.writer.live.enabled && win.headings == originalHeadings, "report outline in instant mode")
                check(
                    try report.file.encode() == bytes && !report.isDocumentEdited,
                    "instant report byte round trip")
                win.setMode(1)
                check(win.writer.string == report.file.text, "return from instant report to split source")
                report.close()
            }
        } catch {
            check(false, "threw \(error)")
        }
        print("TOTAL", count, "FAILED", failures)
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
}

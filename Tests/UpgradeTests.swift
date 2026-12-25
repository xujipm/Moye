import AppKit
import Sparkle
import WebKit

extension Integration {
    /// Exercise the actual menu and Sparkle's preference store. This test
    /// executable has its own bundle identifier and never starts the scheduler.
    static func verifyUpdateMenu() {
        guard Bundle.main.bundleIdentifier == "me.xuji.moye.test",
            let app = NSApp.delegate as? ApplicationDelegate,
            let menu = NSApp.mainMenu?.items.first?.submenu,
            let manual = menu.item(withTitle: "检查更新…"),
            let automatic = menu.item(withTitle: "自动更新")?.submenu,
            let checks = automatic.item(withTitle: "每天检查更新"),
            let downloads = automatic.item(withTitle: "自动下载并在退出时安装")
        else {
            check(false, "update menu initialized in isolated application")
            return
        }
        let updates = app.updates
        let updater = updates.controller.updater
        let info = Bundle.main.infoDictionary!
        check(
            manual.target === updates.controller
                && manual.action == #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            "manual check targets the shared updater")
        check(
            info["SURequireSignedFeed"] as? Bool == true && info["SURequireFeedBundleIdentifier"] as? Bool == true
                && info["SUVerifyUpdateBeforeExtraction"] as? Bool == true
                && Data(base64Encoded: info["SUPublicEDKey"] as? String ?? "")?.count == 32
                && info["SUFeedURL"] as? String
                    == "https://github.com/xujipm/Moye/releases/latest/download/appcast.xml",
            "signed application-specific update feed")
        check(
            info["SUEnableAutomaticChecks"] as? Bool == true && info["SUAutomaticallyUpdate"] as? Bool == false
                && updater.updateCheckInterval == 86400, "daily checks and opt-in downloads")
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = false
        automatic.performActionForItem(at: automatic.index(of: downloads))
        check(
            updates.validateMenuItem(downloads) && downloads.state == .on && updater.automaticallyDownloadsUpdates,
            "download preference is wired")
        automatic.performActionForItem(at: automatic.index(of: checks))
        check(
            !updates.validateMenuItem(downloads) && downloads.state == .off
                && !updater.automaticallyChecksForUpdates,
            "disabling checks also disables automatic downloads")
        automatic.performActionForItem(at: automatic.index(of: checks))
        check(
            updates.validateMenuItem(checks) && checks.state == .on && updates.validateMenuItem(downloads)
                && downloads.state == .off, "downloads do not resume without consent")
    }

    static func verifyTable(_ dir: URL) async throws {
        let raw =
            "# 旅行备忘\n\n| 时间 | 地点 | 物品 |\n| :--- | :---: | ---: |\n"
            + "| 06:30 | 南码头 | 信纸\\|明信片 |\n| 08:30 | **小岛** | 地图 |\n\n下一站\n"
        let url = dir.appendingPathComponent("表格.md")
        try Data(raw.utf8).write(to: url)
        let original = raw as NSString
        let source = MarkdownTable.source(original, lines: Lines(raw), line: 4)
        check(
            source?.grid.rows[1][2] == "信纸|明信片" && source?.row(for: 4) == 1, "escaped Markdown cell and source row")
        check(
            source?.grid.markdown == original.substring(with: source!.range), "table text roundtrip and alignment")
        let escaped = "  | 海岸\\|日落 | 归程 | 船票 |" as NSString
        check(
            source?.column(
                in: escaped, line: NSRange(location: 0, length: escaped.length),
                caret: escaped.range(of: "归程").location) == 1,
            "escaped pipes and indentation do not shift the caret column")
        check(
            MarkdownTable.clipboard("A\tB\t\r\n\"北\t海\"\t\"岸\"\"线\"\t\"a\nb\"\n") == [
                ["A", "B", ""], ["北\t海", "岸\"线", "a\nb"],
            ], "quoted spreadsheet clipboard")
        var grid = MarkdownTable.empty
        check(
            !grid.paste(String(repeating: "x\t", count: 128), row: 0, column: 0) && grid == .empty,
            "excessive paste is atomic")
        check(!grid.paste("\"oops\trow", row: 0, column: 0), "invalid quotes are rejected")
        grid.removeRow(0)
        grid.removeColumn(0)
        grid.removeColumn(0)
        check(grid.height == 2 && grid.width == 1, "header and final column preserved")
        let fenced = "```md\n" + raw + "\n```"
        check(
            MarkdownTable.source(fenced as NSString, lines: Lines(fenced), line: 4) == nil,
            "leave code fences alone")
        let (doc, w) = try await openFixture(url)
        defer { doc.close() }
        let writer = w.writer
        let p = w.preview
        let cell = "document.querySelector('tbody tr td:nth-child(2)')"
        let inline = w.tableEditor
        let field = inline.field
        let proofing = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        _ = try await p.run("\(cell).click();return true")
        await pause(350)
        check(
            inline.active && w.window?.attachedSheet == nil && w.window?.firstResponder === field,
            "web click starts in-place editing without a sheet")
        check(inline.row == 1 && inline.column == 1 && field.string == "南码头", "preview focuses the clicked B2 cell")
        let pos =
            try await p.run("const b=\(cell).getBoundingClientRect();return [b.x,b.y,b.width,b.height]")
            as? [NSNumber]
        if let b = pos {
            check(
                abs(inline.fieldBox.frame.minX - w.preview.web.frame.minX - b[0].doubleValue) < 2
                    && abs(inline.fieldBox.frame.maxY - w.preview.web.frame.maxY + b[1].doubleValue) < 2,
                "input covers exact DOM cell bounds")
        }
        field.insertText("北", replacementRange: field.selectedRange())
        await pause(90)
        field.insertText("码头", replacementRange: field.selectedRange())
        await pause(280)
        check(
            writer.string.contains("北码头") && doc.file.text == writer.string && doc.isDocumentEdited,
            "cell input updates source and dirty state as you type")
        check(try await p.run("return \(cell).textContent") as? String == "北码头", "preview refreshes during edit")
        field.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await pause(170)
        check(inline.column == 2 && inline.row == 1 && field.string == "信纸|明信片", "tab to the next escaped cell")
        field.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        await pause(180)
        check(inline.column == 1 && field.string == "北码头", "shift tab returns")
        inline.finish()
        check(
            inline.fieldBox.superview == nil && inline.tools.superview == nil, "outside click removes all controls")
        doc.undoManager?.undo()
        await pause(200)
        check(writer.string == raw && !doc.isDocumentEdited, "one undo restores the original row and clean state")
        doc.undoManager?.redo()
        await pause()
        check(writer.string.contains("北码头"), "redo cell edits")
        doc.undoManager?.undo()
        await pause()
        w.setMode(3)
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        await pause(220)
        let point = NSPoint(
            x: writer.bounds.midX,
            y: writer.textContainerOrigin.y + writer.verticalOffset(for: w.lines.start(5)) + 12)
        let hit = writer.live.handleClick(point, in: writer)
        await pause(240)
        check(
            hit && w.mode == 3 && inline.active && inline.row == 2 && inline.column == 1
                && field.string == "**小岛**",
            "instant editing opens only the clicked Markdown cell")
        check(
            w.window?.firstResponder === field && w.window?.attachedSheet == nil,
            "keyboard stays inside the document")
        if proofing { try await proof(w, to: dir.appendingPathComponent("table.png")) }
        field.insertText("沙滩", replacementRange: field.selectedRange())
        await pause(180)
        check(writer.string.contains("沙滩"), "native live cell updates document")
        field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await pause(180)
        check(!inline.active && writer.string == raw && !doc.isDocumentEdited, "Escape reverts only this cell")
        w.editTable(line: 4, column: 1)
        await pause(120)
        check(
            inline.addRow.window === w.window && inline.addColumn.window === w.window,
            "row and column edge buttons mounted")
        inline.addRow.performClick(nil)
        await pause(120)
        inline.addColumn.performClick(nil)
        await pause(120)
        check(
            inline.grid.width == 4 && inline.grid.height == 4 && inline.row == 2 && inline.column == 2,
            "edge buttons insert at current row and column")
        inline.change(1)
        await pause(120)
        inline.change(3)
        await pause(120)
        check(inline.grid.width == 3 && inline.grid.height == 3, "delete inserted row and column")
        inline.focus(2, 1)
        inline.actions[2].performClick(nil)
        await pause(120)
        check(
            inline.grid.rules[1] == "---:" && writer.string.contains("| :--- | ---: | ---: |"),
            "alignment changes source")
        let before = writer.string
        inline.paste("西湾\t相机|胶卷\r\n海港\t地图\r\n")
        await pause(200)
        check(
            inline.grid.rows.last == ["", "海港", "地图"] && writer.string.contains("相机\\|胶卷")
                && writer.string.hasSuffix("\n\n下一站\n"),
            "spreadsheet paste expands without changing nearby paragraphs")
        let updated = writer.string
        inline.paste(String(repeating: "A\t", count: MarkdownTable.maxColumns))
        check(
            writer.string == updated && w.window?.firstResponder === field,
            "oversized paste is atomic and keeps focus")
        inline.finish()
        doc.undoManager?.undo()
        await pause(190)
        check(writer.string == before, "one undo removes spreadsheet paste")
        Prefs.set("theme", "paper")
        Prefs.set("mode", "dark")
        await pause(210)
        w.editTable(line: 4, column: 1)
        await pause(250)
        check(
            inline.tools.colors.dark && inline.fieldBox.colors.style == "paper",
            "inline editing adopts the manuscript palette")
        if proofing { try await proof(w, to: dir.appendingPathComponent("table-dark.png")) }
        inline.paste((0..<40).map { "岛屿 \($0)\t日程 \($0)" }.joined(separator: "\n"))
        await pause(200)
        inline.focus(40, 2)
        await pause(200)
        check(
            field.string == "日程 39" && inline.fieldBox.frame.intersects(w.scroll.frame),
            "long grid scrolls to the final cell")
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await pause(210)
        check(inline.row == 0 && inline.column == 2, "return wraps back to header")
        inline.finish()
        doc.undoManager?.undo()
        await pause(180)
        check(writer.string == before, "undo long grid after keyboard navigation")
        Prefs.set("mode", "light")
        Prefs.set("theme", "jade")
        w.setMode(0)
        writer.setSelectedRange(NSRange(location: original.range(of: "南码头").location, length: 0))
        w.editTable()
        check(
            (writer.string as NSString).substring(with: writer.selectedRange()) == "南码头" && !inline.active,
            "source shortcut selects current raw cell")
        w.setMode(3)
        writer.setSelectedRange(NSRange(location: writer.string.utf16.count, length: 0))
        let prior = writer.string
        w.editTable()
        await pause(240)
        check(
            inline.active && inline.grid.height == 2 && w.window?.attachedSheet == nil,
            "insert table in place without a sheet")
        inline.paste("列一\t列二\n🌊\t出海")
        await pause(240)
        check(
            writer.string.hasSuffix("| 列一 | 列二 |\n| --- | --- |\n| 🌊 | 出海 |\n"), "insert and paste a Unicode grid")
        inline.finish()
        doc.undoManager?.undo()
        await pause(100)
        doc.undoManager?.undo()
        await pause(130)
        check(writer.string == prior, "undo inserted grid and its paste")
        doc.updateChangeCount(.changeCleared)
        w.setMode(1)
    }

    static func openFixture(_ url: URL) async throws -> (MoyeDocument, Workspace) {
        let docs = NSDocumentController.shared
        let doc = try docs.makeDocument(withContentsOf: url, ofType: "net.daringfireball.markdown") as! MoyeDocument
        docs.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let w = doc.workspace!
        for _ in 0..<75 where !w.preview.ready || w.headings.isEmpty || w.preview.rendering { await pause(80) }
        if w.showsPreview { try await w.preview.awaitAssets() }
        await pause(250)
        return (doc, w)
    }

    static func verifyBlockUpdates(_ dir: URL) async throws {
        let url = dir.appendingPathComponent("即时输入.md")
        let raw = "# 输入测试\n\n正文内容\n\n| 编号 | 地点 |\n| --- | --- |\n| 01 | 海岸 |\n\n下一段\n"
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        w.setMode(3)
        await pause()
        let writer = w.writer
        let live = writer.live
        let before = live.blockParses
        func replace(_ old: String, _ new: String) {
            let range = (writer.string as NSString).range(of: old)
            guard range.location != NSNotFound else {
                check(false, "fixture range " + old)
                return
            }
            writer.insertText(new, replacementRange: range)
            writer.highlight()
        }
        replace("正文内容", "输入中文🌊")
        check(
            live.blockParses == before && writer.string.contains("输入中文🌊")
                && live.blockMapMatches(writer.string as NSString),
            "ordinary typing does not rescan block structure")
        replace("输入中文🌊", "```swift")
        check(
            live.blockParses > before && live.blockMapMatches(writer.string as NSString),
            "new code fence replaces later table structure")
        replace("```swift", "普通一行")
        check(live.blockMapMatches(writer.string as NSString), "removing fence restores existing table")
        replace("普通一行", "~~~\n代码🌊\n~~~")
        check(live.blockMapMatches(writer.string as NSString), "multi-line input reparses tilde fences")
        replace("| --- | --- |", "已经改为正文")
        check(live.blockMapMatches(writer.string as NSString), "removing delimiter row removes table")
        replace("已经改为正文", "| --- | --- |")
        check(
            live.blockMapMatches(writer.string as NSString) && w.lines.starts == Lines(writer.string).starts,
            "restored pipe delimiter and UTF-16 index agree with fresh parse")
        w.setMode(1)
    }

    static func verifyHistory(_ stage: String) async throws {
        let writing = stage == "write"
        let defaults = Prefs.defaults
        LayoutPreferences.reset()
        defaults.set(true, forKey: "rememberReading")
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/history-documents")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if writing { defaults.removeObject(forKey: ReadingHistory.storageKey) }
        let text = (0..<350).map { "## 海边 \($0)\n\n这里是第 \($0) 段。🌊 **白帆** 和远山。\n\n" }.joined()
        for mode in [0, 3, 2, 1] {
            let file = directory.appendingPathComponent("手记-\(mode).md")
            if writing { try Data(text.utf8).write(to: file) }
            defaults.set(mode, forKey: "viewMode")
            defaults.set(mode != 1, forKey: "sync")
            let (doc, w) = try await openFixture(file)
            let expectedLine = 230 + mode * 184
            let selection = NSRange(location: w.lines.start(expectedLine + 4), length: 2)
            let ratio = mode == 1 ? 0.78 : 0.41
            let p = w.preview
            let reference = "testVisibleLine-\(mode)"
            let position = "return scrollY/Math.max(1,document.documentElement.scrollHeight-innerHeight)"
            if writing {
                check(w.writer.selectedRange().location == 0, "unseen document starts at beginning \(mode)")
                w.writer.setSelectedRange(selection)
                if mode != 2 { w.restoreEditor(.line(CGFloat(expectedLine) + 0.25)) }
                if w.showsPreview {
                    _ = try await p.run(
                        "scrollTo(0, (document.documentElement.scrollHeight-innerHeight)*r);return true",
                        arguments: ["r": ratio])
                    for _ in 0..<24 where w.webPosition == nil { await pause(60) }
                    check(abs((w.webPosition?.ratio ?? -1) - ratio) < 0.02, "saw preview scroll in mode \(mode)")
                }
                await pause(220)
                // A long jump in a noncontiguous layout can adjust the proposed offset.
                // Compare the actual last visible paragraph across launches.
                if w.editing {
                    let seen = w.writer.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
                    check(abs(seen - CGFloat(expectedLine)) < 10, "fixture scrolled to target region \(mode)")
                    defaults.set(Double(seen), forKey: reference)
                }
                doc.close()
                let record = ReadingHistory.entries().first { $0.key == ReadingHistory.key(for: file) }
                if mode != 2 {
                    check(
                        abs((record?.firstLine ?? -9) - defaults.double(forKey: reference)) < 0.1,
                        "recorded visible paragraph \(mode)")
                }
                check(record?.caretLine == expectedLine + 4, "stored caret for document \(mode)")
            } else {
                check(w.writer.selectedRange() == selection, "restored exact caret and selection \(mode)")
                if mode != 2 {
                    let actual = w.writer.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
                    let saved = defaults.double(forKey: reference)
                    check(
                        saved > 0 && abs(actual - saved) < 0.25,
                        "editor anchor for \(mode) got \(actual) vs \(saved)")
                    defaults.removeObject(forKey: reference)
                }
                if w.showsPreview {
                    let actual = try await p.run(position) as? Double ?? -1
                    check(abs(actual - ratio) < 0.035, "restored web position for \(mode) got \(actual)")
                }
                check(w.writer.string == text && !doc.isDocumentEdited, "resume without source changes \(mode)")
                doc.close()
            }
        }
        let actual = ReadingHistory.entries().map(\.key)
        let expected = (0...3).compactMap {
            ReadingHistory.key(for: directory.appendingPathComponent("手记-\($0).md"))
        }
        check(actual.count == 4 && Set(actual) == Set(expected), "independent document positions (\(actual.count))")
        check(ReadingHistory.key(for: nil) == nil, "untitled document is not shared")
        if !writing {
            let file = directory.appendingPathComponent("手记-3.md")
            defaults.set(false, forKey: "rememberReading")
            let (doc, w) = try await openFixture(file)
            check(w.writer.selectedRange().location == 0 && w.scroll.contentView.bounds.minY < 1, "memory disabled")
            doc.close()
            defaults.set(true, forKey: "rememberReading")
            try Data("# 新文稿\n\n🌊\n".utf8).write(to: file)
            let (short, workspace) = try await openFixture(file)
            check(workspace.writer.selectedRange().location == 0, "safe after external truncation")
            short.close()
        }
        defaults.set(true, forKey: "sync")
        LayoutPreferences.reset()
        defaults.synchronize()
    }
}

extension Integration {
    static func verifyPictures(_ dir: URL) async throws {
        let prose = "日落之前，小船驶入了海湾。"
        let raw = "# 海边相册\n\n![灯塔🌊](coast.png \"海岸\")\n\n\(prose)\n\n![海湾全景](coast.png)\n"
        let file = dir.appendingPathComponent("海边相册.md")
        try Data(raw.utf8).write(to: file)
        let bytes = try Data(contentsOf: dir.appendingPathComponent("coast.png"))
        let (doc, w) = try await openFixture(file)
        defer { doc.close() }
        let writer = w.writer
        let p = w.preview
        let selected = (raw as NSString).range(of: prose)
        writer.setSelectedRange(selected)
        let ref = PictureReference("![🌊|220](<海 边.png> \"标题\")")
        check(ref?.width == 220 && ref?.path == "海 边.png", "numeric alt suffix and quoted title")
        check(PictureReference("![宽\\|320](a.png)")?.width == nil, "escaped | is literal")
        w.resizePicture(line: 2, width: 360)
        await pause()
        check(
            writer.string == raw.replacingOccurrences(of: "灯塔🌊", with: "灯塔🌊|360")
                && (writer.string as NSString).substring(with: writer.selectedRange()) == prose,
            "scaling keeps title and mapped selection")
        try await p.awaitAssets()
        let widths = try await p.run("return Array.from(document.images,x=>x.width)") as? [Int]
        check(
            widths?.count == 2 && widths?[0] == 360 && widths?[1] != 360,
            "two uses of one picture keep independent widths")
        func drag(_ change: Int, cancel: Bool) async throws {
            _ = try await p.run(
                """
                const img=document.images[0], handle=document.querySelector('.picture-grip')
                img.dispatchEvent(new PointerEvent('pointerover',{bubbles:true}))
                if(handle.hidden) throw Error('invisible grip')
                const box=handle.getBoundingClientRect()
                const fire=(name,distance)=>handle.dispatchEvent(new PointerEvent(name,{
                  pointerId:99,clientX:box.x+distance,clientY:box.y,button:0,bubbles:true,cancelable:true
                }))
                fire('pointerdown',0);fire('pointermove',amount)
                if(cancel) window.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))
                else fire('pointerup',amount)
                return true
                """, arguments: ["amount": change, "cancel": cancel])
            await pause(260)
            try await p.awaitAssets()
        }
        try await drag(-40, cancel: true)
        check(
            try await p.run("return document.images[0].width") as? Int == 360 && writer.string.contains("|360]"),
            "Escape restores web width and source")
        try await drag(-50, cancel: false)
        check(writer.string.contains("🌊|260]") && writer.string == doc.file.text, "WebKit resize writes width once")
        let html = try await p.export(title: "照片")
        check(
            html.contains("width=\"260\"") && html.contains("alt=\"灯塔🌊\"")
                && !html.contains("picture-grip") && !html.contains("data-picture"),
            "HTML keeps size but drops controls")
        doc.undoManager?.undo()
        await pause()
        check(writer.string.contains("|360]"), "single undo of the web gesture")
        check(
            (writer.string as NSString).substring(with: writer.selectedRange()) == prose,
            "undo returns to original selection")
        doc.undoManager?.redo()
        await pause(180)
        check(
            writer.string.contains("|260]")
                && (writer.string as NSString).substring(with: writer.selectedRange()) == prose,
            "redo preserves selection")
        doc.undoManager?.undo()
        await pause()
        w.setMode(3)
        await pause()
        func hover() -> PictureHandle {
            let center = NSPoint(
                x: writer.bounds.midX,
                y: writer.textContainerOrigin.y + writer.verticalOffset(for: w.lines.start(2)) + 30)
            let grip = writer.pictureHandle
            grip.hover(writer.live.pictureHit(center, view: writer))
            return grip
        }
        let grip = hover()
        check(
            !grip.isHidden && grip.hit?.rect.width == 360 && grip.hit?.rect.height == 135,
            "instant aspect and corner grip")
        let win = w.window!
        if let hit = grip.hit, let content = win.contentView {
            let corner = writer.convert(NSPoint(x: grip.frame.midX, y: grip.frame.midY), to: content.superview)
            check(content.hitTest(corner) === grip, "image grip receives mouse events")
            grip.hover(nil)
            let location = writer.convert(NSPoint(x: hit.rect.midX, y: hit.rect.midY), to: nil)
            let move = NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            writer.mouseMoved(with: move)
            check(
                win.acceptsMouseMovedEvents && !grip.isHidden && grip.hit?.line == hit.line,
                "native hover shows grip")
        }
        func pointer(_ type: NSEvent.EventType, _ x: CGFloat, count: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 200), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
        }
        grip.mouseDown(with: pointer(.leftMouseDown, 300))
        grip.mouseDragged(with: pointer(.leftMouseDragged, 240))
        check(
            writer.live.pictureDraft?.width == 240 && writer.string.contains("|360]"),
            "drag is an uncommitted native preview")
        check(
            w.cancelResize() && writer.live.pictureDraft == nil && writer.string.contains("|360]"),
            "escape cancels native drag")
        _ = hover()
        grip.mouseDown(with: pointer(.leftMouseDown, 300))
        grip.mouseDragged(with: pointer(.leftMouseDragged, 275))
        grip.mouseDragged(with: pointer(.leftMouseDragged, 220))
        grip.mouseUp(with: pointer(.leftMouseUp, 220))
        await pause()
        check(
            writer.string.contains("|200]") && hover().hit?.rect.width == 200,
            "native release applies width with two drag events")
        doc.undoManager?.undo()
        await pause()
        check(writer.string.contains("|360]") && hover().hit?.rect.width == 360, "undo entire native resize")
        hover().mouseDown(with: pointer(.leftMouseDown, 300, count: 2))
        await pause()
        check(writer.string == raw, "double-click reset keeps source spelling")
        w.setMode(1)
        await pause(350)
        try await p.awaitAssets()
        _ = try await p.run("document.images[0].click();return true")
        await pause(370)
        let viewer = w.viewer
        check(
            viewer?.picture.image != nil && viewer?.panel.sheetParent === w.window,
            "picture click opens native zoom")
        viewer?.actual()
        check(viewer?.picture.frame.width == 1600, "actual image size")
        viewer?.fit()
        check((viewer?.picture.frame.width ?? 10000) < 1600, "fit image")
        viewer?.close()
        await pause(380)
        check(writer.string == raw && w.viewer == nil, "zoom doesn't edit text")
        check(
            try Data(contentsOf: dir.appendingPathComponent("coast.png")) == bytes, "resize never writes original")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            w.resizePicture(line: 2, width: 350)
            writer.setSelectedRange(NSRange(location: writer.string.utf16.count, length: 0))
            await pause()
            try await p.awaitAssets()
            _ = try await p.run(
                "document.images[0].dispatchEvent(new PointerEvent('pointerover',{bubbles:true}));return true")
            try await proof(w, to: dir.appendingPathComponent("picture.png"))
        }
        doc.updateChangeCount(.changeCleared)
    }
}

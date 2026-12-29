import AppKit
import WebKit

extension Integration {
    static func verifyIteration(_ dir: URL) async throws {
        try await verifyDirectory(dir)
        try await verifyTitleHierarchy(dir)
        if ProcessInfo.processInfo.environment["MOYE_DIRECTORY_TEST"] != nil { return }
        try await verifyInk(dir)
        try await verifyWriting(dir)
        try await verifyScenes(dir)
        if ProcessInfo.processInfo.environment["MOYE_INK_TEST"] != nil { return }
        try await verifyPalettes(dir)
        if ProcessInfo.processInfo.environment["MOYE_COLOR_TEST"] != nil { return }
        try await verifyAppearance(dir)
        try await verifySearch(dir)
        if ProcessInfo.processInfo.environment["MOYE_APPEARANCE_TEST"] != nil { return }
        try await verifyCodeBlocks(dir)
        if ProcessInfo.processInfo.environment["MOYE_CODE_TEST"] != nil { return }
        try await verifyQuickInsert(dir)
        if ProcessInfo.processInfo.environment["MOYE_INSERT_TEST"] != nil { return }
        try await verifyRichPaste(dir)
        try await verifyImageResources(dir)
        try await verifyVersions(dir)
        try await verifyOutlineEditing(dir)
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await tableProofs(dir)
        }
        LayoutPreferences.reset()
        Prefs.set("theme", "jade")
        Prefs.set("mode", "light")
    }
    static func verifyOutlineEditing(_ dir: URL) async throws {
        let url = dir.appendingPathComponent("关于海岛.md")
        let intro = "# 关于海岛\n\n记录沿途的风和潮汐。\n\n"
        let a = "## 渡轮\n\n海上 🌊\n\n### 时刻表\n\n周末早班\n\n### 行李\n\n两件"
        let b = "## 岛上漫步\n\n北岸和灯塔\n\n### 时刻表\n\n先去灯塔"
        let c = "## 返程\n\n末班船"
        let raw = intro + [a, b, c].joined(separator: "\n\n")
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        w.showOutline(true)
        await pause(210)
        check(w.headings.count == 7 && w.visibleHeadings.count == 7, "outline all levels")
        check(w.outline.ends == [7, 4, 3, 4, 6, 6, 7], "outline includes whole child sections")
        let arrow = NSButton()
        arrow.tag = 1
        w.toggleSection(arrow)
        check(w.visibleHeadings == [0, 1, 4, 5, 6] && w.toc.numberOfRows == 5, "collapse child headings")
        w.jump(w.headings[3].line)
        check(w.toc.selectedRow == 1, "collapsed parent follows selection")
        w.outlineSearch.stringValue = "时刻表"
        w.searchHeadings()
        check(
            w.visibleHeadings == [2, 5] && w.toc.numberOfRows == 2, "search finds duplicates inside folded sections"
        )
        w.toc.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        w.outlineClicked()
        check(
            w.writer.selectedRange().location == w.lines.start(w.headings[5].line),
            "filtered jump uses original line")
        check(w.tableView(w.toc, pasteboardWriterForRow: 0) == nil, "no ambiguous drags while searching")
        w.outlineSearch.stringValue = "不存在"
        w.searchHeadings()
        check(!w.emptyOutline.isHidden && w.toc.numberOfRows == 0, "empty search")
        w.outlineSearch.stringValue = ""
        w.searchHeadings()
        check(w.visibleHeadings == [0, 1, 4, 5, 6], "clearing search retains folds")
        w.toggleSections()
        w.toggleSections()
        check(w.visibleHeadings == [0], "collapse all")
        w.toggleSections()
        check(
            w.visibleHeadings.count == 7 && w.tableView(w.toc, pasteboardWriterForRow: 1) != nil,
            "drag an expanded section")
        check(
            !w.moveSection(1, before: 3) && !w.moveSection(1, before: 4) && w.writer.string == raw,
            "no drop inside subtree or at original position")
        check(w.moveSection(1, before: 7), "move first section to end")
        await pause(330)
        let moved = intro + [b, c, a].joined(separator: "\n\n")
        check(
            w.writer.string == moved && w.headings[4].title == "渡轮",
            "drag moves nested section without adding final newline")
        doc.undoManager?.undo()
        await pause(380)
        check(w.writer.string == raw && !doc.isDocumentEdited, "one undo restores tree and exact line endings")
        check(w.moveSection(6, before: 1), "move final section to front")
        await pause(330)
        check(
            w.writer.string == intro + [c, a, b].joined(separator: "\n\n"),
            "move upwards with Unicode and no terminal newline")
        doc.undoManager?.undo()
        await pause(350)
        w.showOutline(false)
    }

    static func tableProofs(_ dir: URL) async throws {
        let url = dir.appendingPathComponent("环岛日记.md")
        let raw = """
            # 周末环岛计划

            第一班渡轮从南码头出发。午后沿北岸步道去灯塔，傍晚在西湾等日落。

            ## 周六行程

            | 时间 | 地点 | 安排 | 停留 |
            | :--- | :--- | :--- | ---: |
            | 06:30 | 南码头 | 乘早班船 | 45 分钟 |
            | 08:15 | 老渔市 | 早餐、买橘子 | 1 小时 |
            | 10:30 | 山顶灯塔 | 寄明信片 | 40 分钟 |
            | 14:00 | 北岸步道 | 沿海徒步 | 2 小时 |
            | 17:30 | 西湾沙滩 | 野餐、看日落 | 90 分钟 |

            ## 随身物品

            - [x] 船票和证件
            - [ ] 相机、备用电池和一卷胶片
            - [ ] 防晒衣和水壶

            ## 周日返程

            ### 回程船票

            从北码头坐十点的船。

            ### 公交线路

            出站后换乘公交车。
            """
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        guard let win = w.window else { return }
        let frame = win.frame
        win.setContentSize(NSSize(width: 960, height: 664))
        w.setMode(3)
        w.writer.setSelectedRange(NSRange(location: 0, length: 0))
        await pause(260)
        w.editTable(line: 10, column: 2)
        await pause(290)
        check(w.tableEditor.active && w.tableEditor.field.string == "寄明信片", "instant proof uses a live cell")
        try await proof(w, to: dir.appendingPathComponent("inline.png"))
        Prefs.set("mode", "dark")
        await pause(350)
        check(
            w.tableEditor.active && w.tableEditor.fieldBox.colors.dark, "theme switch retains inline editing focus")
        try await proof(w, to: dir.appendingPathComponent("inline-dark.png"))
        Prefs.set("mode", "light")
        w.setMode(2)
        await pause(500)
        w.editTable(line: 9, column: 1)
        await pause(350)
        check(
            w.tableEditor.active && w.tableEditor.field.superview != nil
                && win.firstResponder === w.tableEditor.field, "preview-only proof has focus")
        try await proof(w, to: dir.appendingPathComponent("inline-preview.png"))
        w.tableEditor.finish()
        w.setMode(3)
        win.setContentSize(NSSize(width: 1110, height: 735))
        w.showOutline(true)
        w.jump(w.headings[1].line)
        w.scroll.contentView.scroll(to: .zero)
        await pause(200)
        try await proof(w, to: dir.appendingPathComponent("sections.png"))
        w.showOutline(false)
        w.setMode(1)
        win.setFrame(frame, display: false)
    }
}

extension Integration {
    static func verifyRichPaste(_ dir: URL) async throws {
        let html = """
            Version:1.0
            <html><head><title>跳过</title></head><body>页眉<!--StartFragment-->
            <p class="MsoHeading2">渡轮时刻</p>
            <p class="MsoNormal">带上<span style="font-weight: 700">相机</span>和<em>胶卷</em>。</p>
            <p class="MsoListParagraph" style="mso-list:l0 level1 lfo1"><span style="mso-list:Ignore">·</span>明信片</p>
            <p class="MsoListParagraph">• 船票</p>
            <p><a href="https://example.org/sea(a)">航线</a></p>
            <script>ignore()</script>
            <!--EndFragment-->页脚</body></html>
            """
        let md = RichPaste.html(html) ?? ""
        check(md.hasPrefix("## 渡轮时刻\n\n") && md.contains("带上**相机**和*胶卷*。"), "Word title and inline styles")
        check(
            md.contains("- 明信片\n- 船票") && md.contains("[航线](https://example.org/sea%28a%29)"), "Word list and link")
        check(!md.contains("页") && !md.contains("ignore()"), "ignores document wrappers and scripts")
        let web = """
            <h1>航线</h1><blockquote><p>岛屿</p></blockquote><ul><li>甲<ul><li>乙</li></ul></li><li>丙</li></ul>
            <ol start="3"><li>天气</li><li>气温</li></ol><p><del>雨</del> <code>a|b</code></p>
            <table><thead><tr><th>时间</th><th style="text-align: right">位置</th></tr></thead>
            <tbody><tr><td>08:00</td><td>东|西</td></tr><tr><td>09:00</td><td>南</td></tr></tbody></table>
            <pre>let n = 2 &lt; 3</pre>
            """
        let result = RichPaste.html(web) ?? ""
        check(
            result.contains("# 航线") && result.contains("> 岛屿") && result.contains("- 甲\n  - 乙\n- 丙")
                && result.contains("3. 天气\n4. 气温"), "nested, ordered lists and blockquotes")
        check(
            result.contains("~~雨~~") && result.contains("`a|b`") && result.contains("```\nlet n = 2 < 3\n```"),
            "strikethrough, inline and fenced code")
        check(
            result.contains("| 时间 | 位置 |\n| --- | ---: |\n| 08:00 | 东\\|西 |\n| 09:00 | 南 |"),
            "web table preserves pipes and alignment")
        let unsafe =
            RichPaste.html(
                "<p><a href='javascript:x'>链接</a><b>安全</b><img src='file:///private/example.png' alt='图片'></p>")
            ?? ""
        check(
            unsafe.contains("安全") && !unsafe.contains("javascript:") && !unsafe.contains("file:"),
            "unsafe schemes never become Markdown destinations")
        check(
            RichPaste.html("<!DOCTYPE a [<!ENTITY name SYSTEM 'http://example.invalid/'>]><p><b>&name;</b></p>")
                == nil, "external entities rejected without fetching")
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.setString("原始内容", forType: .string)
        pb.setData(Data(html.utf8), forType: .html)
        check(RichPaste.markdown(from: pb) == md, "pasteboard HTML preferred to fallback text")
        let url = dir.appendingPathComponent("剪贴板测试.md")
        let original = "# 粘贴测试\n\n选区"
        try Data(original.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        w.writer.setSelectedRange((original as NSString).range(of: "选区"))
        check(w.writer.pasteContent(pb) && w.writer.string == "# 粘贴测试\n\n" + md, "paste replaces current selection")
        await pause(220)
        doc.undoManager?.undo()
        await pause(190)
        check(w.writer.string == original && !doc.isDocumentEdited, "rich paste is one undo step")
        let rich = NSMutableAttributedString(string: "带上相机去海边", attributes: [.font: NSFont.systemFont(ofSize: 15)])
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 15), range: NSRange(location: 2, length: 2))
        rich.addAttribute(.link, value: URL(string: "https://example.org")!, range: NSRange(location: 5, length: 2))
        let bytes = try rich.data(
            from: NSRange(location: 0, length: rich.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        pb.clearContents()
        pb.setData(bytes, forType: .rtf)
        let rtf = RichPaste.markdown(from: pb) ?? ""
        check(rtf.contains("**相机**") && rtf.contains("[海边](https://example.org"), "RTF bold and link")
        pb.clearContents()
        pb.setString("**Markdown**\n\n0123", forType: .string)
        pb.setString("<div>**Markdown**</div><div>0123</div>", forType: .html)
        check(!w.writer.pasteContent(pb), "plain clipboard wrappers keep source text intact")
    }
}

extension Integration {
    static func saveDocument(_ doc: MoyeDocument, to url: URL, as operation: NSDocument.SaveOperationType)
        async throws
    {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            doc.save(to: url, ofType: "net.daringfireball.markdown", for: operation) { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            }
        }
    }
    static func verifyImageResources(_ dir: URL) async throws {
        let fm = FileManager.default
        let root = dir.appendingPathComponent("资源文稿")
        let copy = dir.appendingPathComponent("目标文稿")
        let images = root.appendingPathComponent("images")
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        try fm.createDirectory(at: copy, withIntermediateDirectories: true)
        let data = try Data(contentsOf: dir.appendingPathComponent("coast.png"))
        for name in ["海 岛.png", "图.png", "未引用.png"] { try data.write(to: images.appendingPathComponent(name)) }
        try data.write(to: root.appendingPathComponent("参考.png"))
        let url = root.appendingPathComponent("含图片.md")
        let target = copy.appendingPathComponent("新名称.md")
        var file = TextFile()
        file.encoding = .utf16LittleEndian
        file.bom = Data([0xff, 0xfe])
        file.eol = "\r\n"
        file.text = """
            # 含图片

            ![海岛|230](<images/海 岛.png> "海面")

            ![第二次](images/海%20岛.png)

            ![图](./images/图.png)

            参考 ![照片][ref] 以及 ![缺图](images/missing.png)

            [ref]: 参考.png

            ~~~md
            ![忽略](images/未引用.png)
            ~~~

            `![代码](images/未引用.png)`
            ![忽略](https://example.invalid/hello.png)
            """
        let original = try file.encode()
        try original.write(to: url)
        let refs = try ImageResource.list(file.text, in: root)
        check(
            refs.count == 4 && refs[0].count == 2 && refs[0].line == 2 && refs.last?.url == nil,
            "resource counts, reference-style image, missing asset")
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        let menu = NSMenu()
        w.populateImages(menu)
        check(
            menu.items.first?.title.contains("4 张本地图片 · 1 张不可用") == true
                && menu.items.contains(where: {
                    $0.title.contains("海 岛.png") && $0.submenu?.items.first?.representedObject as? URL != nil
                }), "image menu links to local items and counts missing images")
        if let first = menu.items.first(where: { $0.title.contains("海 岛.png") })?.submenu {
            first.performActionForItem(at: first.items.count - 1)
        }
        check(w.writer.selectedRange().location == w.lines.start(2), "jump to actual image source")
        let conflict = Data("原文件".utf8)
        let conflictURL = copy.appendingPathComponent("参考.png")
        try conflict.write(to: conflictURL)
        do {
            try await saveDocument(doc, to: target, as: .saveAsOperation)
            check(false, "name conflict blocked")
        } catch {
            check(
                (try Data(contentsOf: conflictURL)) == conflict && !fm.fileExists(atPath: target.path)
                    && !fm.fileExists(atPath: copy.appendingPathComponent("images").path),
                "conflict rolls back only newly copied images")
            check(doc.fileURL?.path == url.path, "failed Save As leaves document URL untouched")
        }
        try data.write(to: conflictURL)
        try await saveDocument(doc, to: target, as: .saveAsOperation)
        await pause(380)
        check(
            doc.fileURL?.path == target.path && w.preview.folder?.path == copy.path,
            "Save As updates live asset base")
        let copiedBytes = try Data(contentsOf: target)
        let sourceBytes = try Data(contentsOf: url)
        check(
            copiedBytes == original && sourceBytes == original, "Save As preserves UTF16 BOM, CRLF and source bytes"
        )
        let names = try fm.contentsOfDirectory(atPath: copy.appendingPathComponent("images").path)
        check(Set(names) == Set(["海 岛.png", "图.png"]), "only referenced assets copied")
        check(
            try Data(contentsOf: copy.appendingPathComponent("images/海 岛.png")) == data,
            "copied picture bytes unchanged")
        check(
            try await w.preview.run("return Array.from(document.images).filter(x=>x.naturalWidth>0).length") as? Int
                == 4, "copied images render in new folder")
        let extra = dir.appendingPathComponent("链接测试")
        try fm.createDirectory(at: extra, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: extra.appendingPathComponent("images"), withDestinationURL: dir)
        do {
            try ImageMigration().prepare(url, to: extra.appendingPathComponent("文稿.md"), text: file.text)
            check(false, "target link blocked")
        } catch {
            check(
                !fm.fileExists(atPath: dir.appendingPathComponent("海 岛.png").path),
                "rejects destination folder symlink")
        }
        let same = ImageMigration()
        try same.prepare(url, to: root.appendingPathComponent("相同目录.md"), text: file.text)
        check(same.copied == 0, "same directory leaves resources untouched")
        let blocked = try ImageResource.list("![越界](../coast.png) ![隐藏](.private.png)", in: root)
        check(
            blocked.count == 2 && blocked.allSatisfy { $0.url == nil }, "outside and hidden paths are not migrated")
    }
}

extension Integration {
    static func verifyVersions(_ dir: URL) async throws {
        let url = dir.appendingPathComponent("海岛出行清单.md")
        let before = """
            # 海岛出行清单

            ## 出发前
            - [x] 订好周六的船票
            - [ ] 确认天气

            ## 随身物品
            - 胶片相机
            - 两瓶水

            ## 返程
            乘周日 16:30 的末班船。
            """
        let current = before.replacingOccurrences(of: "[ ]", with: "[x]").replacingOccurrences(
            of: "两瓶水", with: "保温杯\n- 防晒衣")
        let extra = current.replacingOccurrences(of: "16:30", with: "15:20").appending("\n\n记得给家里寄明信片。")
        let diff = VersionDiff(before, current)
        check(
            diff.added == 3 && diff.removed == 2
                && diff.rows.contains(where: { $0.kind == .removal && $0.text.contains("两瓶水") }),
            "diff distinguishes additions and removals")
        check(
            VersionDiff(before, before).rows.isEmpty && VersionDiff("", "正文").added == 1,
            "identical and empty version differences")
        let big = VersionDiff(String(repeating: "a\n", count: 2001), String(repeating: "b\n", count: 2001))
        check(big.limited && big.rows.count <= 2501, "large diff caps expensive edit work")
        let oldPreference = Prefs.defaults.object(forKey: DocumentVersions.preference)
        Prefs.defaults.set(true, forKey: DocumentVersions.preference)
        defer { Prefs.defaults.set(oldPreference, forKey: DocumentVersions.preference) }
        let archive = DocumentVersions(url)!
        check(
            archive.folder.path.contains("/.build/TestVersions/")
                && !archive.folder.path.contains(url.lastPathComponent) && DocumentVersions(nil) == nil,
            "private path key and untitled exclusion")
        try Data(before.utf8).write(to: url)
        check(archive.folder == DocumentVersions(url)?.folder, "history key stable before and after URL exists")
        do {
            let (doc, w) = try await openFixture(url)
            defer {
                doc.updateChangeCount(.changeCleared)
                doc.close()
            }
            check(try archive.list().isEmpty, "opening alone creates no snapshots")
            w.writer.replace(Change(NSRange(location: 0, length: w.lines.length), current))
            await pause(140)
            try await saveDocument(doc, to: url, as: .saveOperation)
            let saved = try archive.list()
            check(
                saved.count == 2 && saved.first?.kind == .saved && saved.last?.kind == .original,
                "manual save records both sides")
            if let first = saved.first {
                let perms =
                    try FileManager.default.attributesOfItem(atPath: first.url.path)[.posixPermissions] as? Int
                check(
                    perms == 0o600 && (try? first.data()) == Data(current.utf8),
                    "snapshot byte integrity and owner-only permissions")
            }
            w.createSnapshot()
            check(try archive.list().count == 2, "duplicate snapshot suppressed")
        }
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        let originalFrame = w.window!.frame
        w.window?.setContentSize(NSSize(width: 962, height: 576))
        w.writer.replace(Change(NSRange(location: 0, length: w.lines.length), extra))
        await pause(240)
        let toolbar = w.window?.toolbar?.isVisible
        w.showVersions()
        guard let page = w.versions else {
            check(false, "opens version browser")
            return
        }
        check(
            page.entries.count == 2 && page.window === w.window && w.window?.attachedSheet == nil,
            "history lives inside document after reopening")
        guard page.entries.count == 2 else {
            page.dismiss()
            return
        }
        page.list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        for _ in 0..<20 where page.selectedText == nil { await pause(50) }
        await pause(220)
        check(
            page.selectedText == before && page.restore.isEnabled && page.content.string.contains("两瓶水"),
            "select previous version and compare against unsaved draft")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("versions.png"))
        }
        page.restore.performClick(nil)
        await pause(260)
        check(
            w.versions == nil && w.window?.toolbar?.isVisible == toolbar && w.writer.string == before
                && doc.file.text == before && doc.isDocumentEdited,
            "restore returns to editor as an undoable change")
        let saved = try archive.list()
        check(
            saved.first?.kind == .recovery && (try? saved.first?.data()) == Data(extra.utf8),
            "restoring protects dirty draft with a recoverable snapshot")
        check(try Data(contentsOf: url) == Data(current.utf8), "restore does not overwrite disk immediately")
        doc.undoManager?.undo()
        await pause(260)
        check(w.writer.string == extra && doc.file.text == extra, "undo restore recovers all unsaved changes")
        w.window?.setFrame(originalFrame, display: false)
        let automatic = DocumentVersions(dir.appendingPathComponent("自动测试.md"))!
        automatic.afterSave(before: nil, after: Data("a".utf8), automatic: true) {
            check(false, "auto archive request")
        }
        automatic.afterSave(before: nil, after: Data("b".utf8), automatic: true) {
            check(false, "auto archive request")
        }
        check(try automatic.list().count == 1, "automatic snapshots are spaced out")
        Prefs.defaults.set(false, forKey: DocumentVersions.preference)
        automatic.afterSave(before: nil, after: Data("b".utf8), automatic: false) {
            check(false, "disabled auto archive request")
        }
        check(try automatic.list().count == 1, "disabled auto versions leave manual history intact")
        for n in 1...34 { try automatic.store(Data("\(n)".utf8), kind: .manual) }
        let retained = try automatic.list()
        check(
            retained.count == DocumentVersions.limit && (try? retained.first?.data()) == Data("34".utf8),
            "bounded history retains newest")
        try automatic.clear()
        let empty = try automatic.list().isEmpty
        check(try archive.list().count == 3 && empty, "clear affects only the chosen document")
        w.showVersions()
        w.versions?.dismiss()
        check(
            w.versions == nil && w.window?.toolbar?.isVisible == toolbar, "close history restores toolbar exactly")
    }
}

extension Integration {
    static func verifyQuickInsert(_ dir: URL) async throws {
        let hints = CodeLanguage.choices.filter { !$0.quickHint.isEmpty }
        check(
            hints.count >= 3
                && hints.allSatisfy { item in
                    let hint = item.quickHint
                    let request = InsertCommand.Request.parse(
                        hint as NSString, lines: Lines(hint),
                        selection: NSRange(location: hint.utf16.count, length: 0))
                    return request?.language == item.id && request?.matches.first?.kind == .code
                }, "language picker only shows usable short commands")
        let url = dir.appendingPathComponent("创作手记.md")
        let raw = "# 海岛手记\n\n傍晚沿海堤散步，经过一座白色的灯塔。下面记下明天的行程。\n\n"
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        let editor = w.writer
        let menu = w.quickInsert
        let win = w.window!
        let frame = win.frame
        defer {
            menu.dismiss()
            w.setMode(1)
            win.setFrame(frame, display: false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        win.setContentSize(NSSize(width: 930, height: 585))
        w.setMode(3)
        win.makeKeyAndOrderFront(nil)
        let input = NSRange(location: NSNotFound, length: 0)
        func type(_ value: String) { editor.insertText(value, replacementRange: input) }
        func key(_ selector: Selector) { editor.doCommand(by: selector) }
        func reset(_ text: String) {
            menu.dismiss()
            w.tableEditor.finish()
            win.makeFirstResponder(editor)
            editor.replace(Change(NSRange(location: 0, length: w.lines.length), text))
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        await pause(160)
        type("/")
        await pause(180)
        check(
            menu.visible && menu.choices.count >= 12 && menu.current?.kind == .table
                && win.firstResponder === editor, "typed slash opens quick insert without stealing keyboard focus")
        check(w.scroll.frame.contains(menu.frame), "quick insert stays in editor")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("slash.png"))
        }
        key(#selector(NSResponder.moveRight(_:)))
        key(#selector(NSResponder.moveRight(_:)))
        key(#selector(NSResponder.moveUp(_:)))
        await pause(150)
        check(menu.mode == .dimensions && menu.rows == 2 && menu.columns == 4, "keyboard chooses table dimensions")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("dimensions.png"))
        }
        key(#selector(NSResponder.insertNewline(_:)))
        await pause(210)
        check(
            !menu.visible && w.tableEditor.active && w.tableEditor.grid.height == 2 && w.tableEditor.grid.width == 4
                && w.tableEditor.row == 0 && w.tableEditor.column == 0,
            "insert grid and immediately edit first cell")
        w.tableEditor.finish()
        doc.undoManager?.undo()
        await pause(160)
        check(editor.string == raw + "/" && !menu.visible, "one undo restores literal command without reopening")
        reset(raw)
        type("／")
        editor.setMarkedText("biao", selectedRange: NSRange(location: 4, length: 0), replacementRange: input)
        await pause(90)
        check(
            editor.hasMarkedText() && !menu.visible && !menu.handle(#selector(NSResponder.insertNewline(_:))),
            "IME candidate selection takes priority")
        type("表格")
        await pause(140)
        check(
            menu.visible && menu.choices.count == 1 && menu.current?.kind == .table,
            "fullwidth slash and committed Chinese keyword")
        key(#selector(NSResponder.cancelOperation(_:)))
        await pause(130)
        check(!menu.active && editor.string == raw + "／表格", "Escape leaves typed text untouched")
        reset(raw)
        type("/")
        type("3x4")
        await pause(120)
        key(#selector(NSResponder.insertTab(_:)))
        await pause(140)
        check(
            w.tableEditor.active && w.tableEditor.grid.height == 3 && w.tableEditor.grid.width == 4,
            "direct slash dimensions plus Tab")
        reset(raw)
        type("/")
        key(#selector(NSResponder.moveDown(_:)))
        key(#selector(NSResponder.insertNewline(_:)))
        key(#selector(NSResponder.moveDown(_:)))
        await pause(130)
        check(menu.mode == .languages && menu.index == 1, "code entry offers language picker")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("languages.png"))
        }
        key(#selector(NSResponder.insertNewline(_:)))
        type("print('海岛')")
        await pause(170)
        check(
            editor.string == raw + "```python\nprint('海岛')\n```\n",
            "selected language fences leave caret inside code")
        for (query, expected) in [
            ("code swift", "```swift\n\n```\n"), ("js", "```javascript\n\n```\n"), ("待办", "- [ ] "), ("h2", "## "),
            ("quote", "> "), ("链接", "[链接文字](https://)"), ("图片", "![图片说明](图片地址)"), ("fgx", "---\n"),
        ] {
            reset(raw)
            type("/")
            type(query)
            key(#selector(NSResponder.insertNewline(_:)))
            check(editor.string == raw + expected, "insert module " + query)
        }
        for start in ["https:", "上一句", "    ", "```js\n", "~~~\n", "/usr/local"] {
            reset(raw + start)
            type("/")
            check(!menu.visible, "literal slash in prose, paths and fences")
        }
        reset(raw)
        type("/")
        type("usr/local")
        check(!menu.visible && editor.string.hasSuffix("/usr/local"), "paths close the menu")
        reset(raw)
        type("/")
        type("table")
        key(#selector(NSResponder.deleteBackward(_:)))
        await pause(140)
        check(menu.visible && menu.choices.count == 1 && editor.string.hasSuffix("/tabl"), "Backspace refilters")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        await pause(100)
        check(!menu.visible, "moving caret closes the picker")
        w.setMode(0)
        reset(raw)
        type("/")
        type("表格 4×3")
        key(#selector(NSResponder.insertNewline(_:)))
        await pause(180)
        check(
            w.mode == 0 && !w.tableEditor.active && editor.string.contains("| --- | --- | --- |")
                && editor.selectedRange().location < editor.string.utf16.count,
            "source mode places cursor inside the Markdown table")
        w.setMode(1)
        reset(raw)
        type("/")
        type("table")
        key(#selector(NSResponder.insertNewline(_:)))
        await pause(540)
        check(
            w.mode == 1 && w.tableEditor.active && w.tableEditor.fieldBox.superview != nil
                && win.firstResponder === w.tableEditor.field, "split mode enters new preview cells")
        w.tableEditor.finish()
    }
}

extension Integration {
    static func verifyCodeBlocks(_ dir: URL) async throws {
        let page = dir.appendingPathComponent("代码笔记.md")
        let source =
            "def greeting(name):\n    message = f\"海岛 🌊 <{name}> & 远方\"\n    return message\n\nprint(greeting('小舟'))"
        let raw =
            "# 海岛小程序\n\n## 欢迎语\n\n```python\n" + source
            + "\n```\n\n## 观测日期\n\n~~~sql\nSELECT station, COUNT(*) AS total\nFROM observations\nGROUP BY station;\n~~~\n"
        try Data(raw.utf8).write(to: page)
        let (doc, w) = try await openFixture(page)
        let win = w.window!
        let writer = w.writer
        let p = w.preview
        let tools = w.codeTools
        let oldFrame = win.frame
        let board = CodeClipboard.board
        defer {
            tools.hide()
            w.setMode(1)
            win.setFrame(oldFrame, display: false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        win.setContentSize(NSSize(width: 965, height: 620))
        func ink(_ token: String) -> NSColor? {
            guard let layout = writer.layoutManager else { return nil }
            let i = (writer.string as NSString).range(of: token).location
            guard i != NSNotFound else { return nil }
            return layout.temporaryAttribute(.foregroundColor, atCharacterIndex: i, effectiveRange: nil) as? NSColor
        }
        let sentence = String(source.split(separator: "\n")[1])
        let revision = w.contentRevision
        w.setMode(3)
        writer.setSelectedRange(NSRange(location: (raw as NSString).range(of: sentence).location, length: 0))
        for _ in 0..<35 where ink("def") == nil || ink("SELECT") == nil { await pause(70) }
        await pause(260)
        check(
            tools.fences.count == 2 && tools.fences.first?.language == "python"
                && tools.fences.last?.language == "sql", "recognizes both Markdown fence styles")
        check(
            ink("def") != nil && ink("def") != ink("海岛 🌊") && ink("SELECT") != nil
                && ink("SELECT") != ink("observations"), "native instant view syntax highlights Python and SQL")
        let y = writer.textContainerOrigin.y + writer.verticalOffset(for: w.lines.start(6)) + 9
        let point = NSPoint(x: writer.bounds.midX, y: y)
        func move(_ p: NSPoint) {
            if let e = NSEvent.mouseEvent(
                with: .mouseMoved, location: writer.convert(p, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0)
            {
                win.sendEvent(e)
            }
        }
        move(point)
        await pause(80)
        check(
            !tools.copyLine.isHidden && !tools.copyBlock.isHidden && tools.copyLine.toolTip == "复制第 2 行",
            "hover maps to correct logical code line")
        check(
            tools.copyLine.frame.minX > writer.bounds.midX
                && tools.copyBlock.frame.minY > tools.copyLine.frame.maxY,
            "native copy actions at right and below the code")
        for control in [tools.copyLine, tools.copyBlock] {
            let center = writer.convert(
                NSPoint(x: control.frame.midX, y: control.frame.midY), to: w.background.superview)
            let hit = w.background.hitTest(center)
            check(
                hit === control || hit?.isDescendant(of: control) == true,
                "copy control hit without intercepting width divider")
        }
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("code-live.png"))
        }
        tools.copyLine.performClick(nil)
        check(
            board.string(forType: .string) == sentence, "native line copy preserves indentation, symbols and emoji")
        tools.copyBlock.performClick(nil)
        check(board.string(forType: .string) == source, "native block copy keeps blank lines without fences")
        move(NSPoint(x: 80, y: 10))
        check(tools.copyLine.isHidden && tools.copyBlock.isHidden, "native controls disappear outside code")
        w.setMode(0)
        await pause(230)
        check(ink("def") != ink("海岛 🌊") && ink("def") != nil, "source editor keeps language highlighting")
        let command = NSMenuItem(title: "复制", action: #selector(Workspace.copySourceCode(_:)), keyEquivalent: "")
        command.tag = 0
        w.copySourceCode(command)
        check(
            w.validateMenuItem(command) && board.string(forType: .string) == sentence,
            "source keyboard command copies current code line")
        command.tag = 1
        w.copySourceCode(command)
        check(board.string(forType: .string) == source, "source keyboard command copies whole block")
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        check(!w.validateMenuItem(command), "code menu disabled outside fenced blocks")
        w.setMode(2)
        await pause(440)
        try await p.awaitAssets()
        for _ in 0..<20 where w.info.announcement != nil { await pause(80) }
        check(w.info.announcement == nil && w.status.title.contains("字符"), "copy notice returns to document count")
        check(
            try await p.run(
                "return document.querySelectorAll('.code-sample').length===2 && document.querySelectorAll('.code-sample .hljs-keyword').length>1"
            ) as? Bool == true, "WebKit code blocks have syntax and actions")
        check(
            try await p.run(
                """
                return Array.from(document.querySelectorAll('.code-sample')).every(block=>{
                    const lang=block.querySelector('.code-language'),code=block.querySelector('code')
                    return lang && code.classList.contains('language-'+lang.textContent)
                      && lang.getBoundingClientRect().bottom<=code.getBoundingClientRect().top+1
                      && block.querySelectorAll('.code-language').length===1
                })
                """) as? Bool == true, "one language caption above each snippet")
        let js = """
            const block=document.querySelector('.code-sample')
            const code=block.querySelector('code'), box=code.getBoundingClientRect()
            const line=block.querySelector('.copy-line')
            code.dispatchEvent(new MouseEvent('pointermove',{bubbles:true,clientX:box.x+45,clientY:box.y+parseFloat(getComputedStyle(code).lineHeight)*1.5}))
            return [line.title,line.hidden ? 'hidden':'visible']
            """
        check(try await p.run(js) as? [String] == ["复制第 2 行", "visible"], "web hover addresses exact source line")
        check(
            try await p.run(
                """
                const block=document.querySelector('.code-sample'),code=block.querySelector('code').getBoundingClientRect()
                const line=block.querySelector('.copy-line'),whole=block.querySelector('.copy-code')
                return line.getBoundingClientRect().x>code.right && whole.getBoundingClientRect().top>=code.bottom && getComputedStyle(whole).opacity==='1'
                """) as? Bool == true, "web copy actions stay off the text and follow it")
        if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
            try await proof(w, to: dir.appendingPathComponent("code-web.png"))
        }
        _ = try await p.run("document.querySelector('.copy-line').click();return true")
        await pause(140)
        check(board.string(forType: .string) == sentence, "web copy ignores HTML token spans")
        _ = try await p.run("document.querySelector('.copy-code').click();return true")
        await pause(140)
        check(
            board.string(forType: .string) == source && !doc.isDocumentEdited && w.contentRevision == revision,
            "web block copy is exact and read-only")
        let html = try await p.export(title: "测试")
        check(
            !html.contains("复制整段代码") && !html.contains("已复制") && !html.contains("<button")
                && html.contains("language-python") && html.contains("hljs-keyword"),
            "export retains syntax, removes code actions")
        let example = "````js\nconst html = '```';\n```\n\n````\n\n~~~unknown\n   sea"
        let map = CodeFence.scan(example as NSString, lines: Lines(example))
        check(
            map.count == 2 && map.first?.end == 4
                && map.last?.code(in: example as NSString, lines: Lines(example)) == "   sea",
            "nested and unclosed code fences copy cleanly")
        w.setMode(3)
        let old = (writer.string as NSString).range(of: "python")
        writer.replace(Change(old, "unknownlang"))
        await pause(320)
        check(ink("def") == nil && ink("SELECT") != nil, "changing language drops stale tokens in one block")
        doc.undoManager?.undo()
        await pause(300)
        check(ink("def") != nil && writer.string == raw, "undo restores syntax with no source drift")
        let wrapped = "    let sentence = \"" + String(repeating: "听海 🌊 ", count: 38) + "\""
        let tall = "```swift\n" + wrapped + "\n" + String(repeating: "print(sentence)\n", count: 65) + "```\n"
        writer.replace(Change(NSRange(location: 0, length: raw.utf16.count), tall, 0))
        w.scroll.contentView.scroll(to: .zero)
        await pause(290)
        if let layout = writer.layoutManager {
            let first = layout.glyphIndexForCharacter(at: w.lines.start(1))
            var fragment = NSRange()
            _ = layout.lineFragmentRect(forGlyphAt: first, effectiveRange: &fragment)
            let second = layout.lineFragmentRect(forGlyphAt: NSMaxRange(fragment), effectiveRange: nil)
            let y = second.midY + writer.textContainerOrigin.y
            move(NSPoint(x: writer.bounds.midX, y: y))
            check(
                !tools.copyLine.isHidden && abs(tools.copyLine.frame.midY - y) < 1.5 && tools.copyBlock.isHidden,
                "continuation copy button follows mouse and never covers a tall block")
            tools.copyLine.performClick(nil)
            check(board.string(forType: .string) == wrapped, "copy returns complete wrapped logical line")
            writer.scrollRangeToVisible(NSRange(location: tall.utf16.count, length: 0))
            await pause(150)
            let bottom = writer.verticalOffset(for: w.lines.start(65)) + writer.textContainerOrigin.y + 7
            move(NSPoint(x: writer.bounds.midX, y: bottom))
            check(
                !tools.copyBlock.isHidden && tools.copyBlock.frame.minY > bottom,
                "full block copy appears on reaching its footer")
        }
    }
}

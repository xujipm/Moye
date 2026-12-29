import AppKit

extension Integration {
    static func verifyLive(_ w: Workspace, doc: MoyeDocument, directory: URL) async throws {
        let editor = w.writer
        let storage = editor.textStorage!
        let manager = editor.layoutManager!
        let text = editor.string
        let original = text as NSString
        let bytes = try doc.data(ofType: "net.daringfireball.markdown")
        let proofing = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        func at(_ value: String) -> Int { (editor.string as NSString).range(of: value).location }
        func atIndex(_ index: Int) -> NSRange { NSRange(location: index, length: 0) }
        func hidden(_ index: Int) -> Bool {
            guard index < storage.length else { return false }
            let glyph = manager.glyphIndexForCharacter(at: index)
            return storage.attribute(.moyeHidden, at: index, effectiveRange: nil) != nil
                && manager.propertyForGlyph(at: glyph).contains(.controlCharacter)
                && manager.notShownAttribute(forGlyphAt: glyph)
        }
        func font(_ index: Int) -> NSFont {
            storage.attribute(.font, at: index, effectiveRange: nil) as! NSFont
        }
        let caret = atIndex(at("沿着"))
        editor.setSelectedRange(caret)
        w.setMode(3)
        await pause()
        manager.ensureLayout(for: editor.textContainer!)
        check(
            w.mode == 3 && LayoutPreferences.mode == 3 && (w.viewPicker?.tag ?? w.modeControl?.selectedIndex) == 3
                && (w.modeControl?.subitems.count ?? w.viewChoicesMenu().items.count) == 4,
            "instant mode is selectable and remembered")
        check(
            w.scroll.isHidden == false && w.preview.web.isHidden && w.divider.isHidden
                && w.window?.firstResponder === editor, "instant mode is one editable surface")
        check(
            editor.selectedRange() == caret && editor.string == text && !doc.isDocumentEdited,
            "view changes retain selection, text and clean document state")
        check(
            hidden(0) && font(2).pointSize > font(at("六月")).pointSize, "title is rendered with zero-width delimiter"
        )
        check(
            hidden(at("**海盐")) && NSFontManager.shared.traits(of: font(at("海盐"))).contains(.boldFontMask),
            "inline Chinese emphasis is bold with zero-width markers")
        check(
            hidden(at("![")) && editor.verticalOffset(for: at("> ")) - editor.verticalOffset(for: at("![")) > 150,
            "relative image reserves the right amount of space")
        check(hidden(at("| 时刻")) && hidden(at("| 06:20")), "table is displayed as a block")
        check(hidden(at("- [x]")) && hidden(at("---\n\n##")), "task and rule are rendered")
        let coast = directory.appendingPathComponent("coast.png").resolvingSymlinksInPath() as NSURL
        editor.displayIfNeeded()
        for _ in 0..<25 where editor.live.images.object(forKey: coast) == nil { await pause(30) }
        check(editor.live.images.object(forKey: coast) != nil, "visible local image decoded off the editing thread")
        if proofing { try await proof(w, to: directory.appendingPathComponent("instant.png")) }
        let hit = NSPoint(
            x: editor.textContainerOrigin.x + 8,
            y: editor.textContainerOrigin.y + editor.verticalOffset(for: at("- [ ] 去")) + 10)
        let clicked = editor.live.handleClick(hit, in: editor)
        await pause(85)
        check(
            clicked && editor.string.contains("- [x] 去") && editor.selectedRange() == caret,
            "clicking the native task box changes only the checkmark")
        if clicked {
            doc.undoManager?.undo()
            await pause(80)
            check(
                editor.string == text && doc.file.text == text && !doc.isDocumentEdited,
                "instant task changes are undoable")
        }
        let photoHit = NSPoint(
            x: editor.bounds.midX,
            y: editor.textContainerOrigin.y + editor.verticalOffset(for: at("![")) + 120)
        let clickedImage = editor.live.handleClick(photoHit, in: editor)
        await pause(80)
        check(
            clickedImage && !hidden(at("![")) && editor.selectedRange().location == at("!["),
            "clicking an image reveals its editable source")
        editor.setSelectedRange(atIndex(at("海盐")))
        await pause(70)
        check(!hidden(at("**海盐")) && hidden(0), "caret reveals only the current paragraph")
        editor.setSelectedRange(atIndex(at("南码头")))
        await pause(70)
        check(
            !hidden(at("| 时刻")) && !hidden(at("| 06:20")) && hidden(at("**海盐")),
            "editing a table reveals the complete table source")
        editor.setSelectedRange(caret)
        await pause(70)
        if proofing {
            editor.scrollRangeToVisible(atIndex(original.length))
            await pause(130)
            try await proof(w, to: directory.appendingPathComponent("instant-bottom.png"))
            w.scroll.contentView.scroll(to: .zero)
            let previous = w.window!.contentView!.bounds.size
            w.window?.setContentSize(NSSize(width: 790, height: 705))
            w.toggleOutline()
            Prefs.set("mode", "dark")
            Prefs.set("theme", "paper")
            await pause(190)
            try await proof(w, to: directory.appendingPathComponent("instant-narrow.png"))
            w.toggleOutline()
            w.window?.setContentSize(previous)
            Prefs.set("mode", "light")
            Prefs.set("theme", "jade")
            await pause(150)
        }
        for mode in [0, 3, 2, 3, 1] {
            w.setMode(mode)
            await pause(65)
            check(
                editor.string == text && editor.selectedRange() == caret && !doc.isDocumentEdited,
                "mode \(mode) leaves raw Markdown and undo state intact")
        }
        check(
            !hidden(0) && font(2).pointSize == editor.fontSize, "split mode restores literal source and editor font"
        )
        check(
            try doc.data(ofType: "net.daringfireball.markdown") == bytes,
            "switching modes preserves exact file bytes")
        try await verifyLiveEditing(directory)
        try await verifyPhotoDocument(directory)
        try await verifyLiveLongDocument(directory)
        w.window?.makeKeyAndOrderFront(nil)
        w.window?.makeFirstResponder(editor)
        editor.setSelectedRange(atIndex(0))
        w.scroll.contentView.scroll(to: .zero)
        w.preview.scroll(line: 0, ratio: 0, force: true)
        await pause(90)
    }

    static func verifyLiveEditing(_ directory: URL) async throws {
        let type = "net.daringfireball.markdown"
        let url = directory.appendingPathComponent("即时渲染.md")
        let raw =
            "# 旅行日记\n\n👩🏽‍💻 **大海 *🌊* 冬天**、~~大雪~~、[海岛](https://example.org) 与 `x*y`\n\n"
            + "~~~swift\n# 代码里的标题和 **星号**\n~~~\n\n> 海风吹过\n\n- [ ] 散步\n\n"
            + "**中文** 测试 https://example.org **海边**\n[**苹果**](fruit.md)\n\n"
            + "| 项目 | 结果 |\n|---|---|\n| **验收** | `通过` |\n\n"
        let data =
            Data([0xff, 0xfe]) + raw.replacingOccurrences(of: "\n", with: "\r\n").data(using: .utf16LittleEndian)!
        try data.write(to: url)
        let docs = NSDocumentController.shared
        let doc = try docs.makeDocument(withContentsOf: url, ofType: type) as! MoyeDocument
        docs.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let w = doc.workspace!
        let editor = w.writer
        let storage = editor.textStorage!
        let p = w.preview
        for _ in 0..<60 where !p.ready { await pause(60) }
        func end() -> NSRange { NSRange(location: storage.length, length: 0) }
        func attribute(_ key: NSAttributedString.Key, _ token: String) -> Any? {
            let index = (editor.string as NSString).range(of: token).location
            guard index < storage.length else { return nil }
            return storage.attribute(key, at: index, effectiveRange: nil)
        }
        editor.setSelectedRange(end())
        w.setMode(3)
        await pause(90)
        check(
            attribute(.moyeHidden, "**大海") != nil && attribute(.obliqueness, "🌊") != nil
                && attribute(.strikethroughStyle, "大雪") != nil && attribute(.underlineStyle, "海岛") != nil
                && attribute(.backgroundColor, "x*y") != nil,
            "Unicode and nested inline styles map to original offsets")
        check(
            attribute(.moyeHidden, "# 代码") == nil && attribute(.moyeHidden, "**星号") == nil,
            "fenced source never becomes a heading or emphasis")
        check(
            attribute(.moyeHidden, "**中文") != nil && attribute(.moyeHidden, "**海边") != nil
                && attribute(.moyeHidden, "测试") == nil && attribute(.moyeHidden, "**苹果") != nil,
            "automatic links and styled labels do not disturb neighbouring Chinese text")
        if case .table(let row) = attribute(.moyeBlock, "| **验收") as? LiveDecoration {
            check(row.cells.map(\.string) == ["验收", "通过"], "inline styles are rendered inside table cells")
        } else {
            check(false, "styled table row is present")
        }
        let marked = NSRange(location: NSNotFound, length: 0)
        if InkMotion.enabled, let box = editor.insertionSite() {
            editor.motion.arrive(in: editor, at: box, time: CACurrentMediaTime())
        }
        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: marked)
        await pause(55)
        check(
            editor.hasMarkedText() && editor.string.hasSuffix("zhong"), "Chinese input composition remains marked")
        check(editor.motion.isHidden && editor.motion.animating == (false, false) && editor.insertionSite() == nil,
            "Chinese composition dismisses motion without replacing marked text")
        check(doc.file.text == raw, "uncommitted input stays out of saved Markdown")
        editor.insertText("中文🌊", replacementRange: marked)
        await pause(90)
        check(
            !editor.hasMarkedText() && editor.string == raw + "中文🌊" && doc.file.text == editor.string,
            "committing IME text updates the original buffer once")
        editor.breakUndoCoalescing()
        let addition = "\n\n## 码头\n\n**小船**"
        editor.insertText(addition, replacementRange: end())
        await pause(100)
        for _ in 0..<15 where w.preview.rendering || w.needsPreview { await pause(30) }
        check(
            w.headings.last?.title == "码头" && attribute(.moyeHidden, "## 码头") != nil
                && attribute(.moyeHidden, "**小船") == nil, "new headings render while caret line stays editable")
        w.setMode(1)
        doc.undoManager?.undo()
        await pause(100)
        check(editor.string == raw + "中文🌊", "undo survives switching to split mode")
        w.setMode(3)
        doc.undoManager?.redo()
        await pause(100)
        check(editor.string == raw + "中文🌊" + addition, "redo survives switching to instant mode")
        try await doc.save(to: url, ofType: type, for: .saveOperation)
        let expected =
            Data([0xff, 0xfe]) + editor.string.replacingOccurrences(of: "\n", with: "\r\n").data(
                using: .utf16LittleEndian)!
        check(try Data(contentsOf: url) == expected, "instant save preserves UTF-16 BOM and CRLF byte for byte")
        w.setMode(1)
        editor.setSelectedRange(end())
        editor.insertText("\n\n## 连续输入", replacementRange: end())
        var partial = Set<String>()
        for i in 1...18 {
            editor.insertText("字", replacementRange: end())
            await pause(15)
            if i.isMultiple(of: 3),
                let title = try await p.run("return [...document.querySelectorAll('h2')].at(-1)?.textContent")
                    as? String,
                title.hasPrefix("连续输入"), i < 18
            {
                partial.insert(title)
            }
        }
        await pause(120)
        let last = "连续输入" + String(repeating: "字", count: 18)
        check(partial.count >= 2, "continuous typing updates the visible preview before input stops")
        check(w.headings.last?.title == last && !w.needsPreview, "last preview and outline match the latest input")
        w.setMode(3)
        editor.insertText("最终", replacementRange: end())
        w.setMode(2)
        check(
            try await p.run("return [...document.querySelectorAll('h2')].at(-1)?.textContent") as? String == last
                + "最终",
            "switching to preview drains the last edit immediately")
        w.setMode(1)
        try await doc.save(to: url, ofType: type, for: .saveOperation)
        doc.close()
    }
    static func verifyPhotoDocument(_ directory: URL) async throws {
        let type = "net.daringfireball.markdown"
        var source = "# 相册\n\n"
        for i in 1...12 {
            try FileManager.default.copyItem(
                at: Asset.url("coast.png"), to: directory.appendingPathComponent("photo-\(i).png"))
            source += "![图 \(i)](photo-\(i).png)\n\n"
        }
        source += "![网络](https://example.org/hidden.png)\n\n![目录外](../hidden.png)\n"
        let path = directory.appendingPathComponent("相册.md")
        try Data(source.utf8).write(to: path)
        let doc = try NSDocumentController.shared.makeDocument(withContentsOf: path, ofType: type) as! MoyeDocument
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let w = doc.workspace!
        w.setMode(3)
        let editor = w.writer
        let cache = editor.live.images
        let first = directory.appendingPathComponent("photo-1.png").resolvingSymlinksInPath() as NSURL
        let last = directory.appendingPathComponent("photo-12.png").resolvingSymlinksInPath() as NSURL
        editor.displayIfNeeded()
        for _ in 0..<35 where cache.object(forKey: first) == nil { await pause(30) }
        check(
            cache.object(forKey: first) != nil && cache.object(forKey: last) == nil,
            "photo document decodes visible images only")
        editor.scrollRangeToVisible(NSRange(location: source.utf16.count, length: 0))
        await pause(100)
        editor.displayIfNeeded()
        for _ in 0..<35 where cache.object(forKey: last) == nil { await pause(30) }
        check(cache.object(forKey: last) != nil, "scrolling to the end decodes the last photo")
        for text in ["![网络]", "![目录外]"] {
            let offset = (source as NSString).range(of: text).location
            check(
                editor.textStorage?.attribute(.moyeBlock, at: offset, effectiveRange: nil) == nil,
                "unavailable image remains visible as literal source \(text)")
        }
        check(editor.string == source && !doc.isDocumentEdited, "lazy image loads leave source unchanged")
        doc.close()
    }

    static func verifyLiveLongDocument(_ directory: URL) async throws {
        let sample = (1...1250).map {
            "## 第 \($0) 章\n\n行走 **海边**，看着 *海浪* 和 [日出](coast.md)，听海鸟与潮水的声音。\n\n- [ ] 记录海水的颜色、海边云层的形状和风向。\n\n"
        }.joined()
        let type = "net.daringfireball.markdown"
        let file = directory.appendingPathComponent("长文.md")
        try Data(sample.utf8).write(to: file)
        Prefs.defaults.set(3, forKey: "viewMode")
        let doc = try NSDocumentController.shared.makeDocument(withContentsOf: file, ofType: type) as! MoyeDocument
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let w = doc.workspace!
        let editor = w.writer
        let storage = editor.textStorage!
        for _ in 0..<60 where w.headings.count != 1250 { await pause(60) }
        check(
            w.mode == 3 && w.headings.count == 1250 && w.lines.length > 90000,
            "cold open in instant mode builds the long outline")
        check(
            storage.attribute(.moyeHidden, at: w.lines.start(2) + 3, effectiveRange: nil) != nil,
            "top of long file is formatted")
        w.jump(625 * 6)
        await pause(200)
        let caret = editor.selectedRange()
        let first = editor.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
        check(
            storage.attribute(.moyeHidden, at: w.lines.start(625 * 6 + 2) + 3, effectiveRange: nil) != nil,
            "jumping down a long file formats the new viewport")
        let switching = Date()
        w.setMode(1)
        print("Switch to split time", -switching.timeIntervalSinceNow)
        fflush(stdout)
        await pause(200)
        let split = editor.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
        let back = Date()
        w.setMode(3)
        print("Switch to instant time", -back.timeIntervalSinceNow)
        fflush(stdout)
        await pause(200)
        let current = editor.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
        print("Long editor positions", first, split, current)
        check(
            abs(first - split) < 3 && abs(current - first) < 3 && editor.selectedRange() == caret,
            "switching modes keeps the same reading paragraph in a long file")
        let suffix = "\n## 最后一次修改"
        editor.insertText(suffix, replacementRange: NSRange(location: storage.length, length: 0))
        for _ in 0..<35 where w.headings.last?.title != "最后一次修改" { await pause(60) }
        check(
            w.headings.last?.title == "最后一次修改" && doc.file.text == sample + suffix,
            "final long-document edit is rendered")
        try await w.export(to: directory.appendingPathComponent("即时渲染.html"), format: .html)
        let exported = try String(contentsOf: directory.appendingPathComponent("即时渲染.html"), encoding: .utf8)
        check(
            exported.contains("最后一次修改") && !exported.contains("Moye.hiddenDelimiter"),
            "HTML export from instant mode uses latest Markdown without editor decorations")
        doc.undoManager?.undo()
        await pause(150)
        check(editor.string == sample && !doc.isDocumentEdited, "long document undo leaves source intact")
        Prefs.defaults.set(1, forKey: "viewMode")
        doc.close()
    }
}

import AppKit
import WebKit

extension Integration {
    static func verifyAppearance(_ dir: URL) async throws {
        // Use a different URL from the fresh-open test. Closing this window
        // intentionally records its own final selection in reading history.
        let sample = dir.appendingPathComponent("外观", isDirectory: true)
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        for file in ["海边手记.md", "coast.png"] {
            try FileManager.default.copyItem(
                at: dir.appendingPathComponent(file), to: sample.appendingPathComponent(file))
        }
        let page = sample.appendingPathComponent("海边手记.md")
        let original = try Data(contentsOf: page)
        let proofs = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        let defaults = ["theme", "mode", "bodyFont", "codeFont", "size", "toolbarMode", "mono"].map {
            ($0, Prefs.defaults.object(forKey: $0)!)
        }
        for key in ["bodyFont", "codeFont", "size", "toolbarMode", "mono"] {
            Prefs.defaults.removeObject(forKey: key)
        }
        let (doc, w) = try await openFixture(page)
        let win = w.window!
        let frame = win.frame
        let app = NSApp.delegate as! ApplicationDelegate
        defer {
            app.preferences?.close()
            app.guide?.close()
            w.setMode(1)
            win.setFrame(frame, display: false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
            for (k, v) in defaults { Prefs.set(k, v) }
        }
        let writer = w.writer
        win.setContentSize(NSSize(width: 1080, height: 735))
        w.setMode(3)
        writer.setSelectedRange(NSRange(location: 7, length: 0))
        await pause(330)
        check(
            Prefs.elegant && win.titleVisibility == .hidden && w.caption?.name == "海边手记"
                && w.caption?.centered == true, "quiet default title retains the actual document URL")
        func visible(_ w: Workspace) -> [String] {
            (w.window?.toolbar?.items ?? []).map { $0.itemIdentifier.rawValue }.filter {
                !$0.hasPrefix("NSToolbar")
            }
        }
        check(
            visible(w) == ["outline", "documentName", "layout", "more"]
                && w.viewPicker?.isBordered == false && w.viewPicker?.window === win && w.modeControl == nil,
            "elegant mode uses a single unframed layout switch")
        let selection = writer.selectedRange()
        let apple = NSApp.mainMenu?.items.first?.submenu
        check(
            apple?.items.first(where: { $0.action == #selector(ApplicationDelegate.showPreferences(_:)) })?
                .keyEquivalent == ",", "standard settings shortcut")
        if proofs { try await proof(w, to: dir.appendingPathComponent("elegant.png")) }
        app.shortcuts()
        await pause(120)
        if let guide = app.guide?.window {
            check(guide.isVisible && NSApp.modalWindow == nil, "shortcut reference leaves the document available")
            if proofs { try proofPanel(guide, to: dir.appendingPathComponent("guide.png"), withFrame: true) }
            guide.close()
            win.makeKeyAndOrderFront(nil)
        } else {
            check(false, "shortcut guide window")
        }
        check(
            w.location.isHidden && !w.status.title.contains("UTF") && !w.status.isHidden,
            "minimal footer shows one count")
        // Exercise the live content without creating a system popover.
        w.updateDetails()
        await pause(130)
        check(
            w.info.details[4].stringValue == "UTF-8" && w.info.details[5].stringValue == "LF"
                && w.info.details[3].stringValue == w.location.title,
            "document information includes position, encoding and line endings")
        if proofs, let content = w.info.popover.contentViewController?.view {
            let host = NSPanel(
                contentRect: content.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            keepOffscreen(host)
            host.contentView = content
            try proofPanel(host, to: dir.appendingPathComponent("status.png"))
            host.contentView = nil
        }
        w.announce("已复制这一行", seconds: 0.11)
        check(w.status.title == "已复制这一行", "temporary confirmation replaces footer")
        await pause(150)
        check(w.status.title.contains("字符"), "footer restores statistics")
        app.showPreferences(nil)
        guard let s = app.preferences, let settings = s.window else { throw CocoaError(.fileReadUnknown) }
        func send(_ c: NSControl) { _ = c.sendAction(c.action, to: c.target) }
        func choose(_ c: NSPopUpButton, _ family: String) {
            let i = c.indexOfItem(withRepresentedObject: family)
            check(i >= 0, "font menu includes \(family)")
            if i >= 0 {
                c.selectItem(at: i)
                send(c)
            }
        }
        await pause(200)
        check(
            s.cards.count == Typography.themeKeys.count && s.cards[0].state == .on && s.toolbar.selectedSegment == 0
                && s.body.indexOfSelectedItem == 0 && s.code.indexOfSelectedItem == 0,
            "settings reflect theme defaults")
        if proofs { try proofPanel(settings, to: dir.appendingPathComponent("preferences.png"), withFrame: true) }
        s.cards[1].performClick(nil)
        await pause(230)
        check(
            Prefs.theme == "paper" && writer.typography.body == "Songti SC" && writer.typography.code == "Menlo"
                && s.cards[1].state == .on, "paper theme selects Songti and Menlo")
        if proofs {
            try proofPanel(settings, to: dir.appendingPathComponent("paper-prefs.png"), withFrame: true)
            try await proof(w, to: dir.appendingPathComponent("paper.png"))
        }
        s.appearance.selectedSegment = 2
        send(s.appearance)
        await pause(220)
        check(Prefs.mode == "dark" && w.palette.dark, "appearance follows segmented control")
        if proofs { try proofPanel(settings, to: dir.appendingPathComponent("dark-prefs.png"), withFrame: true) }
        s.stepper.integerValue = 32
        send(s.stepper)
        win.setContentSize(NSSize(width: 720, height: 420))
        await pause(260)
        check(
            writer.fontSize == 32 && writer.selectedRange() == selection && !doc.isDocumentEdited,
            "large writing size keeps the original selection")
        if proofs {
            try proofPanel(settings, to: dir.appendingPathComponent("large-prefs.png"), withFrame: true)
            try await proof(w, to: dir.appendingPathComponent("large-narrow.png"))
        }
        s.stepper.integerValue = 16
        send(s.stepper)
        win.setContentSize(NSSize(width: 1080, height: 735))
        s.appearance.selectedSegment = 1
        send(s.appearance)
        choose(s.body, "PingFang SC")
        choose(s.code, "Monaco")
        s.cards[2].performClick(nil)
        s.stepper.integerValue = 18
        send(s.stepper)
        s.mono.performClick(nil)
        await pause(250)
        check(
            writer.typography.body == "PingFang SC" && writer.typography.code == "Monaco" && writer.fontSize == 18
                && !Prefs.mono, "font overrides survive theme changes")
        check(
            writer.selectedRange() == selection && !doc.isDocumentEdited && (try? doc.file.encode()) == original,
            "settings keep selection and Markdown clean")
        w.setMode(1)
        await pause(440)
        try await w.preview.awaitAssets()
        let webFonts =
            try await w.preview.run(
                "return [getComputedStyle(document.querySelector('p')).fontFamily,getComputedStyle(document.querySelector('pre code')).fontFamily]"
            ) as? [String] ?? []
        check(
            webFonts.first?.contains("PingFang SC") == true && webFonts.last?.contains("Monaco") == true,
            "preview reflects both selected fonts")
        let html = try await w.preview.export(title: "试读")
        check(html.contains("Monaco") && html.contains("PingFang SC"), "HTML export retains font choices")
        let index = (writer.string as NSString).range(of: "let place").location
        let code =
            writer.layoutManager?.temporaryAttribute(.font, atCharacterIndex: index, effectiveRange: nil) as? NSFont
        check(code?.fontName.hasPrefix("Monaco") == true, "code stays monospaced when source is proportional")
        choose(s.body, Typography.auto)
        choose(s.code, Typography.auto)
        if proofs { try await proof(w, to: dir.appendingPathComponent("graphite.png")) }
        check(
            writer.typography.body == Typography.system && writer.typography.code == Typography.system,
            "reset restores theme pair")
        s.mono.performClick(nil)
        s.stepper.integerValue = 16
        send(s.stepper)
        s.cards[0].performClick(nil)
        let other = dir.appendingPathComponent("第二份文稿.md")
        try Data("# 另一段文字\n\n正文".utf8).write(to: other)
        let (second, next) = try await openFixture(other)
        defer {
            second.updateChangeCount(.changeCleared)
            second.close()
        }
        next.toggleTools()
        s.toolbar.selectedSegment = 1
        send(s.toolbar)
        await pause(260)
        check(
            !Prefs.elegant && !w.caption!.centered && visible(w).contains("bold") && !visible(w).contains("more")
                && w.modeControl?.controlRepresentation == .expanded, "quick mode restores formatting controls")
        check(
            !w.location.isHidden && w.status.title.contains("UTF-8") && w.status.title.contains("LF"),
            "quick footer keeps full metadata")
        if proofs { try await proof(w, to: dir.appendingPathComponent("quick-split.png")) }
        win.setContentSize(NSSize(width: 720, height: 420))
        w.showOutline(true)
        await pause(290)
        check(
            w.scroll.bounds.width >= 220 && w.preview.web.bounds.width >= 220
                && w.status.frame.maxX <= w.location.frame.minX, "compact split preserves both panes and footer")
        check(
            !Prefs.elegant && w.modeControl?.controlRepresentation == .collapsed && w.caption?.window === win
                && win.toolbar?.visibleItems?.contains(where: { $0.itemIdentifier.rawValue == "documentName" })
                    == true,
            "narrow quick mode keeps the name visible and groups view options")
        if proofs { try await proof(w, to: dir.appendingPathComponent("quick-narrow.png")) }
        w.showOutline(false)
        win.setContentSize(NSSize(width: 1080, height: 735))
        await pause(170)
        check(
            !Prefs.elegant && w.modeControl?.controlRepresentation == .expanded
                && w.modeControl?.selectedIndex == 1,
            "widening the window restores all four view buttons")
        check(
            next.window?.toolbar?.isVisible == false && next.window?.titleVisibility == .visible,
            "toolbar change respects individual visibility")
        next.toggleTools()
        await pause(150)
        check(
            visible(next).contains("bold") && next.caption?.name == "第二份文稿",
            "second window picks up the toolbar mode")
        s.close()
        win.makeKeyAndOrderFront(nil)
        w.setMode(3)
        await pause(330)
        if proofs { try await proof(w, to: dir.appendingPathComponent("quick.png")) }
        let styles = NSMenu()
        Workspace.toolbarModeMenu(styles)
        let elegant = styles.items[0]
        w.toolbarStyleChanged(elegant)
        await pause(200)
        check(
            w.validateMenuItem(elegant) && elegant.state == .on && s.toolbar.selectedSegment == 0
                && next.caption?.centered == true, "menu, settings and open windows stay in sync")
        for mode in 0...3 {
            let menu = w.viewChoicesMenu()
            guard let entry = menu.item(at: mode) else { throw CocoaError(.fileReadUnknown) }
            w.viewMenu(entry)
            check(
                w.viewPicker?.tag == mode && w.viewPicker?.toolTip?.contains(LayoutPreferences.modes[mode]) == true
                    && w.viewChoicesMenu().items.filter { $0.state == .on }.map(\.tag) == [mode],
                "custom page switch follows mode \(mode)")
        }
        win.setContentSize(NSSize(width: 720, height: 440))
        await pause(180)
        check(
            win.toolbar?.visibleItems?.contains(where: { $0.itemIdentifier.rawValue == "more" }) == true
                && w.caption?.window != nil, "title and more menu fit the minimum width")
        check(
            (try? doc.file.encode()) == original && !doc.isDocumentEdited && !second.isDocumentEdited,
            "all toolbar operations preserve document contents")
        writer.replace(Change(NSRange(location: writer.string.utf16.count, length: 0), "\n"))
        await pause(200)
        check(doc.isDocumentEdited && w.caption?.name == "海边手记", "editing retains clean title")
        doc.undoManager?.undo()
        await pause(240)
        check(
            !doc.isDocumentEdited && (try? doc.file.encode()) == original,
            "undo after restyling restores original contents")
    }
}

extension Integration {
    static func verifySearch(_ dir: URL) async throws {
        let page = dir.appendingPathComponent("潮汐笔记.md")
        let raw =
            "# 潮汐笔记\n\n潮水退去，沙滩上留着一行浅浅的脚印。\n\n## 从渡口出发\n\n沿海岸向北走，直到看见灯塔。\n\n### 清晨\n\n趁潮水还低，在礁石边捡两枚贝壳。\n\n## 入夜\n\n灯塔亮了，潮水漫过来时的路。\n\n### 返航\n\n月光落在海面。🌊\n\nTide · tide · TIDE"
        try Data(raw.utf8).write(to: page)
        let proofs = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        let (doc, w) = try await openFixture(page)
        let writer = w.writer
        let win = w.window!
        let start = win.frame
        let search = w.search
        defer {
            search.dismiss()
            w.showOutline(false)
            w.setMode(1)
            win.setFrame(start, display: false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
            Prefs.set("theme", "jade")
            Prefs.set("mode", "light")
        }
        func find(_ action: NSTextFinder.Action) {
            let menu = NSMenuItem()
            menu.tag = action.rawValue
            w.findText(menu)
        }
        func type(_ value: String) {
            search.query.stringValue = value
            search.query.onChange?()
        }
        func selected() -> String { (writer.string as NSString).substring(with: writer.selectedRange()) }
        func escape() {
            win.sendEvent(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: win.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        }
        w.setMode(3)
        win.setContentSize(NSSize(width: 1050, height: 720))
        w.showOutline(true)
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        await pause()
        find(.showFindInterface)
        await pause(80)
        check(
            search.visible && !search.expanded && search.replacement.isHidden && search.query.hasFocus,
            "Cmd-F opens only a compact search field")
        if let input = search.query.input.currentEditor() as? NSTextView {
            input.insertText("潮", replacementRange: input.selectedRange())
            input.insertText("水", replacementRange: input.selectedRange())
            await pause(50)
            check(
                search.query.stringValue == "潮水" && search.results.count == 3,
                "real field editor drives incremental search")
        } else {
            check(false, "find field has a field editor")
            type("潮水")
        }
        await pause(200)
        check(
            search.results.count == 3 && search.message == "1 / 3" && selected() == "潮水",
            "Chinese incremental search and count")
        find(.nextMatch)
        check(search.index == 1 && selected() == "潮水", "next search hit")
        if proofs { try await proof(w, to: dir.appendingPathComponent("search.png")) }
        find(.previousMatch)
        search.query.onSubmit?(true)
        check(search.index == 2, "backwards wraps")
        search.query.onSubmit?(false)
        check(search.index == 0, "Return wraps forward")
        type("明天")
        check(search.message == "未找到" && !search.next.isEnabled && !search.replaceAll.isEnabled, "no-result state")
        type("tide")
        check(search.results.count == 3, "case-insensitive by default")
        search.toggleCase()
        check(search.results.count == 1 && selected() == "tide", "case-sensitive toggle")
        search.toggleCase()
        type("🌊")
        check(
            search.results.count == 1 && writer.selectedRange().length == 2,
            "emoji result keeps surrogate pair together")
        type("潮水")
        find(.showReplaceInterface)
        search.replacement.stringValue = "海浪"
        await pause(180)
        check(
            search.expanded && !search.replacement.isHidden && search.replaceAll.isEnabled,
            "replace only appears when expanded")
        if proofs { try await proof(w, to: dir.appendingPathComponent("replace.png")) }
        search.replaceHere()
        await pause()
        check(
            writer.string.components(separatedBy: "海浪").count == 2 && search.results.count == 2
                && selected() == "潮水", "single replace selects next")
        doc.undoManager?.undo()
        await pause()
        check(writer.string == raw && search.results.count == 3 && !doc.isDocumentEdited, "undo refreshes hits")
        search.replaceEverywhere()
        await pause()
        check(
            writer.string == raw.replacingOccurrences(of: "潮水", with: "海浪") && search.results.isEmpty,
            "replace all changes only hits")
        doc.undoManager?.undo()
        await pause()
        check(writer.string == raw && !doc.isDocumentEdited, "replace all undoes as one edit")
        search.query.clearValue()
        check(
            search.results.isEmpty && search.message.isEmpty && !search.replaceOne.isEnabled,
            "clearing query resets matches")
        win.setContentSize(NSSize(width: 720, height: 450))
        Prefs.set("theme", "paper")
        Prefs.set("mode", "dark")
        type("灯塔")
        await pause(280)
        check(
            search.frame.minX >= w.leftInset && search.frame.maxX <= w.background.bounds.width
                && search.frame.minY > w.scroll.frame.maxY - 1, "search fits above the text in narrow windows")
        check(
            (w.status.contentTintColor?.usingColorSpace(.deviceRGB)?.greenComponent ?? 0) > 0.55,
            "footer retains light ink on dark paper")
        if proofs { try await proof(w, to: dir.appendingPathComponent("dark-search.png")) }
        escape()
        await pause(140)
        check(
            !search.visible && win.firstResponder === writer && writer.string == raw,
            "Esc returns to editor with original text")
        w.outlineSearch.focus()
        w.outlineSearch.stringValue = "出发"
        w.outlineSearch.onChange?()
        check(w.visibleHeadings.count == 1, "outline input filters headings")
        w.outlineSearch.onSubmit?(false)
        check(
            writer.selectedRange().location == (raw as NSString).range(of: "## 从渡口").location,
            "outline Return jumps to selected section")
        w.outlineSearch.onCancel?()
        check(w.outlineSearch.stringValue.isEmpty && w.visibleHeadings.count == 5, "clear restores outline tree")
        w.setMode(2)
        await pause(420)
        find(.showFindInterface)
        type("灯塔")
        await pause(310)
        check(w.mode == 2 && search.visible && search.message.isEmpty, "search in preview keeps reading mode")
        type("No-such-word")
        await pause(320)
        check(search.message == "未找到", "preview reports missing text")
        search.toggleReplacement()
        check(w.mode == 1 && search.expanded, "explicit replace opens source")
        search.closeBar()
        check(!doc.isDocumentEdited && writer.string == raw, "opening and closing find leaves Markdown untouched")
        check(
            DocumentSearch.ranges(in: "café cafe\u{0301}", for: "café", sensitive: false).map { $0.length } == [
                4, 5,
            ], "canonical Unicode lengths")
        check(
            DocumentSearch.ranges(in: "👩‍💻", for: "👩", sensitive: false).isEmpty,
            "preserve joined emoji during replacement")
        win.setContentSize(NSSize(width: 910, height: 490))
        w.showOutline(false)
        w.setMode(3)
        writer.replace(Change(NSRange(location: 0, length: raw.utf16.count), ""))
        await pause(200)
        if proofs { try await proof(w, to: dir.appendingPathComponent("dark-empty.png")) }
        check(
            writer.string.isEmpty && (try? doc.file.encode())?.isEmpty == true,
            "empty sheet prompt stays out of saved content")
        w.setMode(2)
        await pause(280)
        check(
            try await w.preview.run("return document.querySelector('article').classList.contains('blank')") as? Bool
                == true, "empty preview offers a writing shortcut")
        w.setMode(1)
        await pause(280)
        check(
            try await w.preview.run("return document.querySelector('article').classList.contains('blank')") as? Bool
                == false, "blank split shows a single hint")
        w.setMode(3)
        let long = String(repeating: "潮汐 起落 🌊\n", count: 12000) + "尾声"
        writer.replace(Change(NSRange(location: 0, length: 0), long, 0))
        find(.showFindInterface)
        type("潮汐")
        type("尾声")
        for _ in 0..<24 where search.results.isEmpty { await pause(80) }
        check(search.results.count == 1 && selected() == "尾声", "long search ignores cancelled work")
        search.dismiss()
        writer.replace(Change(NSRange(location: 0, length: long.utf16.count), raw))
    }
}

extension Integration {
    static func verifyPalettes(_ dir: URL) async throws {
        let page = dir.appendingPathComponent("潮汐札记.md")
        try FileManager.default.copyItem(at: Asset.url("潮汐札记.md"), to: page)
        let original = try Data(contentsOf: page)
        let (doc, w) = try await openFixture(page)
        let window = w.window!
        let writer = w.writer
        let frame = window.frame
        let proofs = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        defer {
            w.showOutline(false)
            w.setMode(1)
            window.setFrame(frame, display: false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
            Prefs.set("theme", "jade")
            Prefs.set("mode", "light")
        }
        func rgb(_ color: NSColor) -> String {
            "rgb("
                + [color.redComponent, color.greenComponent, color.blueComponent].map {
                    String(Int(round($0 * 255)))
                }.joined(separator: ", ") + ")"
        }
        func luminance(_ c: NSColor) -> CGFloat {
            let channels = [c.redComponent, c.greenComponent, c.blueComponent].map { v in
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
        }
        func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
            let l = luminance(a)
            let r = luminance(b)
            return (max(l, r) + 0.05) / (min(l, r) + 0.05)
        }
        let index = (writer.string as NSString).range(of: "南湾").location
        for mode in ["light", "dark"] {
            Prefs.set("mode", mode)
            for theme in Typography.themeKeys {
                let suffix = theme + "-" + mode
                Prefs.set("theme", theme)
                w.setMode(1)
                window.setContentSize(NSSize(width: 1300, height: 950))
                w.showOutline(true)
                window.makeFirstResponder(writer)
                writer.setSelectedRange(NSRange(location: index, length: 0))
                w.scroll.contentView.scroll(to: .zero)
                w.preview.scroll(line: 0, ratio: 0, force: true)
                await pause(290)
                for _ in 0..<30 where w.preview.rendering || w.palette.dark != (mode == "dark") { await pause(40) }
                try await w.preview.awaitAssets()
                let p = w.palette
                let look = p.theme
                let custom = Prefs.inkCursor && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                check(
                    InkArt.image(for: p) != nil && (w.sidebar.illustrationHeight > 0) == InkArt.visible,
                    "illustration loaded and respects visibility \(suffix)")
                let pointer =
                    try await w.preview.run(
                        "return getComputedStyle(document.querySelector('input:checked')).cursor") as? String
                check(
                    custom ? pointer?.contains("data:image/png") == true : pointer == "pointer",
                    "reader pointer follows theme and contrast setting \(suffix)")
                let dimensions =
                    try await w.preview.run(
                        """
                        const css=s=>getComputedStyle(document.querySelector(s))
                        const number=v=>Math.round(parseFloat(v)*100)
                        return [number(css('p').lineHeight),number(css('h1').fontSize),
                             number(css('.code-sample').borderRadius),number(css('.code-language').borderRadius)]
                        """) as? [Double] ?? []
                let lead = look.leading(Prefs.spacing(for: look))
                let pixels: [CGFloat] = [
                    lead.reader * (Prefs.size + 1), look.heading.first * (Prefs.size + 1),
                    look.radius.block, look.radius.tag,
                ]
                check(
                    dimensions.count == pixels.count
                        && zip(dimensions, pixels).allSatisfy { abs($0 - Double($1) * 100) < 2 }
                        && writer.paragraph.lineSpacing == lead.lineGap(size: Prefs.size, instant: false),
                    "source and web metrics match theme \(suffix) \(dimensions)")
                let tokens = [p.keyword, p.string, p.number, p.function, p.comment, p.removed]
                let ratios = tokens.flatMap { [contrast($0, p.editor), contrast($0, p.codePaper)] }
                let checkPairs = [
                    (p.title, p.preview), (p.text, p.preview), (p.detail, p.tint), (p.accent, p.editor),
                    (p.accent, p.inline), (p.detail, p.codePaper), (p.accent, p.codePaper),
                    (p.detail, p.editor), (p.detail, p.preview), (p.seal, p.preview), (p.seal, p.editor),
                    (p.detail, p.margin), (p.bookmark, p.margin), (p.accent, p.margin), (p.section, p.margin),
                    (p.section, p.editor), (p.section, p.preview), (p.headingInk(4), p.editor),
                    (p.headingInk(4), p.preview),
                ]
                let minimum = (ratios + checkPairs.map { contrast($0.0, $0.1) }).min()!
                check(
                    minimum >= 4.5 && p.style == theme && p.dark == (mode == "dark"),
                    "palette \(suffix) text and token contrast \(String(format:"%.2f",minimum))")
                let colors =
                    try await w.preview.run(
                        """
                        const style=s=>getComputedStyle(document.querySelector(s))
                        return [style('html').backgroundColor,style('h1').color,style('blockquote').backgroundColor,
                            style('th').backgroundColor,style('.code-sample').backgroundColor,style('.hljs-keyword').color,
                            style('li.task.done').color,style('p code').color,style('input:checked').backgroundColor]
                        """) as? [String]
                check(
                    colors
                        == [
                            p.preview, p.title, p.tint, p.tint, p.codePaper, p.keyword, p.detail, p.accent,
                            p.accent,
                        ].map(rgb), "web and native \(suffix) use the same colors for each module")
                let band = writer.activeLineBand
                check(band?.intersects(writer.visibleRect) == true, "active source line \(suffix)")
                check(w.status.contentTintColor == p.detail, "quiet readable footer \(suffix)")
                check(w.toc.selectedRow == 1, "current section \(suffix) selected \(w.toc.selectedRow)")
                if proofs { try await proof(w, to: dir.appendingPathComponent("split-\(suffix).png")) }
                writer.setSelectedRange(NSRange(location: index, length: 2))
                check(writer.activeLineBand == nil, "source band yields to selection \(suffix)")
                writer.setSelectedRange(NSRange(location: 0, length: 0))
                w.showOutline(false)
                w.setMode(3)
                window.setContentSize(NSSize(width: 930, height: 965))
                writer.setSelectedRange(NSRange(location: "# 潮汐札记\n".utf16.count, length: 0))
                w.scroll.contentView.scroll(to: .zero)
                await pause(260)
                let face = writer.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
                check(
                    face?.pointSize == round(look.heading.first * (Prefs.size + 1))
                        && writer.paragraph.lineSpacing == lead.lineGap(size: Prefs.size, instant: true),
                    "instant view uses the heading scale and leading \(suffix)")
                check(
                    writer.activeLineBand == nil && !doc.isDocumentEdited && (try? doc.file.encode()) == original,
                    "instant view retains exact sample \(suffix)")
                if proofs { try await proof(w, to: dir.appendingPathComponent("live-\(suffix).png")) }
            }
        }
        try await verifyThemeSettings(w, dir: dir, proofs: proofs)
        check(
            !doc.isDocumentEdited && (try? doc.file.encode()) == original,
            "switching themes, spacing and illustrations never changes Markdown")
    }

    private static func verifyThemeSettings(_ w: Workspace, dir: URL, proofs: Bool) async throws {
        let app = NSApp.delegate as! ApplicationDelegate
        Prefs.set("mode", "light")
        w.setMode(1)
        w.showOutline(true)
        w.window?.setContentSize(NSSize(width: 1310, height: 880))
        app.showPreferences(nil)
        guard let s = app.preferences, let window = s.window else { throw CocoaError(.fileReadUnknown) }
        let keys = PageTheme.allCases.map(\.lineKey) + ["inkCursor", "showIllustration"]
        let old = keys.map { ($0, Prefs.defaults.object(forKey: $0)) }
        defer {
            for (key, value) in old { Prefs.defaults.set(value, forKey: key) }
            window.close()
        }
        let selection = w.writer.selectedRange()
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        var brushes = Set<String>()
        for (i, theme) in PageTheme.allCases.enumerated() {
            let style = theme.rawValue
            s.cards[i].performClick(nil)
            await pause(170)
            check(
                Prefs.page == theme && s.cards.filter { $0.state == .on }.map(\.tag) == [i]
                    && s.spacing.selectedSegment == 0 && s.cursor.isEnabled == !contrast
                    && s.illustration.isEnabled == !contrast, "appearance panel switches to \(style)")
            if proofs {
                try proofPanel(window, to: dir.appendingPathComponent("panel-\(style).png"), withFrame: true)
                try proofPointers(to: dir.appendingPathComponent("pointers-\(style).png"))
            }
            let setting = LineSpacing.allCases[(i + 1) % LineSpacing.allCases.count]
            s.spacing.selectedSegment = LineSpacing.allCases.firstIndex(of: setting)!
            _ = s.spacing.sendAction(s.spacing.action, to: s.spacing.target)
            await pause(180)
            let leading = theme.leading(setting)
            check(
                Prefs.spacing(for: theme) == setting && w.writer.selectedRange() == selection
                    && w.writer.paragraph.lineSpacing == leading.lineGap(size: Prefs.size, instant: false),
                "line spacing control updates source and keeps selection \(style)")
            let html = try await w.preview.export(title: theme.name)
            let rhythm =
                try await w.preview.run("return document.documentElement.style.getPropertyValue('--leading')")
                as? String ?? ""
            check(
                Double(rhythm) == Double(leading.reader) && html.contains("--leading")
                    && html.contains("data-theme=\"\(style)\"") && !html.contains("--moye-action")
                    && !html.contains("data:image/png") && !html.contains(theme.illustration),
                "HTML includes typography and excludes UI assets \(style)")
            brushes.insert(InkCursor.webBrush)
            if !contrast {
                s.illustration.performClick(nil)
                check(
                    !InkArt.visible && w.sidebar.illustrationHeight == 0 && InkCursor.enabled,
                    "hiding art keeps the pointer \(style)")
                s.illustration.performClick(nil)
                s.cursor.performClick(nil)
                check(
                    w.sidebar.illustrationHeight > 0 && InkCursor.action === NSCursor.pointingHand
                        && InkCursor.text === NSCursor.iBeam, "hiding pointer keeps the art \(style)")
                s.cursor.performClick(nil)
            }
        }
        check(brushes.count == PageTheme.allCases.count, "four distinct reader pointers")
        if let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{f703}",
            charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124)
        {
            s.cards.last?.keyDown(with: event)
            check(
                Prefs.page == .jade && s.spacing.selectedSegment == 1,
                "right arrow wraps to the first theme and restores its spacing")
        } else {
            check(false, "theme key event available")
        }
        window.close()
        guard proofs else { return }
        w.showOutline(false)
        w.setMode(3)
        let blank = MoyeDocument()
        NSDocumentController.shared.addDocument(blank)
        blank.makeWindowControllers()
        blank.showWindows()
        defer { blank.close() }
        guard let sheet = blank.workspace, let pane = sheet.window else { throw CocoaError(.fileReadUnknown) }
        sheet.showOutline(false)
        sheet.setMode(3)
        pane.setContentSize(NSSize(width: 890, height: 515))
        for theme in PageTheme.allCases {
            Prefs.set("theme", theme.rawValue)
            await pause(160)
            try await proof(sheet, to: dir.appendingPathComponent("empty-\(theme.rawValue).png"))
        }
        check(
            sheet.writer.string.isEmpty && (try? blank.file.encode())?.isEmpty == true
                && !blank.isDocumentEdited && !NSApp.isActive,
            "illustrated blank pages are empty and remain offscreen")
    }
}

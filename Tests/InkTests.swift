import AppKit

extension Integration {
    // Render cursor images directly. No global pointer changes or desktop capture.
    static func proofPointers(to file: URL) throws {
        let panel = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 160,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: panel)
        for dark in [false, true] {
            let x: CGFloat = dark ? 300 : 0
            Palette(dark: dark, style: Prefs.theme).preview.setFill()
            NSRect(x: x, y: 0, width: 300, height: 160).fill()
            for (i, cursor) in [InkCursor.brush, InkCursor.pen].enumerated() {
                let s = cursor.image.size
                let factor = min(4, 120 / max(s.width, s.height))
                let center = x + (i == 0 ? 86 : 212)
                let box = NSRect(
                    x: center - s.width * factor / 2, y: 80 - s.height * factor / 2,
                    width: s.width * factor, height: s.height * factor)
                cursor.image.draw(in: box)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try panel.representation(using: .png, properties: [:])?.write(to: file)
    }

    static func verifyInk(_ dir: URL) async throws {
        let page = dir.appendingPathComponent("湖上小记.md")
        try FileManager.default.copyItem(at: Asset.url("湖上小记.md"), to: page)
        let bytes = try Data(contentsOf: page)
        let proofing = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        let keys = ["theme", "mode", "bodyFont", "codeFont", "size", "toolbarMode", "mono", "inkCursor"]
        let defaults = keys.map { ($0, Prefs.defaults.object(forKey: $0)!) }
        defer { for (k, v) in defaults { Prefs.set(k, v) } }
        for key in keys where key != "mode" { Prefs.defaults.removeObject(forKey: key) }
        check(Prefs.theme == "ink" && Prefs.inkCursor, "fresh installations use the ink theme")
        let (doc, w) = try await openFixture(page)
        let win = w.window!
        let writer = w.writer
        let app = NSApp.delegate as! ApplicationDelegate
        defer {
            app.preferences?.close()
            app.guide?.close()
            w.setMode(1)
            w.showOutline(false)
            doc.updateChangeCount(.changeCleared)
            doc.close()
            LayoutPreferences.reset()
        }
        func quiet(_ window: NSWindow) -> Bool {
            !NSApp.isActive && NSApp.activationPolicy() == .prohibited
                && window.alphaValue == 0 && window.ignoresMouseEvents
        }
        func snapshot(_ name: String, of target: Workspace? = nil) async throws {
            guard proofing else { return }
            try await proof(target ?? w, to: dir.appendingPathComponent("ink-" + name + ".png"))
        }
        check(quiet(win), "writing fixtures are transparent and ignore mouse events")
        check(
            InkArt.image(for: w.palette) != nil && w.palette.isInk && !w.palette.dark,
            "ink art and light palette are available"
        )
        check(
            win.tab.attributedTitle?.string == "湖上小记" && win.tab.toolTip == page.path
                && doc.fileURL == page && w.caption?.name == "湖上小记", "tab and caption keep full file identity")
        let themeMenu = NSMenu()
        Workspace.themes(themeMenu)
        let styles = themeMenu.items.filter { $0.representedObject is String }
        check(
            styles.compactMap { $0.representedObject as? String } == Typography.themeKeys
                && styles.filter { w.validateMenuItem($0) && $0.state == .on }.map(\.title) == ["松烟"],
            "theme menu has one active palette and stable keys")
        let commands = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }
        check(
            commands.contains { $0.keyEquivalent == "t" && $0.action == #selector(Workspace.newTab(_:)) }
                && commands.contains { $0.keyEquivalent == "j" && $0.action == #selector(Workspace.showChapters) },
            "tabs and chapters have menu shortcuts")
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        check(
            InkCursor.enabled == !contrast && InkCursor.brush.hotSpot == NSPoint(x: 2, y: 22)
                && InkCursor.pen.hotSpot.y == NSCursor.iBeam.hotSpot.y,
            "ink pointers preserve the insertion hot spot")
        if proofing { try proofPointers(to: dir.appendingPathComponent("ink-pointers.png")) }
        func pointer() async throws -> String {
            try await w.preview.run(
                "return getComputedStyle(document.querySelector('input[type=checkbox]')).cursor") as? String ?? ""
        }
        let originalPointer = try await pointer()
        check(
            contrast ? originalPointer == "pointer" : originalPointer.contains("data:image/png"),
            "WebKit tasks share the native brush pointer")
        let exported = try await w.preview.export(title: "湖上小记")
        check(
            !exported.contains("--moye-action") && !exported.contains("PineLake")
                && !exported.contains("data:image/png")
                && exported.contains("湖上小记") && exported.contains("--head"),
            "the artwork and cursors stay out of HTML")
        // Show the last paragraph in both panes of the reference image.
        win.setContentSize(NSSize(width: 1360, height: proofing ? 1080 : 861))
        w.showOutline(true)
        writer.setSelectedRange(NSRange(location: (writer.string as NSString).range(of: "小雨").location, length: 0))
        await pause(250)
        check(
            w.toc.selectedRow == 1 && w.chapter.isHidden && w.chapter.current == 1
                && (contrast || w.sidebar.illustrationHeight > 0),
            "sidebar selection and ink foot track short headings")
        try await snapshot("split")
        w.outlineSearch.stringValue = "雨"
        w.searchHeadings()
        check(
            w.visibleHeadings == [1] && w.chapterMenu().items.count == 4,
            "heading filter leaves full navigation available")
        try await snapshot("filter")
        w.outlineSearch.clearValue()
        w.showOutline(false)
        check(
            !w.chapter.isHidden && w.chapter.title == "听雨" && w.chapter.frame.maxX < w.status.frame.minX,
            "compact chapter selector appears beside centered statistics")
        let menu = w.chapterMenu()
        check(
            menu.items.map(\.indentationLevel) == [0, 1, 1, 1]
                && menu.items.filter { $0.state == .on }.map(\.title) == ["听雨"],
            "hierarchical chapter menu checks current row")
        guard let bridge = menu.item(at: 2) else { throw CocoaError(.fileReadUnknown) }
        w.chooseChapter(bridge)
        check(
            w.chapter.title == "过桥" && writer.selectedRange().location == w.lines.start(w.headings[2].line),
            "chapter selection jumps to the right Markdown heading")
        w.setMode(2)
        w.chooseChapter(menu.items[1])
        check(w.chapter.current == 1 && w.mode == 2, "chapter jump stays in preview")
        w.setMode(3)
        win.setContentSize(NSSize(width: 1060, height: 887))
        writer.setSelectedRange(NSRange(location: "# 湖上小记\n".utf16.count, length: 0))
        w.showOutline(true)
        w.scroll.contentView.scroll(to: .zero)
        await pause(270)
        let hit = NSPoint(
            x: writer.textContainerOrigin.x + 8,
            y: writer.textContainerOrigin.y
                + writer.verticalOffset(for: (writer.string as NSString).range(of: "- [x]").location) + 10)
        check(
            writer.live.pointerHit(hit, view: writer).action
                && !writer.live.pointerHit(NSPoint(x: hit.x + 45, y: hit.y), view: writer).action,
            "brush hit target is limited to the task checkbox")
        try await snapshot("live")
        let caret = writer.selectedRange()
        let savedLayout = LayoutPreferences.keys.map { Prefs.defaults.object(forKey: $0) as? NSNumber }
        w.toggleFocus()
        await pause(135)
        check(
            w.layoutBeforeFocus != nil && w.sidebar.isHidden && !w.statusShown && win.toolbar?.isVisible == false
                && win.titleVisibility == .hidden && w.mode == 3 && writer.selectedRange() == caret,
            "focus hides surrounding controls without changing editing mode or selection")
        try await snapshot("focus")
        w.search.show(replace: false)
        func escape() {
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false,
                keyCode: 53)
            {
                win.sendEvent(event)
            }
        }
        escape()
        check(w.layoutBeforeFocus != nil && !w.search.visible, "Escape dismisses search before exiting focus")
        escape()
        check(
            w.layoutBeforeFocus == nil && !w.sidebar.isHidden && w.statusShown && win.toolbar?.isVisible == true
                && savedLayout == LayoutPreferences.keys.map { Prefs.defaults.object(forKey: $0) as? NSNumber },
            "Escape from focus restores the previous layout without writing preferences")
        w.toggleTools()
        w.toggleFocus()
        w.toggleFocus()
        check(
            win.toolbar?.isVisible == false && win.titleVisibility == .visible,
            "focus respects a previously hidden toolbar")
        w.toggleTools()
        app.showPreferences(nil)
        if let prefs = app.preferences, let settings = prefs.window {
            await pause(130)
            check(
                quiet(settings) && prefs.cursor.state == .on && prefs.cards.last?.state == .on,
                "settings are isolated and show current cursor and theme")
            if proofing {
                try proofPanel(settings, to: dir.appendingPathComponent("ink-settings.png"), withFrame: true)
            }
            check(prefs.motion.isEnabled == InkMotion.permitted && (prefs.motion.state == .on) == Prefs.writingMotion,
                "writing motion honors the accessibility override without losing its preference")
            if InkMotion.permitted {
                let prior = Prefs.writingMotion
                prefs.motion.performClick(nil)
                check(Prefs.writingMotion != prior && InkMotion.enabled != prior,
                    "writing motion can be disabled independently of the pointer and illustration")
                prefs.motion.performClick(nil)
            }
            if contrast {
                check(!prefs.cursor.isEnabled && !InkCursor.enabled, "high contrast uses standard cursors")
            } else {
                prefs.cursor.performClick(nil)
                let fallbackPointer = try await pointer()
                check(
                    !Prefs.inkCursor && InkCursor.action === NSCursor.pointingHand
                        && InkCursor.text === NSCursor.iBeam
                        && fallbackPointer == "pointer",
                    "disable ink pointers in native and web views without reopening")
                prefs.cursor.performClick(nil)
            }
            Prefs.set("mode", "dark")
            await pause(160)
            check(
                settings.backgroundColor == Palette(dark: true, style: "ink").editor, "settings follow dark paper")
            if proofing {
                try proofPanel(settings, to: dir.appendingPathComponent("ink-settings-night.png"), withFrame: true)
            }
            Prefs.set("mode", "light")
            settings.close()
        } else {
            check(false, "ink settings available")
        }
        app.shortcuts()
        if let guide = app.guide?.window {
            check(quiet(guide), "shortcut guide is also non-interactive in test sessions")
            if proofing { try proofPanel(guide, to: dir.appendingPathComponent("ink-guide.png"), withFrame: true) }
            guide.close()
        }
        Prefs.set("mode", "dark")
        await pause(240)
        check(w.palette.dark && w.palette.isInk, "night ink updates in place")
        try await snapshot("night")
        w.showOutline(false)
        try await snapshot("chapter")
        Prefs.set("mode", "light")
        w.search.show(replace: true)
        w.search.query.stringValue = "水"
        w.search.query.onChange?()
        await pause(280)
        try await snapshot("find")
        w.search.dismiss()
        win.setContentSize(NSSize(width: 720, height: 500))
        w.updateChapter(at: w.headings[3].line)
        check(
            !w.chapter.isHidden && w.chapter.frame.maxX < w.status.frame.minX,
            "short chapter links fit small windows")
        w.showOutline(true)
        let headings = w.headings
        w.showOutline(false)
        w.updateHeadings([
            Heading(level: 1, line: 0, title: "序"),
            Heading(level: 2, line: 1, title: String(repeating: "山水", count: 75)),
        ])
        w.updateChapter(at: 1)
        check(
            !w.chapter.isHidden && w.chapter.frame.maxX < w.status.frame.minX && w.chapter.frame.width <= 248
                && w.chapterMenu().items[1].title.hasSuffix("…"), "long titles are bounded in narrow windows")
        w.showOutline(true)
        w.updateHeadings((0..<33).map { Heading(level: 2, line: $0, title: "同名章节") })
        if InkArt.visible {
            check(w.sidebar.illustrationHeight > 0 && !w.sidebar.scene.isHidden,
                "long outlines keep the illustration underneath the headings")
        }
        let repeatMenu = w.chapterMenu()
        check(
            repeatMenu.items[1].tag != repeatMenu.items[2].tag
                && repeatMenu.items[1].toolTip != repeatMenu.items[2].toolTip,
            "duplicate titles have distinct targets and line details")
        w.showOutline(false)
        w.updateHeadings((0..<96).map { Heading(level: 2, line: $0, title: "卷 \($0)") })
        let savedOutline = LayoutPreferences.showOutline
        w.showChapters()
        check(
            w.priorOutlineQuery != nil && !w.sidebar.isHidden && LayoutPreferences.showOutline == savedOutline,
            "large chapter lookup temporarily reveals the searchable outline")
        w.outlineSearch.stringValue = "卷 3"
        w.searchHeadings()
        w.outlineSearch.onSubmit?(false)
        check(
            w.sidebar.isHidden && w.priorOutlineQuery == nil && w.outlineSearch.stringValue.isEmpty
                && w.writer.selectedRange().location == w.lines.start(3)
                && LayoutPreferences.showOutline == savedOutline,
            "choosing a chapter restores the hidden outline and search state")
        w.showChapters()
        w.outlineSearch.onCancel?()
        check(w.sidebar.isHidden && w.priorOutlineQuery == nil, "cancel restores a temporarily open outline")
        w.updateHeadings(headings)
        w.showOutline(false)
        win.setContentSize(NSSize(width: 972, height: 675))
        Prefs.set("bodyFont", "system")
        guard let first = styles.first, let last = styles.last else { throw CocoaError(.fileReadUnknown) }
        w.chooseTheme(first)
        check(
            Prefs.theme == "jade" && InkCursor.enabled == !contrast && writer.typography.body == "system"
                && win.tab.accessoryView != nil,
            "jade preserves the custom font and shares pointer and tab preferences")
        w.chooseTheme(last)
        check(
            Prefs.theme == "ink" && writer.typography.heading == "system",
            "explicit font survives ink theme selection")
        Prefs.set("bodyFont", "auto")
        let oldSelection = writer.selectedRange()
        let oldDocs = NSDocumentController.shared.documents
        win.newWindowForTab(nil)
        await pause(320)
        let added = NSDocumentController.shared.documents.filter { !oldDocs.contains($0) }
        if let other = added.first as? MoyeDocument, let blank = other.workspace, let otherWindow = blank.window {
            check(
                added.count == 1 && quiet(otherWindow) && win.tabbedWindows?.contains(otherWindow) == true
                    && otherWindow.tab.accessoryView != nil && win.tab.accessoryView != nil
                    && other.fileURL == nil && blank.writer.string.isEmpty,
                "a native tab opens one empty independent document")
            try await snapshot("tabs", of: blank)
            blank.writer.insertText("/", replacementRange: NSRange(location: NSNotFound, length: 0))
            await pause(210)
            check(
                blank.quickInsert.visible && writer.selectedRange() == oldSelection,
                "slash menu in a new tab leaves original selection alone")
            blank.quickInsert.dismiss()
            win.tabGroup?.selectedWindow = win
            await pause(180)
            check(
                win.tabGroup?.selectedWindow === win && writer.selectedRange() == oldSelection,
                "returning to a native tab preserves selection")
            other.updateChangeCount(.changeCleared)
            other.close()
        } else {
            check(false, "new document tab is present")
        }
        check(
            !doc.isDocumentEdited && (try? doc.file.encode()) == bytes,
            "ink styling and navigation preserve file bytes and clean state")
        let stale = w.chapterMenu().items[2]
        writer.replace(Change(NSRange(location: 0, length: 0), "前言\n"))
        let here = writer.selectedRange()
        w.chooseChapter(stale)
        check(writer.selectedRange() == here, "outdated chapter actions are ignored after editing")
        writer.replace(Change(NSRange(location: 0, length: w.lines.length), ""))
        check(w.info.chars == 0 && w.info.words == 0, "clearing a sheet resets both counters immediately")
        await pause(140)
        try await snapshot("empty")
        if proofing {
            writer.insertText("/", replacementRange: NSRange(location: NSNotFound, length: 0))
            await pause(220)
            try await snapshot("insert")
            writer.doCommand(by: #selector(NSResponder.moveRight(_:)))
            await pause(130)
            try await snapshot("grid")
            w.quickInsert.dismiss()
        }
        check(!NSApp.isActive && quiet(win), "all ink tests remained in the background")
    }
}

extension Integration {
    static func verifyWriting(_ dir: URL) async throws {
        let prior = ["writingMotion", "sync", "showIllustration", "toolbarMode"].map {
            ($0, Prefs.defaults.object(forKey: $0)!)
        }
        defer { for (key, value) in prior { Prefs.set(key, value) } }
        Prefs.set("toolbarMode", "elegant")
        Prefs.set("writingMotion", true)
        Prefs.set("showIllustration", true)
        Prefs.set("sync", true)
        let url = dir.appendingPathComponent("雨中行.md")
        let long = String(repeating: "雨落小桥，水面有微光。", count: 7)
        let chapters = (1...40).map { "## 小径\($0)\n\n沿溪而行。\n" }.joined(separator: "\n")
        let raw = "# 山路\n\n- \(long)\n  - [x] 松针\n- \n\n## 茶室\n\n~~~\n- 代码\n~~~\n\n" + chapters
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
            LayoutPreferences.reset()
        }
        let win = w.window!
        let writer = w.writer, motion = writer.motion
        w.setMode(1)
        w.showOutline(true)
        win.setContentSize(NSSize(width: 1072, height: 700))
        w.layout()
        win.makeFirstResponder(writer)
        let empty = (raw as NSString).range(of: "- \n").location + 2
        writer.setSelectedRange(NSRange(location: empty, length: 0))
        await pause(340)
        func indent(_ sample: String) -> CGFloat {
            let i = (raw as NSString).range(of: sample).location
            return (writer.textStorage?.attribute(.paragraphStyle, at: i, effectiveRange: nil) as? NSParagraphStyle)?
                .headIndent ?? 0
        }
        check(indent("雨落") > 0 && indent("松针") > indent("雨落") && indent("代码") == 0,
            "wrapped list items align to their text, leaving fenced examples alone")
        let before = try await w.preview.run("""
            const item=document.querySelector('li[data-pending]:empty')
            return item && /rgba.*0[)]$/.test(getComputedStyle(item,'::marker').color)
              ? document.querySelector('h2').offsetTop : -1
            """) as? Int
        check((before ?? -1) > 0, "only the current empty list marker recedes in the preview")
        let exported = try await w.preview.export(title: "雨中行")
        check(!exported.contains("data-pending") && !exported.contains("data-ink-rail") && exported.contains("<li"),
            "the reading controls and temporary marker state stay out of HTML export")
        if !InkMotion.enabled {
            check(!InkMotion.permitted, "accessibility settings suppress animated glyphs")
        } else if let box = writer.insertionSite() {
            check(writer.visibleRect.contains(NSPoint(x: box.minX, y: box.midY)) && box.height > 10,
                "insertion geometry follows the actual text layout")
            motion.cancel()
            motion.arrive(in: writer, at: box, time: 1)
            check(motion.attached && motion.animating == (true, true) && motion.superview === writer
                && abs(motion.frame.midX - box.minX) < 1 && motion.hitTest(.zero) == nil,
                "the ink and nib animate in place without intercepting pointer events")
            let nib = motion.pen
            let point = motion.convertFromLayer(nib.mark.position)
            let breath = nib.mark.animation(forKey: "breath") as? CABasicAnimation
            check(breath?.repeatCount == .infinity && breath?.autoreverses == true
                && nib.mark.path != nil && abs(point.x + motion.frame.minX - box.minX) < 1
                && abs(point.y + motion.frame.minY - box.maxY) < 3,
                "the breathing nib rests at the foot of the native insertion point")
            func origin() -> CGPoint {
                let glide = nib.mark.animation(forKey: "glide") as? CABasicAnimation
                let start = (glide?.fromValue as? NSValue)?.pointValue ?? nib.mark.position
                return CGPoint(x: start.x - nib.mark.position.x, y: start.y - nib.mark.position.y)
            }
            motion.arrive(in: writer, at: box.offsetBy(dx: 12, dy: 0), time: 1.06)
            check(!motion.animating.tip && abs(origin().x + 12) < 1 && origin().y == 0
                && nib.trail.animation(forKey: "stroke") != nil && nib.mark.animation(forKey: "settle") != nil,
                "a quick right arrow draws a short stroke without another flash")
            motion.arrive(in: writer, at: box.offsetBy(dx: 22, dy: 0), time: 1.41)
            check(motion.animating == (true, false), "ordinary typing only leaves a brief nib accent")
            motion.arrive(in: writer, at: box.offsetBy(dx: -8, dy: box.height), time: 1.66)
            check(motion.animating == (true, true) && origin().x == 0 && abs(origin().y) < 5
                && nib.trail.animation(forKey: "stroke") == nil
                && abs(origin().y) > 0, "a line change adds a vertical local accent without crossing the line")
            motion.arrive(in: writer, at: box.offsetBy(dx: -700, dy: box.height), time: 2)
            check(origin().x > 0 && origin().x <= 44, "a distant jump has a bounded, directional ink stroke")
            writer.setSelectedRange(NSRange(location: 2, length: 1))
            check(motion.isHidden && motion.animating == (false, false) && writer.insertionSite() == nil
                && nib.trail.animationKeys() == nil && nib.mark.animationKeys() == nil,
                "selecting text immediately stops ink feedback")
        } else {
            check(false, "insertion point available in the offscreen fixture")
        }
        await pause(90)
        let restored = try await w.preview.run("""
            return !document.querySelector('li[data-pending]') ? document.querySelector('h2').offsetTop : -2
            """) as? Int
        check(restored == before, "restoring the marker preserves the next chapter's position")
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        w.jump(w.headings[1].line)
        if InkMotion.enabled && InkArt.visible {
            check(w.outlineMotion.frame?.end == 1, "a chapter jump starts a single outline arrival")
            await pause(320)
            check(w.outlineMotion.frame == nil, "the outline has no idle animation after landing")
        }
        w.jump(0)
        Prefs.set("writingMotion", false)
        check(!InkMotion.enabled && motion.isHidden && w.outlineMotion.frame == nil,
            "switching off motion cancels active effects immediately")
        await pause(260)
        if !w.nativeRails {
            let left = w.editorRail, right = w.previewRail
            let directory = w.outlineRail
            let clip = w.outlineScroll.contentView
            let atStart = clip.bounds.minY
            let cursor = writer.selectedRange()
            let scene = w.sidebar.scene
            let startFrame = scene.frame
            check(!directory.isHidden && scene.isHidden == !InkArt.visible && w.outlineScroll.verticalScroller == nil
                && directory.thumbRect.width == 2 && directory.thumbRect.height <= 62
                && directory.frame.maxX <= w.sidebar.bounds.width - 5,
                "long outlines keep their painting and a narrow rail clear of the resize handle")
            check([directory, left, right].allSatisfy { $0.markHasSoftEnds },
                "all three panes have softly tapered scroll markers")
            directory.begin(at: directory.thumbRect.midY)
            directory.drag(to: directory.bounds.height * 0.82)
            check(clip.bounds.minY > atStart + 80 && directory.thumbRect.width == 3
                && directory.markOpacity > 0.7 && directory.captionText == nil && writer.selectedRange() == cursor,
                "directory scrolling leaves the active heading and writing selection in place")
            if InkArt.visible {
                let point = CGPoint(x: scene.bounds.midX, y: scene.bounds.midY)
                let target = w.background.hitTest(scene.convert(point, to: w.background.superview))
                let row = w.toc.row(at: w.toc.convert(point, from: scene))
                check(scene.frame == startFrame && !scene.isHidden && scene.coveredHeight > 0
                    && scene.alphaValue >= 0.25 && scene.alphaValue < 0.6,
                    "the scroll position leaves a visible, quieter landscape fixed to the bottom")
                check(row >= 0 && target?.isDescendant(of: w.toc) == true && scene.hitTest(scene.convert(point, to: w.sidebar)) == nil,
                    "titles above the landscape keep their pointer targets")
            }
            check(w.cancelResize() && abs(clip.bounds.minY - atStart) < 1 && !directory.dragging,
                "Escape restores the outline without changing the document")
            await pause(790)
            let always = UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
            check([left, right, directory].allSatisfy { $0.markOpacity == (always ? 0.22 : 0) },
                "idle rails disappear or remain as faint markers when always visible is requested")
            let viewport = try await w.preview.run("return innerWidth-document.documentElement.clientWidth") as? Int
            check(!left.isHidden && !right.isHidden && w.scroll.verticalScroller == nil && viewport == 0,
                "both rails leave the viewport width intact")
            check(left.frame.maxX <= w.divider.frame.minX && left.thumbRect.width == 2 && left.thumbRect.height <= 86 && left.frame.width >= 14,
                "the narrow rail has its own drag area clear of the split handle")
            let y = w.scroll.contentView.bounds.minY
            if let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: -125, wheel2: 0, wheel3: 0), let event = NSEvent(cgEvent: wheel) {
                // Deliver directly to the test views. Never post system input.
                left.scrollWheel(with: event)
                await pause(170)
                check(w.scroll.contentView.bounds.minY > y + 30, "scroll wheel reaches the source through its rail")
                let before = try await w.preview.run("return Math.round(scrollY)") as? Int
                right.scrollWheel(with: event)
                await pause(240)
                let after = try await w.preview.run("return Math.round(scrollY)") as? Int
                check((after ?? 0) > (before ?? 0) + 30, "scroll wheel reaches WebKit through its rail")
                w.jump(0)
                await pause(260)
            } else { check(false, "local scroll wheel fixture") }
            left.begin(at: left.thumbRect.midY)
            left.drag(to: left.bounds.height * 0.52)
            await pause(200)
            let linked = try await w.preview.run("return Math.round(scrollY)") as? Int
            check(left.thumbRect.width == 3 && left.captionText?.contains("小径") == true
                && w.scroll.contentView.bounds.minY > y + 100 && (linked ?? 0) > 100,
                "dragging the source rail shows a chapter and also moves the linked preview")
            check(w.cancelResize() && abs(w.scroll.contentView.bounds.minY - y) < 1 && left.captionText == nil,
                "Escape restores the source position and removes the chapter hint")
            await pause(240)
            w.toggleSync()
            let original = w.scroll.contentView.bounds.minY
            let start = try await w.preview.run("return Math.round(scrollY)") as? Int
            right.begin(at: right.thumbRect.midY)
            right.drag(to: right.bounds.height * 0.55)
            await pause(220)
            let moved = try await w.preview.run("return Math.round(scrollY)") as? Int
            check(right.captionText?.contains("%") == true && (moved ?? 0) > (start ?? 0) + 100
                && abs(w.scroll.contentView.bounds.minY - original) < 1,
                "independent preview drag does not move the writer")
            _ = w.cancelResize()
            await pause(180)
            let reset = try await w.preview.run("return Math.round(scrollY)") as? Int
            check(reset == start && !right.dragging, "Escape restores the reading rail too")
            w.toggleSync()
        } else {
            check(w.editorRail.isHidden && w.previewRail.isHidden && w.outlineRail.isHidden && w.scroll.hasVerticalScroller && w.outlineScroll.hasVerticalScroller,
                "high contrast and VoiceOver keep native scrollbars")
        }
        w.setMode(2)
        await pause(180)
        check(w.editorRail.isHidden && w.preview.pendingItem == -1,
            "read-only mode hides the editing rail and releases the pending marker")
        w.setMode(3)
        await pause(250)
        check(w.previewRail.isHidden && w.instantRight.frame.maxX <= w.editorRail.frame.minX + (w.nativeRails ? 24 : 0),
            "instant editing retains a separate measure handle")
        check(writer.string == raw && !doc.isDocumentEdited && !NSApp.isActive && win.alphaValue == 0,
            "motion, navigation and mode changes leave bytes, dirty state and foreground untouched")
    }
}

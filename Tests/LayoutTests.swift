import AppKit
import WebKit

extension Integration {
    static func verifyReflow(_ w: Workspace) async throws {
        let p = w.preview
        w.setMode(2)
        await pause()
        p.setReadingWidth(700)
        await pause()
        _ = try await p.run("window.scrollTo(0,document.body.scrollHeight);return true")
        await pause()
        p.setReadingWidth(360)
        await pause()
        let atEnd =
            try await p.run("return Math.abs(document.documentElement.scrollHeight - scrollY - innerHeight)<2")
            as? Bool
        check(atEnd == true, "width change keeps the last section in view")
        p.setReadingWidth(0)
        await pause()
        _ = try await p.run("window.scrollTo(0,document.body.scrollHeight*0.57);return true")
        for _ in 0..<15 {
            if let point = w.readingPosition, point.ratio > 0.5 && point.ratio < 0.7 { break }
            await pause(60)
        }
        let caret = w.writer.selectedRange()
        w.setMode(1)
        await pause()
        let progress =
            w.scroll.contentView.bounds.minY / max(1, w.writer.bounds.height - w.scroll.contentSize.height)
        check(progress > 0.5 && progress < 0.7, "return from preview at the section being read")
        check(w.writer.selectedRange() == caret, "mode switch preserves selection")
        w.setMode(2)
        await pause()
        // Change position immediately before switching, with no dependency on
        // WebKit's next display frame or whether this test window is visible.
        let pending =
            try await p.run(
                """
                window.scrollTo(0,(document.documentElement.scrollHeight-innerHeight)*0.36)
                return window.moyePendingPosition()?.[1] ?? -1
                """) as? Double ?? -1
        check(abs(pending - 0.36) < 0.01, "measure an undelivered preview scroll before resize")
        w.setMode(1)
        await pause(300)
        let updated =
            w.scroll.contentView.bounds.minY / max(1, w.writer.bounds.height - w.scroll.contentSize.height)
        check(
            abs(updated - 0.36) < 0.05 && w.writer.selectedRange() == caret,
            "immediate preview switch preserves paragraph and selection \(updated)")
        w.setMode(0)
        w.scroll.contentView.scroll(to: NSPoint(x: 0, y: w.writer.bounds.height * 0.33))
        await pause()
        w.setMode(2)
        await pause()
        let fromEditor = try await p.run("return scrollY/document.body.scrollHeight") as? Double ?? 0
        check(fromEditor > 0.24 && fromEditor < 0.42, "editor-only position follows into preview")
        w.setMode(1)
        await pause()
        w.scroll.contentView.scroll(to: .zero)
        await pause()
    }

    static func verifyLayout(_ stage: String) async throws {
        if stage == "write" {
            LayoutPreferences.reset()
            let extra = PageTheme.allCases.map(\.lineKey) + ["showIllustration"]
            for key in ["theme", "bodyFont", "codeFont", "toolbarMode", "mono", "size", "inkCursor"] + extra {
                Prefs.defaults.removeObject(forKey: key)
            }
        }
        let doc = MoyeDocument()
        let paragraph = String(repeating: "拖动边缘调整行宽，尽量保持原来的阅读位置。", count: 19)
        let text = (1...18).map { "## 第 \($0) 节\n\n\(paragraph)\n\n" }.joined()
        let bytes = Data(text.utf8)
        try doc.read(from: bytes, ofType: "net.daringfireball.markdown")
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        let w = doc.workspace!
        let p = w.preview
        let window = w.window!
        func escape() {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
                keyCode: 53)!
            window.sendEvent(event)
        }
        func resize(_ divider: Divider, to x: CGFloat, during: () -> Void = {}) {
            let start = divider.convert(NSPoint(x: divider.bounds.midX, y: 100), to: nil)
            func mouse(_ type: NSEvent.EventType, at value: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: value, y: start.y), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: 1)!
            }
            let end = start.x + x - divider.frame.midX
            divider.mouseDown(with: mouse(.leftMouseDown, at: start.x))
            divider.mouseDragged(with: mouse(.leftMouseDragged, at: end))
            during()
            divider.mouseUp(with: mouse(.leftMouseUp, at: end))
        }
        w.window?.setContentSize(NSSize(width: 1260, height: 670))
        for _ in 0..<70 {
            if p.ready && !w.headings.isEmpty { break }
            await pause(100)
        }
        try await p.awaitAssets()
        func measured() async throws -> Int {
            try await p.run(
                "return parseInt(document.querySelector('.reading-edge.left').getAttribute('aria-valuenow'))")
                as? Int ?? -1000
        }
        func drag(_ side: String, _ distance: Int, cancel: Bool = false) async throws {
            _ = try await p.run(
                """
                const el=document.querySelector('.reading-edge.'+side)
                const rect=el.getBoundingClientRect(),x=rect.left+rect.width/2
                if(document.elementFromPoint(x,120)!==el) throw new Error('edge covered')
                const dispatch=(type,dx)=>el.dispatchEvent(new PointerEvent(type,{pointerId:22,clientX:x+dx,clientY:120,bubbles:true,cancelable:true}))
                dispatch('pointerdown',0)
                dispatch('pointermove',distance)
                dispatch(cancel?'pointercancel':'pointerup',distance)
                return true
                """, arguments: ["side": side, "distance": distance, "cancel": cancel])
            await pause(100)
        }
        if stage == "write" {
            w.setMode(2)
            await pause()
            let start = try await measured()
            check(start == 680, "initial default measure \(start)")
            let hit =
                try await p.run(
                    """
                    const paper=document.querySelector('article'),rect=paper.getBoundingClientRect()
                    const x=rect.left+parseFloat(getComputedStyle(paper).paddingLeft)
                    return [x-55,innerWidth-x+55].every(v=>getComputedStyle(document.elementFromPoint(v,100)).cursor==='ew-resize')
                    """) as? Bool
            check(hit == true, "both marked gutters expose resize cursor")
            try await drag("right", 2)
            check(p.readingWidth == 0 && LayoutPreferences.readingWidth == 0, "small pointer jitter keeps default")
            let widthMenu = NSMenu()
            Workspace.addLayoutItems(to: widthMenu)
            let shortcuts = widthMenu.items.compactMap { $0.submenu }.flatMap { $0.items }
                .filter { $0.action == #selector(Workspace.stepReadingWidth(_:)) }
            check(
                shortcuts.map(\.keyEquivalent) == ["[", "]"]
                    && shortcuts.allSatisfy { $0.keyEquivalentModifierMask == [.option, .command] },
                "width shortcuts")
            for item in shortcuts {
                w.stepReadingWidth(item)
                await pause(100)
                let expected = item.tag < 0 ? start - 32 : start
                check(
                    try await measured() == expected && LayoutPreferences.readingWidth == expected,
                    "step width \(item.tag)")
            }
            _ = try await p.run(
                """
                const el=document.querySelector('.reading-edge.left')
                const x=el.getBoundingClientRect().left+15
                el.dispatchEvent(new PointerEvent('pointerdown',{pointerId:10,clientX:x,clientY:100}))
                el.dispatchEvent(new PointerEvent('pointermove',{pointerId:10,clientX:x+50,clientY:100}))
                return true
                """)
            await pause()
            let liveWidth = try await measured()
            print("Width during drag", liveWidth, "dragging", p.measuring, "saved", LayoutPreferences.readingWidth)
            check(
                liveWidth == start - 100 && p.measuring && LayoutPreferences.readingWidth == start,
                "live preview defers width save")
            escape()
            await pause()
            check(
                try await measured() == start && !p.measuring && LayoutPreferences.readingWidth == start,
                "Escape cancels from the native window")
            let idle =
                try await p.run(
                    """
                    return !document.documentElement.classList.contains('adjusting') &&
                      !document.querySelector('.reading-edge.active') && document.querySelector('.measure-readout').hidden
                    """) as? Bool
            check(idle == true, "no lingering readout or handle after cancel")
            _ = try await p.run(
                """
                const block=document.querySelectorAll('article>p')[8],box=block.getBoundingClientRect()
                scrollTo(0,scrollY+box.top+box.height*0.5-160)
                return true
                """)
            await pause()
            p.setReadingWidth(340)
            await pause()
            let anchorOK =
                try await p.run(
                    """
                    const box=document.querySelectorAll('article>p')[8].getBoundingClientRect()
                    return Math.abs((160-box.top)/box.height-0.5)<0.02
                    """) as? Bool
            check(anchorOK == true, "reading width retains progress within a long paragraph")
            for (key, value) in [
                ("theme", "mono"), (PageTheme.mono.lineKey, "open"), ("theme", "paper"),
                (PageTheme.paper.lineKey, "compact"), ("theme", "ink"),
            ] {
                Prefs.set(key, value)
                await pause(160)
                let section =
                    try await p.run(
                        """
                        const box=document.querySelectorAll('article>p')[8].getBoundingClientRect()
                        return (160-box.top)/box.height
                        """) as? Double ?? -1
                check(abs(section - 0.5) < 0.025, "theme reflow \(key) \(value) retains paragraph \(section)")
            }
            p.setReadingWidth(start)
            _ = try await p.run("scrollTo(0,0);return true")
            await pause()
            try await drag("left", -80)
            check(try await measured() == start + 160, "outward left drag widens symmetrically")
            check(
                p.readingWidth == start + 160 && LayoutPreferences.readingWidth == start + 160,
                "bridge commits width")
            try await drag("right", -35)
            check(try await measured() == start + 90, "inward right drag narrows")
            try await drag("left", 20, cancel: true)
            check(try await measured() == start + 90, "cancel restores current width")
            try await drag("right", 360)
            check(p.readingWidth == -1, "full width persisted as adaptive mode")
            w.window?.setContentSize(NSSize(width: 1020, height: 670))
            // ResizeObserver is asynchronous and can be throttled when a build
            // or another app obscures this window. Check the final width itself.
            // A non-overlay scrollbar reserves a strip on the right. The paper
            // should span the usable WebKit viewport, with two 26 pt margins.
            var adaptiveWidth = try await measured()
            var viewport = try await p.run("return document.documentElement.clientWidth") as? Int ?? 0
            for _ in 0..<20 where viewport > 1020 || adaptiveWidth != viewport - 52 {
                await pause(50)
                adaptiveWidth = try await measured()
                viewport = try await p.run("return document.documentElement.clientWidth") as? Int ?? 0
            }
            check(
                (980...1020).contains(viewport) && adaptiveWidth == viewport - 52,
                "full width responds to window resizing (\(adaptiveWidth) in \(viewport))")
            _ = try await p.run(
                "document.querySelector('.reading-edge.right').dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));return 1"
            )
            await pause()
            check(p.readingWidth == 0, "double click reset")
            w.window?.setContentSize(NSSize(width: 1260, height: 670))
            await pause()
            try await drag("left", 60)
            check(try await measured() == 560, "custom reading width")
            let html = try await p.export(title: "测试")
            check(
                !html.contains("reading-edge") && !html.contains("--measure") && !html.contains("measure-readout"),
                "no controls or screen width in exported HTML")
            w.setMode(1)
            await pause()
            let section = w.headings[8].line
            let y = w.writer.verticalOffset(for: w.lines.start(section))
            w.scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            await pause()
            for ratio in [0.26, 0.63, 0.5] {
                w.setSplit(ratio)
                await pause()
                let now = w.writer.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
                print("Reading line", section, now)
                check(abs(now - CGFloat(section)) < 0.1, "editor stays on same section at split \(ratio)")
            }
            for mode in [1, 3] {
                w.setMode(mode)
                await pause(190)
                let caret = w.writer.selectedRange()
                let here = w.writer.verticalOffset(for: w.lines.start(section))
                w.scroll.contentView.scroll(to: NSPoint(x: 0, y: here))
                await pause(150)
                for theme in ["mono", "paper", "jade", "ink"] {
                    Prefs.set("theme", theme)
                    await pause(180)
                    let now = w.writer.linePosition(w.lines, scrollY: w.scroll.contentView.bounds.minY)
                    check(
                        abs(now - CGFloat(section)) < 0.12 && w.writer.selectedRange() == caret,
                        "editor \(mode) retains section and caret on \(theme) \(now)")
                }
            }
            w.setMode(1)
            await pause(150)
            w.scroll.contentView.scroll(to: .zero)
            await pause()
            w.toggleOutline()
            resize(w.outlineDivider, to: 260) {
                check(w.outlineWidth == 260 && LayoutPreferences.outlineWidth == 205, "outline drag defers save")
                escape()
            }
            check(w.outlineWidth == 205 && LayoutPreferences.outlineWidth == 205, "Escape reverts outline")
            resize(w.outlineDivider, to: 260)
            resize(w.divider, to: w.divider.frame.midX + 2)
            check(w.splitRatio == 0.5, "native jitter keeps split")
            let target = w.leftInset + (w.background.bounds.width - w.leftInset) * 0.36
            resize(w.divider, to: target) {
                check(abs(w.splitRatio - 0.36) < 0.001 && LayoutPreferences.split == 0.5, "split drag defers save")
                escape()
            }
            check(w.splitRatio == 0.5 && LayoutPreferences.split == 0.5, "Escape reverts split")
            resize(w.divider, to: target)
            check(abs(w.splitRatio - 0.36) < 0.001 && w.outlineWidth == 260, "split and outline drag")
            w.setMode(3)
            check(
                !w.instantLeft.isHidden && !w.instantRight.isHidden && w.divider.isHidden,
                "instant document has two quiet margins")
            let startWidth = w.writer.textContainer!.containerSize.width
            resize(w.instantLeft, to: w.instantLeft.frame.midX + 40) {
                check(
                    w.instantWidth == 680 && LayoutPreferences.instantWidth == 0, "instant drag defers preference")
                escape()
            }
            check(
                w.instantWidth == 0 && w.writer.textContainer!.containerSize.width == startWidth,
                "Escape restores instant width")
            resize(w.instantRight, to: w.instantRight.frame.midX - 40)
            check(
                w.instantWidth == 680 && LayoutPreferences.instantWidth == 680
                    && abs(w.writer.textContainer!.containerSize.width - 680) <= 1 && p.readingWidth == 560,
                "instant margins adjust symmetrically and independently of preview")
            let step = NSMenuItem()
            step.tag = -32
            w.stepReadingWidth(step)
            check(
                w.instantWidth == 648 && w.writer.textContainer!.containerSize.width == 648,
                "instant width shortcut")
            w.toggleStatus()
            w.window?.toggleToolbarShown(nil)
            w.setMode(2)
            await pause()
            check(
                w.status.isHidden && w.syncButton.isHidden && w.window?.toolbar?.isVisible == false, "hidden chrome"
            )
            check(
                LayoutPreferences.mode == 2 && LayoutPreferences.showOutline && !LayoutPreferences.showToolbar
                    && !LayoutPreferences.showStatus, "layout saved")
            let second = MoyeDocument()
            second.makeWindowControllers()
            let next = second.workspace!
            check(
                next.mode == 2 && !next.sidebar.isHidden && !next.statusShown && next.preview.readingWidth == 560,
                "new window inherits settings")
            second.close()
            Prefs.set("toolbarMode", "quick")
            Prefs.set("bodyFont", "Songti SC")
            Prefs.set("codeFont", "Monaco")
            Prefs.set("theme", "paper")
            Prefs.set("inkCursor", false)
            Prefs.set("showIllustration", false)
            Prefs.set("size", 17)
            check(
                !Prefs.elegant && !LayoutPreferences.showToolbar && window.toolbar?.isVisible == false,
                "hidden toolbar and toolbar preference independent before relaunch")
            Prefs.defaults.synchronize()
        } else {
            // Hidden toolbars construct their controls lazily. Check the visible content
            // now, then the selected switch immediately after the toolbar is revealed.
            check(w.mode == 2 && !p.web.isHidden && w.scroll.isHidden, "preview mode after relaunch")
            check(w.status.isHidden && w.statusRule.isHidden && !w.statusShown, "status hidden after relaunch")
            check(w.window?.toolbar?.isVisible == false, "toolbar hidden after relaunch")
            check(!Prefs.inkCursor, "ink cursor opt-out persists across launches")
            check(
                !Prefs.showIllustration && !InkArt.visible && w.sidebar.illustrationHeight == 0,
                "hiding illustrations persists across launches")
            check(
                Prefs.spacing(for: .paper) == .compact && Prefs.spacing(for: .mono) == .open
                    && Prefs.spacing(for: .jade) == .automatic && Prefs.spacing(for: .ink) == .automatic,
                "line spacing is remembered separately for each theme")
            check(
                !Prefs.elegant && Prefs.theme == "paper" && Prefs.bodyFont == "Songti SC"
                    && Prefs.codeFont == "Monaco" && Prefs.size == 17,
                "theme, fonts, size and toolbar remembered after relaunch")
            check(
                w.writer.typography.body == "Songti SC" && w.writer.typography.code == "Monaco",
                "remembered fonts applied to writer after relaunch")
            check(
                !w.sidebar.isHidden && w.sidebar.frame.width == 260, "outline width and visibility after relaunch")
            check(try await measured() == 560, "reading width after relaunch")
            w.toggleTools()
            await pause()
            check(w.modeControl?.selectedIndex == 2, "toolbar shows restored mode")
            check(
                w.modeControl?.controlRepresentation == .expanded && w.caption?.centered == false,
                "quick toolbar shown after relaunch")
            for key in ["theme", "bodyFont", "codeFont", "toolbarMode", "size"] {
                Prefs.defaults.removeObject(forKey: key)
            }
            w.installToolbar()
            w.restyle()
            check(
                w.viewPicker?.tag == 2 && w.viewPicker?.isBordered == false && w.caption?.centered == true,
                "return to elegant mode")
            w.setMode(3)
            check(
                w.instantWidth == 648 && w.writer.textContainer!.containerSize.width == 648,
                "instant width after relaunch")
            w.window?.setContentSize(NSSize(width: 720, height: 450))
            await pause(120)
            check(
                w.writer.textContainer!.containerSize.width <= 410 && w.instantWidth == 648,
                "narrow instant mode preserves preferred width")
            w.window?.setContentSize(NSSize(width: 1260, height: 670))
            await pause(120)
            check(w.writer.textContainer!.containerSize.width == 648, "instant mode restores preferred width")
            w.toggleTools()
            w.setMode(1)
            await pause()
            check(
                abs(w.scroll.frame.width / (w.background.bounds.width - w.leftInset) - 0.36) < 0.002,
                "restored split ratio")
            w.window?.setContentSize(NSSize(width: 720, height: 450))
            await pause()
            check(w.scroll.frame.width >= 220 && p.web.frame.width >= 220, "minimum pane widths")
            check(
                LayoutPreferences.readingWidth == 560 && abs(LayoutPreferences.split - 0.36) < 0.001,
                "narrow window does not overwrite preferences")
            w.window?.setContentSize(NSSize(width: 1340, height: 700))
            await pause()
            check(try await measured() == 560, "widening restores custom measure")
            w.resetLayout()
            await pause()
            check(
                w.sidebar.isHidden && w.statusShown && w.window?.toolbar?.isVisible == true && w.mode == 1,
                "reset chrome")
            check(
                w.splitRatio == 0.5 && p.readingWidth == 0 && w.outlineWidth == 205 && w.instantWidth == 0,
                "reset widths")
            check(!Prefs.inkCursor, "layout reset preserves cursor choice")
            check(
                !Prefs.showIllustration && Prefs.spacing(for: .paper) == .compact,
                "layout reset leaves theme choices alone")
            Prefs.defaults.removeObject(forKey: "showIllustration")
            for theme in PageTheme.allCases { Prefs.defaults.removeObject(forKey: theme.lineKey) }
            Prefs.defaults.removeObject(forKey: "inkCursor")
            Prefs.defaults.synchronize()
        }
        check(try doc.file.encode() == bytes && w.writer.string == text, "layout leaves Markdown untouched")
        check(!doc.isDocumentEdited, "layout keeps document clean")
        doc.close()
    }
}

import AppKit
import PDFKit

extension Integration {
    /// Consecutive headings test the spacing without the help of blank paragraphs.
    static func verifyTitleHierarchy(_ dir: URL) async throws {
        let keys = ["theme", "mode", "size", "toolbarMode", "bodyFont", "viewMode", "mono"]
        let old = keys.map { ($0, Prefs.defaults.object(forKey: $0)!) }
        defer { for (k, v) in old { Prefs.set(k, v) } }
        Prefs.set("mode", "light")
        Prefs.set("theme", "mono")
        Prefs.set("size", 17)
        Prefs.set("mono", true)
        Prefs.set("bodyFont", "auto")
        Prefs.set("toolbarMode", "elegant")
        Prefs.defaults.set(1, forKey: "viewMode")
        let url = dir.appendingPathComponent("山川图志.md")
        let raw = """
            # 山川图志
            ## 山中四时
            ### 春日
            杏花开到半山，溪水刚刚漫过石阶。
            ### 夏至
            #### 林下听泉
            #### 荷塘观雨
            ### 秋分
            #### 白露
            #### 稻香
            #### 夜读 · Notes
            ### 冬雪
            #### 围炉
            ##### 烹茶
            ###### 水温与火候
            ## 附录
            ~~~sh
            ### 普通注释
            ~~~
            ## 长桥渡口
            ### 溪口的长亭
            长街尽头，渡口初晴。
            """
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        let win = w.window!
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        w.setMode(1)
        win.setContentSize(NSSize(width: 1273, height: 879))
        w.setOutlineWidth(205, save: false)
        w.setSplit(0.54, save: false)
        w.showOutline(true)
        let writer = w.writer
        let storage = writer.textStorage!
        let names = ["山川图志", "山中四时", "春日", "林下听泉", "烹茶", "水温与火候"]
        func at(_ title: String) -> Int { (writer.string as NSString).range(of: title).location }
        func color(_ name: String) -> NSColor? {
            storage.attribute(.foregroundColor, at: at(name), effectiveRange: nil) as? NSColor
        }
        func face(_ name: String) -> NSFont? {
            storage.attribute(.font, at: at(name), effectiveRange: nil) as? NSFont
        }
        func gap(_ name: String) -> CGFloat {
            let style = storage.attribute(.paragraphStyle, at: at(name), effectiveRange: nil) as? NSParagraphStyle
            return style?.paragraphSpacingBefore ?? 0
        }
        let caret = NSRange(location: at("白露"), length: 0)
        writer.setSelectedRange(caret)
        let proofs = ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil
        for look in PageTheme.allCases {
            Prefs.set("theme", look.rawValue)
            for mode in ["light", "dark"] {
                Prefs.set("mode", mode)
                await pause(180)
                let p = w.palette
                let key = look.rawValue + "-" + mode
                let expected = (1...6).map { p.headingInk($0) }
                check(
                    names.compactMap(color) == expected && names.allSatisfy { face($0)?.pointSize == 17 }
                        && gap(names[1]) > gap(names[2]) && gap(names[2]) > gap(names[3])
                        && gap("普通注释") == 0 && color("普通注释") == p.text,
                    "source ranks real headings and skips fenced comments \(key)")
                let styles =
                    try await w.preview.run(
                        """
                        return [1,2,3,4,5,6].map(n=>{
                          const style=getComputedStyle(document.querySelector('h'+n))
                          return [parseFloat(style.fontSize), Number(style.fontWeight),style.color]
                        })
                        """) as? [[Any]] ?? []
                let sizes = styles.compactMap { $0[0] as? Double }
                let weights = styles.compactMap { $0[1] as? Int }
                let colors = styles.compactMap { $0[2] as? String }
                check(
                    sizes.count == 6 && zip(sizes, sizes.dropFirst()).allSatisfy { $0 > $1 }
                        && weights.count == 6 && weights[1] > weights[2] && weights[2] > weights[3]
                        && colors.count == 6 && Set(colors[1...3]).count == 3,
                    "web H2 H3 H4 differ in size weight and tone \(key)")
                if mode == "light" {
                    let html = try await w.preview.export(title: "山川图志")
                    let data = try await Pagination().make(html)
                    let text = (PDFDocument(data: data)?.string ?? "").precomposedStringWithCompatibilityMapping
                        .filter { !$0.isWhitespace }
                    check(
                        ["长桥渡口", "溪口的长亭", "长街尽头"].allSatisfy { text.contains($0) }
                            && !html.contains("MoyePrint"),
                        "PDF headings and prose remain searchable without altering HTML \(key)")
                }
                if proofs { try await proof(w, to: dir.appendingPathComponent("levels-\(key).png")) }
                w.setMode(3)
                await pause(135)
                let liveSizes = names.compactMap { face($0)?.pointSize }
                check(
                    liveSizes.count == 6 && zip(liveSizes, liveSizes.dropFirst()).allSatisfy { $0 > $1 }
                        && names.compactMap(color) == expected && gap(names[1]) > gap(names[2])
                        && gap(names[2]) > gap(names[3])
                        && writer.selectedRange() == caret,
                    "live hierarchy matches reading colors and preserves caret \(key)")
                if proofs && mode == "light" {
                    try await proof(w, to: dir.appendingPathComponent("levels-live-\(look.rawValue).png"))
                }
                w.setMode(1)
            }
        }
        let range = NSRange(location: at("#### 白露"), length: 5)
        writer.replace(Change(range, ""))
        await pause(260)
        check(
            gap("白露") == 0 && color("白露") == w.palette.text && color("稻香") == w.palette.headingInk(4),
            "removing heading marks restores prose without changing the following heading")
        doc.undoManager?.undo()
        await pause(260)
        check(
            writer.string == raw && !doc.isDocumentEdited && color("白露") == w.palette.headingInk(4),
            "one undo restores both Markdown and the heading")
        let nextLine = at("### 夏至") + "### 夏至".utf16.count
        writer.setSelectedRange(NSRange(location: nextLine, length: 0))
        writer.insertText("\n新写的一段", replacementRange: writer.selectedRange())
        await pause(270)
        check(
            gap("新写的一段") == 0 && color("新写的一段") == w.palette.text
                && color("夏至") == w.palette.headingInk(3) && color("林下听泉") == w.palette.headingInk(4),
            "new text after a heading inherits regular paragraph typography")
        doc.undoManager?.undo()
        await pause(260)
        check(writer.string == raw && !doc.isDocumentEdited, "typing after a heading remains one undo step")
    }

    static func verifyDirectory(_ dir: URL) async throws {
        let keys = ["theme", "mode", "bodyFont", "toolbarMode", "size", "mono", "showIllustration", "viewMode"]
        let defaults = keys.map { ($0, Prefs.defaults.object(forKey: $0)!) }
        defer { for (k, v) in defaults { Prefs.set(k, v) } }
        Prefs.set("theme", "mono")
        Prefs.set("mode", "light")
        Prefs.set("size", 17)
        Prefs.set("toolbarMode", "elegant")
        Prefs.set("bodyFont", "auto")
        Prefs.set("showIllustration", true)
        Prefs.defaults.set(1, forKey: "viewMode")
        let url = dir.appendingPathComponent("山行手记.md")
        let raw = """
            ## 进山之前

            清早动身，沿着溪水往北走。过了石桥，便是入山的路。

            - 带上水壶、纸笔和一件薄衫
            - 把离线地图存好

            ## 溪谷

            ### 石桥

            桥下水浅，能看清石头上细细的青苔。

            ### 林间小径

            #### 听泉

            转过竹林，泉声忽然近了。

            #### 辨花

            > 一枝山茶，落在旧石阶上。

            ### 随行笔记

            ## 山腰

            ### 茶寮

            ### 松间

            #### 山雀

            #### 树影

            ## 山顶

            ### 远眺

            ### 随行笔记

            ## 下山

            ##### 暮色

            ## 归途
            """
        try Data(raw.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        guard let win = w.window else { throw CocoaError(.fileReadUnknown) }
        win.setContentSize(NSSize(width: 1273, height: 879))
        w.setOutlineWidth(205, save: false)
        w.setSplit(0.54, save: false)
        w.showOutline(true)
        w.setMode(1)
        w.writer.setSelectedRange(NSRange(location: (raw as NSString).range(of: "听泉").location, length: 0))
        await pause(310)
        func capture(_ name: String) async throws {
            guard ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil else { return }
            try await proof(w, to: dir.appendingPathComponent("outline-\(name).png"))
        }
        func cell(_ row: Int) -> OutlineCell? {
            w.toc.view(atColumn: 0, row: row, makeIfNecessary: true) as? OutlineCell
        }
        let levels = [0, 0, 1, 1, 2, 2, 1, 0, 1, 1, 2, 2, 0, 1, 1, 0, 1, 0]
        check(
            w.headings.count == levels.count && w.headings.indices.map(w.outline.depth(at:)) == levels
                && w.chapterMenu().items.map(\.indentationLevel) == levels,
            "outline follows real parents even when heading levels skip")
        check(
            w.sidebar.frame.minX == 0 && w.outlineSearch.isHidden && w.outlineTitle.isHidden
                && w.directoryBar?.window === win && w.outlineFind.superview === w.directoryBar
                && !w.foldAll.isHidden && w.toc.selectedRow == 4,
            "directory is flush to the edge with the current section marked")
        guard w.headings.count == levels.count else { throw CocoaError(.fileReadUnknown) }
        let cells = levels.indices.compactMap { cell($0) }
        check(
            cells.count == levels.count
                && zip(cells, cells.dropFirst()).allSatisfy { $0.guide.end == $1.guide.start }
                && cells.map(\.depth) == levels, "all curves join continuously across visible rows")
        check(
            w.viewPicker?.window === win && w.viewPicker?.action == #selector(Workspace.showViewChoices)
                && w.directoryBar?.toggle.action == #selector(Workspace.toggleOutline)
                && w.viewChoicesMenu().items.map(\.keyEquivalent) == ["1", "2", "3", "4"],
            "custom compact page controls expose all modes and shortcuts")
        var sheets = [String: NSBitmapImageRep]()
        for theme in PageTheme.allCases {
            Prefs.set("theme", theme.rawValue)
            for mode in ["light", "dark"] {
                Prefs.set("mode", mode)
                await pause(230)
                check(
                    w.toc.selectedRow == 4 && w.palette.theme == theme && w.palette.dark == (mode == "dark")
                        && cell(4)?.caption.stringValue == "听泉",
                    "\(theme.rawValue) \(mode) current outline row and palette survive restyling")
                try await capture(theme.rawValue + "-" + mode)
                if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
                    sheets[mode] = try proofDirectory(
                        w.sidebar, theme: theme, dark: mode == "dark", sheet: sheets[mode])
                }
            }
        }
        for (name, sheet) in sheets {
            try sheet.representation(using: .png, properties: [:])?.write(
                to: dir.appendingPathComponent("four-\(name).png"))
        }
        Prefs.set("mode", "light")
        Prefs.set("theme", "ink")
        w.setOutlineWidth(150, save: false)
        await pause(175)
        let narrow = levels.indices.compactMap { cell($0) }
        check(
            narrow.count == levels.count
                && narrow.allSatisfy {
                    $0.caption.frame.width >= 50
                        && ($0.arrow.isHidden || $0.caption.frame.maxX < $0.arrow.frame.minX)
                } && (w.directoryBar?.toggle.frame.maxX ?? .infinity) <= w.outlineFind.frame.minX
                && w.outlineFind.frame.maxX <= w.foldAll.frame.minX,
            "minimum width leaves readable text and separate controls")
        check(
            abs(w.toc.tableColumns[0].width - w.outlineScroll.contentSize.width) <= 0.5,
            "the title column uses the actual viewport width")
        try await capture("narrow")
        w.setOutlineWidth(205, save: false)
        guard let branch = cell(3) else { throw CocoaError(.fileReadUnknown) }
        let arrow = branch.arrow
        branch.setHovered(true)
        check(
            arrow.revealed && !arrow.isHidden && arrow.action == #selector(Workspace.toggleSection(_:))
                && !arrow.isBordered, "hover reveals a borderless action on the trailing edge")
        try await capture("hover")
        branch.setHovered(false)
        arrow.performClick(nil)
        await pause(100)
        check(
            w.toc.selectedRow == 3 && w.outline.isFolded(3) && cell(3)?.arrow.revealed == true
                && w.visibleHeadings.count == levels.count - 2, "folded parent stays marked and its toggle visible")
        try await capture("fold")
        w.outlineFind.performClick(nil)
        check(
            !w.outlineSearch.isHidden && w.outlineTitle.isHidden && w.foldAll.isHidden && w.outlineSearch.hasFocus,
            "one click replaces the heading with a focused search")
        w.outlineSearch.stringValue = "随行"
        w.outlineSearch.onChange?()
        await pause(115)
        let input = w.outlineSearch.input
        guard let editor = input.currentEditor() as? NSTextView else { throw CocoaError(.fileReadUnknown) }
        check(
            w.visibleHeadings == [6, 14] && w.toc.selectedRow == 0
                && cell(0)?.context.stringValue.hasPrefix("溪谷") == true
                && cell(1)?.context.stringValue.hasPrefix("山顶") == true,
            "identical search results have different section contexts")
        let handled = w.outlineSearch.control(
            input, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:)))
        check(
            handled && w.toc.selectedRow == 1 && w.outlineSearch.hasFocus,
            "previous result wraps without losing field focus")
        _ = w.outlineSearch.control(input, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
        check(w.toc.selectedRow == 0, "next result wraps")
        w.moveOutlineResult(1)
        try await capture("search")
        w.outlineSearch.onSubmit?(false)
        check(
            w.writer.selectedRange().location == w.lines.start(w.headings[14].line),
            "return navigates to the chosen duplicate")
        w.outlineFind.performClick(nil)
        check(
            w.outlineSearch.isHidden && w.outlineSearch.stringValue.isEmpty && w.outline.isFolded(3)
                && w.toc.selectedRow == 12, "back restores the folded tree at the chosen result")
        w.outlineSearch.focus()
        w.outlineSearch.onCancel?()
        check(
            w.outlineSearch.isHidden && win.firstResponder === w.writer,
            "escape leaves the empty search and focuses the page")
        w.toggleSections()
        win.setContentSize(NSSize(width: 1140, height: 663))
        w.setMode(2)
        await pause(250)
        w.jump(w.headings[3].line)
        await pause(260)
        check(
            w.preview.trackOutline && w.readingRows.lowerBound == 3 && w.readingRows.contains(4)
                && w.readingRows.count < w.headings.count && w.toc.selectedRow == 3,
            "preview marks the visible sections after a jump \(w.readingRows)")
        try await capture("reading")
        let first = w.readingRows
        for look in PageTheme.allCases {
            Prefs.set("theme", look.rawValue)
            await pause(170)
            w.jump(w.headings[3].line)
            await pause(160)
            if ProcessInfo.processInfo.environment["MOYE_PROOF"] != nil {
                try await capture("reading-" + look.rawValue)
            }
            check(
                w.readingRows.contains(3) && w.toc.selectedRow == 3,
                "preview guide follows current line in \(look.rawValue)")
        }
        _ = try await w.preview.run(
            """
            window.dispatchEvent(new Event('wheel'))
            scrollTo(0,document.documentElement.scrollHeight)
            window.dispatchEvent(new Event('scroll'))
            return true
            """)
        await pause(210)
        check(
            w.readingRows.lowerBound > first.lowerBound && w.readingRows.contains(levels.count - 1),
            "reading through the last section moves the range without resizing \(w.readingRows)")
        w.outlineSearch.focus()
        w.outlineSearch.stringValue = "随行"
        w.searchHeadings()
        check(w.readingRows.isEmpty, "visible section accents do not leak into search")
        w.closeOutlineSearch()
        check(!w.readingRows.isEmpty, "returning from search redraws the span")
        w.setMode(1)
        check(
            !w.preview.trackOutline && w.readingRows.isEmpty && w.readingLines == nil,
            "split view clears the old preview range before measuring the editor"
        )
        Prefs.set("showIllustration", false)
        await pause(140)
        check(!InkArt.visible && w.sidebar.illustrationHeight == 0, "minimal guide when illustrations are disabled")
        try await capture("plain")
        check(
            w.writer.string == raw && !doc.isDocumentEdited && !NSApp.isActive && win.alphaValue == 0
                && win.ignoresMouseEvents, "outline interactions neither edit the page nor activate the test window"
        )
    }
}

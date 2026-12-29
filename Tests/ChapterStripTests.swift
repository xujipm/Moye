import AppKit
import CoreAudio

extension Integration {
    /// No recording, playback, network, or microphone. Send short in-memory
    /// signals to precisely the same callback entry point as the private tap.
    private static func tone(_ meter: MusicSpectrum, band: Int, rate: Double, channels: Int = 1) {
        let step = 2 * Double.pi * 52 * pow(12000.0 / 52.0, Double(band) / 23) / rate
        var samples = [Float](repeating: 0, count: 191 * channels)
        for k in 0..<Int(rate * 0.10 / 191) {
            for i in 0..<191 {
                samples[i * channels] = Float(0.2 * sin(step * Double(k * 191 + i)))
            }
            samples.withUnsafeMutableBytes {
                meter.process(
                    AudioBuffer(
                        mNumberChannels: UInt32(channels),
                        mDataByteSize: UInt32($0.count), mData: $0.baseAddress))
            }
        }
    }

    private static func verifyMusicAnalysis() {
        for (band, rate) in [(0, 44100.0), (7, 48000.0), (15, 48000.0), (23, 96000.0)] {
            let meter = MusicSpectrum(rate: rate)
            tone(meter, band: band, rate: rate, channels: band == 7 ? 2 : 1)
            let peak = meter.take()
            let strongest = (0..<MusicSpectrum.count).max { peak[$0] < peak[$1] }
            check(
                peak[band].isFinite && peak[band] > 0.006 && strongest == band,
                "the \(rate) Hz filter bank isolates band \(band) across partial callbacks")
            var curve = MusicSpectrum.Envelope()
            curve.advance(power: peak, seconds: 0.033)
            let initial = curve.levels[band]
            let quiet = meter.take()
            curve.advance(power: quiet, seconds: 0.033)
            let fading = curve.levels[band]
            for _ in 0..<40 { curve.advance(power: quiet, seconds: 0.033) }
            check(
                initial > 0.30 && initial <= 1 && quiet == .zero && fading < initial && fading > 0
                    && curve.levels == .zero && !curve.advance(power: quiet, seconds: 0.1),
                "attack and release settle to still ink without new samples")
        }
        var curve = MusicSpectrum.Envelope()
        var soft = MusicSpectrum.Levels.zero
        soft[8] = 0.00001
        curve.advance(power: soft, seconds: 0.04)
        let peak = curve.levels[8]
        for _ in 0..<35 { curve.advance(power: soft, seconds: 0.04) }
        let sustained = curve.levels[8]
        curve.advance(power: .zero, seconds: 0.08)
        check(
            peak > 0.75 && sustained < 0.85 && curve.levels[8] < sustained * 0.6,
            "a quiet attack remains distinct from a sustained note and a rest")
        let meter = MusicSpectrum(rate: 48000)
        var invalid = [Float](repeating: .nan, count: 1024)
        invalid[0] = .infinity
        invalid[1] = -.infinity
        invalid.withUnsafeMutableBytes {
            meter.process(AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil))
            meter.process(AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32($0.count), mData: $0.baseAddress))
        }
        check(meter.take() == .zero, "malformed and silent samples never light the marks")
    }

    private static func verifyStripSizes(_ w: Workspace) async {
        let strip = w.chapterStrip
        let all = w.headings
        w.jump(0)
        await pause(130)
        Prefs.set("musicFollowing", true)
        let sound = MusicSpectrum.Levels(repeating: 1)
        for count in [1, 2, 3, 7, 8, 12, 15] {
            w.updateHeadings(Array(all.prefix(count)))
            await pause(65)
            strip.setSpectrum(.zero)
            let still = strip.marks()
            check(
                still.count == count && strip.overtones().isEmpty
                    && still.enumerated().allSatisfy { strip.row(at: $0.element.rect.midY) == $0.offset },
                "\(count) headings give exactly \(count) real destinations")
            if MusicPulse.enabled {
                strip.setSpectrum(sound)
                let full = strip.marks()
                let echoes = strip.overtones()
                check(
                    full.count == count
                        && zip(full, still).allSatisfy {
                            $0.rect.width >= $1.rect.width + 7 && $0.rect.midY == $1.rect.midY
                                && strip.bounds.contains($0.rect)
                        } && echoes.isEmpty == (count > 7) && echoes.allSatisfy { strip.bounds.contains($0) },
                    "music expands without inventing a heading or moving a target (\(count))")
            }
            let i = count / 2
            strip.arrive(at: i)
            await pause(150)
            let shown = strip.panel?.visibleRows.map(\.tag)
            let expected = Array(max(0, i - 2)...min(count - 1, i + 2))
            check(
                shown == expected && strip.panel?.focus == i
                    && strip.panel.map {
                        w.background.bounds.contains($0.bubble)
                            && $0.bubble.minX >= strip.frame.minX + strip.marks()[i].rect.maxX + 3
                    } == true, "a short outline contains only real neighbours with breathing room (\(count))")
            strip.setSpectrum(.zero)
            strip.endHover()
        }
        w.updateHeadings(all)
        await pause(105)
        strip.setSpectrum(sound)
        let loud = strip.marks()
        let seen = strip.titlesOnPage
        check(
            !seen.isEmpty && loud.contains(where: { !$0.onPage })
                && loud.filter { !$0.onPage }.allSatisfy { $0.intensity < 0.5 }
                && loud.filter(\.onPage).allSatisfy { $0.intensity > 0.75 },
            "the loudest offscreen strokes remain lighter than the visible group")
        strip.setSpectrum(.zero)
        Prefs.set("musicFollowing", false)
    }

    // Scroll real clip views without moving the insertion point. A jump or
    // changing the selection here would mask a stale scroll position.
    private static func verifyPageFollowing(_ w: Workspace) async throws {
        let strip = w.chapterStrip
        let win = w.window!
        win.setContentSize(NSSize(width: 960, height: 550))
        func scrollText(_ index: Int) async {
            let y = w.writer.verticalOffset(for: w.lines.start(w.headings[index].line))
            let limit = w.writer.bounds.height - w.scroll.contentSize.height
            let top = min(limit, y + w.writer.textContainerOrigin.y)
            w.scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
            w.scroll.reflectScrolledClipView(w.scroll.contentView)
            await pause(105)
        }
        func visible(_ row: Int) -> Bool {
            let frame = w.toc.rect(ofRow: row)
            return frame.minY >= w.toc.visibleRect.minY && frame.maxY <= w.toc.visibleRect.maxY
        }
        func scrollPreview(_ ratio: Double) async throws {
            _ = try await w.preview.run("window.moyeSeek(\(ratio));return true")
            await pause(150)
        }
        for mode in [0, 3, 1] {
            w.setMode(mode)
            w.showOutline(true)
            w.jump(w.headings[7].line)
            await pause(200)
            let original = w.writer.selectedRange()
            for index in [68, 6] {
                await scrollText(index)
                check(
                    strip.isHidden && strip.marks().isEmpty && w.toc.selectedRow == index
                        && visible(index) && w.readingRows.contains(index) && visible(w.readingRows.upperBound - 1)
                        && w.chapter.current == index
                        && w.writer.selectedRange() == original,
                    "the pinned outline follows scroll to \(index) in mode \(mode), row \(w.toc.selectedRow), "
                        + "span \(w.readingRows)")
            }
            w.showOutline(false)
            await scrollText(70)
            let down = strip.startIndex
            check(
                down > 0 && strip.current == 70 && strip.titlesOnPage.contains(70)
                    && strip.marks().contains { $0.current && $0.onPage },
                "the collapsed index follows the page down in mode \(mode)")
            strip.arrive(at: 4)
            await pause(165)
            let peek = strip.panel
            await scrollText(6)
            check(
                peek != nil && strip.panel === peek && peek?.focus == strip.startIndex + 4,
                "an open hover follows the page under a stationary pointer")
            strip.endHover()
            check(
                strip.startIndex < down && strip.current == 6 && strip.titlesOnPage.contains(7)
                    && w.writer.selectedRange() == original,
                "the index follows upward even with the caret still visible in mode \(mode)")
            let next = w.lines.start(w.headings[7].line + 2)
            w.writer.setSelectedRange(NSRange(location: next, length: 0))
            await pause(65)
            check(w.chapter.current == 7 && strip.readingLine == nil, "selection takes over again in mode \(mode)")
        }

        w.showOutline(true)
        await pause(140)
        let caret = w.writer.selectedRange()
        let left = w.scroll.contentView.bounds.origin
        try await scrollPreview(1)
        check(
            w.toc.selectedRow == 100 && visible(100) && w.readingRows.contains(100)
                && w.scroll.contentView.bounds.origin == left && w.writer.selectedRange() == caret,
            "the right pane drives the outline independently with sync off")
        try await scrollPreview(0)
        check(w.toc.selectedRow == 0 && visible(0), "the split preview returns the outline to the beginning")
        await scrollText(47)
        check(w.toc.selectedRow == 47 && visible(47), "scrolling the left pane takes control back")
        w.outline.toggle(45)
        w.reloadOutline()
        await scrollText(48)
        check(w.toc.selectedRow == 45 && w.outline.isFolded(45), "a folded parent represents the current section")
        w.outline.toggle(45)
        w.reloadOutline()
        w.outlineSearch.focus()
        w.outlineSearch.stringValue = "拾音"
        w.searchHeadings()
        w.moveOutlineResult(1)
        let result = w.toc.selectedRow
        await scrollText(81)
        check(
            w.toc.selectedRow == result && w.readingRows.isEmpty && w.outlineSearch.hasFocus,
            "scrolling the document leaves the search result alone")
        w.closeOutlineSearch()
        check(w.toc.selectedRow == 81 && visible(81), "leaving search shows the latest reading position")
        w.showOutline(false)
        await pause(160)
        try await scrollPreview(0.8)
        let down = strip.startIndex
        let previous = w.chapter.current ?? 0
        try await scrollPreview(0.2)
        check(
            previous > 65 && (w.chapter.current ?? 100) < 35 && strip.startIndex < down
                && strip.marks().contains(where: \.onPage) && w.writer.selectedRange() == caret,
            "the collapsed index follows the right pane in both directions")
        w.showOutline(true)
        await pause(220)
        check(
            w.toc.selectedRow == w.chapter.current && (w.chapter.current ?? 100) < 35 && visible(w.toc.selectedRow),
            "opening the directory keeps the preview's position, even when the editor rewraps")
        Prefs.set("sync", true)
        await pause(260)
        await scrollText(13)
        try await scrollPreview(0.76)
        let anchor = w.toc.selectedRow
        let measured = try await w.preview.run(
            """
            return [...document.querySelectorAll('article :is(h1,h2,h3,h4,h5,h6)[data-line]')]
              .flatMap((el,i) => {
                const r = el.getBoundingClientRect()
                return r.top < innerHeight-4 && r.bottom > 4 ? [i] : []
              })
            """) as? [Int] ?? []
        await pause(190)
        check(
            anchor > 60 && w.toc.selectedRow == anchor && visible(anchor) && !measured.isEmpty
                && Array(strip.titlesOnPage) == measured && w.writer.selectedRange() == caret,
            "the mirrored editor scroll cannot overwrite the preview's visible headings")
        await scrollText(11)
        await pause(150)
        check(
            w.toc.selectedRow == 11 && visible(11) && strip.titlesOnPage.contains(11),
            "a mirrored preview scroll cannot overwrite the editor's visible headings")
        Prefs.set("sync", false)
        w.setMode(2)
        w.showOutline(true)
        await pause(220)
        try await scrollPreview(1)
        check(
            w.toc.selectedRow == 100 && visible(100) && strip.isHidden && strip.marks().isEmpty,
            "preview-only reaches the final pinned heading")
        try await scrollPreview(0)
        check(w.toc.selectedRow == 0 && visible(0), "preview-only scrolls the pinned outline back up")
        w.showOutline(false)
        await pause(135)
    }

    private static func verifyOutlineReflow(_ dir: URL) async throws {
        LayoutPreferences.reset()
        Prefs.set("sync", false)
        Prefs.set("hoverOutline", true)
        Prefs.set("rememberReading", false)
        Prefs.defaults.set(1, forKey: "viewMode")
        let url = dir.appendingPathComponent("听雨札记.md")
        let paragraphs = String(repeating: "雨后出门，溪流绕过石桥，阳光落进茶园。\n\n", count: 6)
        let text = "# 听雨札记\n\n" + (1...180).map { "## 石阶 \($0)\n\n" + paragraphs }.joined()
        try text.write(to: url, atomically: true, encoding: .utf8)
        let (doc, w) = try await openFixture(url)
        defer { doc.close() }
        let win = w.window!
        win.setContentSize(NSSize(width: 1040, height: 968))
        w.showOutline(true)
        for _ in 0..<100 where w.headings.count != 181 || w.needsPreview || w.preview.rendering { await pause(50) }
        await pause(260)
        guard w.lines.usesViewport, w.headings.count == 181 else {
            check(false, "long split document ready for outline reflow")
            return
        }
        let caret = w.writer.selectedRange()
        let y = w.writer.verticalOffset(for: w.lines.start(w.headings[140].line)) + w.writer.textContainerOrigin.y
        w.scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        w.scroll.reflectScrolledClipView(w.scroll.contentView)
        await pause(165)
        func readable(_ index: Int) -> Bool {
            guard w.toc.selectedRow == index, index >= 0 else { return false }
            let row = w.toc.rect(ofRow: index)
            return row.minY >= w.toc.visibleRect.minY && row.maxY <= w.toc.visibleRect.maxY
        }
        for _ in 0..<3 {
            w.showOutline(false)
            await pause(105)
            w.showOutline(true)
            await pause(130)
        }
        check(readable(140), "opening and closing the outline does not drift up a line on each reflow")
        win.setContentSize(NSSize(width: 840, height: 403))
        await pause(230)
        check(readable(140), "shrinking the window reveals the unchanged selected row")
        w.showOutline(false)
        await pause(140)
        _ = try await w.preview.run("window.moyeSeek(0.28);return true")
        await pause(180)
        let right = w.chapterStrip.current ?? -1
        w.showOutline(true)
        await pause(230)
        check(
            (40...60).contains(right) && readable(w.toc.selectedRow) && abs(w.toc.selectedRow - right) <= 1,
            "lazy editor layout cannot steal the active chapter from the independently scrolled preview")
        check(w.writer.selectedRange() == caret && !doc.isDocumentEdited, "outline reflow preserves the insertion point")
    }

    private static func verifyLongOutline(_ dir: URL) async throws {
        Prefs.defaults.set(0, forKey: "viewMode")
        let url = dir.appendingPathComponent("山中听澜.md")
        var text = "# 山中听澜\n\n循溪行至林间，闻松声。\n\n"
        for i in 1...2400 {
            text += (i % 5 == 0 ? "## " : "### ") + "松下听泉 · \(i)\n\n"
            text += i % 2 == 0 ? "驻足听了一会儿，溪水随着山势回转，声音忽远忽近。\n\n" : "茶烟淡去，松针间落下几滴水。\n\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        w.window?.setContentSize(NSSize(width: 1080, height: 720))
        w.showOutline(false)
        w.setMode(0)
        for _ in 0..<120 where w.headings.count != 2401 || w.preview.rendering || w.needsPreview { await pause(60) }
        await pause(250)
        let strip = w.chapterStrip
        guard w.headings.count == 2401, w.lines.usesViewport, strip.canOpen else {
            check(false, "long manuscript ready for viewport layout")
            return
        }
        w.jump(w.headings[1199].line)
        await pause(240)
        check(
            strip.titlesOnPage.contains(1199) && strip.startIndex > 0
                && strip.marks().count == ChapterStrip.capacity(w.scroll.frame.height),
            "a long manuscript shows a bounded slice around the actual reading position")
        w.scroll.contentView.scroll(to: .zero)
        w.scroll.reflectScrolledClipView(w.scroll.contentView)
        await pause(180)
        check(
            w.writer.activeLineBand == nil && strip.current == 0 && w.writer.selectedRange().location > 0,
            "painting the current line skips the distant caret in a long document")
        // A correct insertion point alone is insufficient. Non-contiguous layout
        // can leave the last glyph below the initially estimated document height.
        let line = w.headings[2400].line
        w.jump(line)
        await pause(240)
        let y = w.writer.verticalOffset(for: w.lines.start(line)) + w.writer.textContainerOrigin.y
        let view = w.writer.visibleRect
        let marks = strip.marks()
        check(
            view.minY <= y && y < view.maxY && strip.titlesOnPage.contains(2400)
                && strip.startIndex + marks.count == 2401 && marks.last?.onPage == true,
            "the last heading and its dark dash are both visible after a long jump")
        check(!doc.isDocumentEdited && w.writer.string == text, "distant jumps preserve all 2401 headings")
    }

    private static func verifyHoverPaper(_ peek: ChapterPeek, in w: Workspace) {
        for dark in [false, true] {
            let opacity = ChapterPeek.paperOpacity(dark: dark, reduceTransparency: false, increaseContrast: false)
            check(
                (0.65...0.94).contains(opacity)
                    && ChapterPeek.paperOpacity(dark: dark, reduceTransparency: true, increaseContrast: false) == 1
                    && ChapterPeek.paperOpacity(dark: dark, reduceTransparency: false, increaseContrast: true) == 1,
                "hover paper is translucent unless the display requires an opaque card (dark: \(dark))")
        }
        if let bitmap = peek.bitmapImageRepForCachingDisplay(in: peek.bounds) {
            peek.cacheDisplay(in: peek.bounds, to: bitmap)
            let x = peek.bubble.minX - peek.frame.minX + 5
            let pixel = Int(x * CGFloat(bitmap.pixelsWide) / peek.bounds.width)
            let alpha = bitmap.colorAt(x: pixel, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0
            let expected = ChapterPeek.paperOpacity(
                dark: w.palette.dark,
                reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
            check(
                abs(alpha - expected) < 0.01 && peek.alphaValue == 1 && peek.title.tint.alphaComponent == 1
                    && peek.bookmark.alphaValue == 1,
                "only the paper is translucent, preserving the title and bookmark (alpha \(alpha))")
        } else {
            check(false, "hover card renders into a bitmap")
        }
        let targets = (peek.visibleRows as [InkButton]) + [peek.bookmark]
        let shadow = NSPoint(x: peek.bubble.minX - 3, y: peek.bubble.midY)
        check(
            targets.allSatisfy { button in
                let box = button.convert(button.bounds, to: peek.superview)
                return peek.hitTest(NSPoint(x: box.midX, y: box.midY)) === button
            } && peek.hitTest(shadow) == nil,
            "the paper leaves the title and bookmark clickable and passes through shadow clicks")
    }

    static func verifyChapterStrip(_ dir: URL) async throws {
        verifyMusicAnalysis()
        let keys =
            LayoutPreferences.keys + [
                ChapterBookmarks.storage, "hoverOutline", "musicFollowing", "sync", "rememberReading",
            ]
        let old = keys.map { ($0, Prefs.defaults.object(forKey: $0)) }
        defer { for (key, value) in old { Prefs.defaults.set(value, forKey: key) } }
        Prefs.defaults.removeObject(forKey: ChapterBookmarks.storage)
        LayoutPreferences.reset()
        for key in ["hoverOutline", "musicFollowing"] { Prefs.defaults.removeObject(forKey: key) }
        check(Prefs.hoverOutline && !Prefs.musicFollowing, "a fresh install offers navigation without audio")
        Prefs.set("sync", false)
        Prefs.set("rememberReading", false)
        let url = dir.appendingPathComponent("山中回声.md")
        var text = "# 山中回声\n\n"
        for i in 1...100 {
            text += (i % 4 == 1 ? "## " : "### ") + (i == 35 || i == 74 ? "同一片天空" : "拾音 \(i)")
            text += "\n\n往山里走，路上经过一棵很老的松树。\n\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
        }
        let win = w.window!
        let strip = w.chapterStrip
        win.setContentSize(NSSize(width: 1030, height: 660))
        w.showOutline(false)
        w.setMode(1)
        win.makeFirstResponder(w.writer)
        await pause(250)
        guard w.headings.count == 101 else {
            check(false, "fixture headings")
            return
        }
        w.jump(w.headings[74].line)
        await pause(160)
        let original = w.writer.selectedRange()
        let frame = w.scroll.frame
        let web = w.preview.web.frame
        let offset = w.scroll.contentView.bounds.origin
        let focused = win.firstResponder
        let marks = strip.marks()
        check(
            strip.canOpen && !strip.isHidden && marks.count == ChapterStrip.capacity(frame.height)
                && marks.count > 24
                && marks.filter(\.current).count == 1
                && marks.allSatisfy { strip.bounds.contains($0.rect) }
                && strip.frame.maxX < w.writer.textContainerInset.width,
            "a taller gutter shows more headings without encroaching on the text")
        let visible = marks.indices.filter { marks[$0].onPage }.map { strip.startIndex + $0 }
        check(
            visible.contains(74) && visible.count >= 2 && visible == Array(strip.titlesOnPage)
                && marks.filter(\.onPage).allSatisfy { $0.intensity > 0.75 }
                && marks.filter { !$0.onPage }.allSatisfy { $0.intensity < 0.5 },
            "all on-screen headings are dark, even away from the caret")
        strip.arrive(at: 3)
        strip.leaveStrip()
        await pause(190)
        check(strip.panel == nil, "sweeping past the gutter does not open a title")
        let row = 74 - strip.startIndex
        strip.arrive(at: row)
        await pause(190)
        guard let peek = strip.panel else {
            check(false, "hover reveals chapter context")
            return
        }
        let context = peek.visibleRows
        verifyHoverPaper(peek, in: w)
        check(
            peek.index == 74 && peek.title.title == w.headings[74].title
                && context.map(\.tag) == Array(72...76) && peek.bookmark.toolTip == "添加书签",
            "a central dash shows two titles on each side and one bookmark")
        guard context.count == 5 else { return }
        let sizes = context.map { $0.font?.pointSize ?? 0 }
        let colors = context.map { $0.tint.alphaComponent }
        check(
            sizes[0] == sizes[4] && sizes[1] == sizes[3] && sizes[0] < sizes[1] && sizes[1] < sizes[2]
                && colors[0] < colors[1] && colors[1] < colors[2]
                && Set(context.map { $0.frame.minX }).count == 1,
            "context titles align left and lose size and ink symmetrically")
        let frames = context.map(\.frame)
        peek.enter(context[1])
        check(
            peek.focus == 73 && peek.bookmark.frame.midY == context[1].frame.midY
                && context[1].font?.pointSize == sizes[2] && context.map(\.frame) == frames,
            "hover inside the card changes emphasis without moving a single target")
        strip.arrive(at: row)
        check(peek.focus == 74, "returning to the same dash restores emphasis immediately")
        let selected = strip.marks()
        let center = strip.convert(selected[row].rect, to: w.background).midY
        check(
            abs(center - peek.title.convert(peek.title.bounds, to: w.background).midY) < 1
                && selected.filter(\.focused).count == 1
                && selected[row].rect.width > selected[row + 1].rect.width,
            "the elongated hovered dash and the title share a center line")
        strip.arrive(at: row - 1)
        check(
            peek === strip.panel && peek.index == 73 && peek.title.title == w.headings[73].title
                && abs(peek.frame.midY - center - 10) < 1, "moving up a dash reuses the context card")
        strip.arrive(at: row)
        check(
            win.firstResponder === focused && w.writer.selectedRange() == original
                && w.scroll.frame == frame && w.preview.web.frame == web
                && w.scroll.contentView.bounds.origin == offset
                && !LayoutPreferences.showOutline, "hover preserves focus, selection, layout and scroll position")
        strip.overTitle(true)
        strip.leaveStrip()
        await pause(210)
        check(strip.panel === peek, "crossing to the label keeps it visible in either tracking event order")
        _ = peek.bookmark.sendAction(peek.bookmark.action, to: peek.bookmark.target)
        check(
            strip.isSaved(74) && !strip.isSaved(35) && peek.bookmark.toolTip == "移除书签"
                && w.writer.selectedRange() == original && !LayoutPreferences.showOutline,
            "bookmarking a duplicate title does not move the caret or open the sidebar")
        var stored = ChapterBookmarks()
        stored.load(w.readingKey)
        let prefs = Prefs.defaults.dictionary(forKey: ChapterBookmarks.storage)
        check(
            stored.contains(74, in: w) && !stored.contains(35, in: w)
                && prefs?.count == 1 && !String(describing: prefs).contains("同一片天空")
                && !String(describing: prefs).contains(url.path),
            "a bookmark survives reopening without storing text or paths")
        _ = peek.bookmark.sendAction(peek.bookmark.action, to: peek.bookmark.target)
        check(
            !strip.isSaved(74) && Prefs.defaults.object(forKey: ChapterBookmarks.storage) == nil,
            "removing the final bookmark cleans the stored data")
        strip.overTitle(false)
        await pause(240)
        check(strip.panel == nil && peek.superview == nil && w.sidebar.isHidden, "leaving the title removes it")
        strip.arrive(at: 3)
        await pause(175)
        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: win.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        win.sendEvent(escape)
        check(
            strip.panel == nil && w.writer.selectedRange() == original && w.sidebar.isHidden,
            "Escape closes only the temporary title")
        strip.leaveStrip()
        w.scroll.contentView.scroll(to: .zero)
        w.scroll.reflectScrolledClipView(w.scroll.contentView)
        await pause(180)
        check(
            strip.current == 0 && w.chapter.current == 0 && w.writer.selectedRange() == original,
            "scrolling away from the insertion point follows the visible chapter without changing the caret")
        strip.arrive(at: 0)
        await pause(175)
        check(
            strip.panel?.index == 0 && strip.panel?.visibleRows.map(\.tag) == [0, 1, 2],
            "the beginning has no duplicate or blank neighbours")
        let outside = NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 800, y: 300), modifierFlags: [],
            timestamp: 2, windowNumber: win.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!
        check(!strip.handle(outside) && strip.panel == nil, "outside clicks dismiss and still reach the editor")
        strip.leaveStrip()
        strip.arrive(at: 5)
        await pause(175)
        check(
            strip.shift(by: 30) && strip.panel?.index == 35,
            "wheel scrolling reaches headings outside the initial slice")
        let prior = strip.panel
        if let label = prior?.title { _ = label.sendAction(label.action, to: label.target) }
        await pause(115)
        check(
            strip.panel === prior && w.chapter.current == 35 && w.headings[35].title == w.headings[74].title
                && w.writer.selectedRange().location == w.lines.start(w.headings[35].line)
                && w.sidebar.isHidden && !LayoutPreferences.showOutline,
            "identical heading names jump to distinct lines without pinning the sidebar")
        strip.arrive(at: 6)
        check(
            strip.panel?.index == 36 && strip.panel === prior && strip.startIndex == 30,
            "the next dash responds after clicking without a mouse exit or remapped slice")
        if let other = strip.panel?.visibleRows.first(where: { $0.tag == 37 }) {
            strip.panel?.enter(other)
            _ = other.sendAction(other.action, to: other.target)
            check(
                w.chapter.current == 37 && strip.panel?.focus == 37 && !LayoutPreferences.showOutline,
                "a neighbouring title can navigate directly without rebuilding the card")
        } else {
            check(false, "missing neighbouring link")
        }
        strip.arrive(at: 7)
        _ = strip.shift(by: 2000)
        strip.arrive(at: strip.marks().count - 1)
        check(
            strip.panel?.index == 100 && strip.panel?.visibleRows.map(\.tag) == [98, 99, 100],
            "scrolling the rail reaches the last real heading without phantom rows")
        strip.leaveStrip()
        await pause(215)
        w.toggleOutline()
        check(
            !w.sidebar.isHidden && strip.panel == nil && LayoutPreferences.showOutline && strip.isHidden,
            "the regular outline toggle still restores the permanent outline")
        let settings = AppearanceSettings()
        defer { settings.close() }
        settings.sync()
        check(
            settings.hoverOutline.state == .on && settings.music.state == .off
                && settings.music.isEnabled == (MusicPulse.supported && InkMotion.permitted),
            "settings separate the music permission from the hover preference")
        settings.music.state = .on
        _ = settings.music.sendAction(settings.music.action, to: settings.music.target)
        if MusicPulse.enabled {
            check(
                strip.isHidden && strip.marks().isEmpty && !strip.canOpen && !strip.accessibilityPerformPress(),
                "the pinned outline suppresses both the music index and its hover panel")
            let point = NSPoint(x: w.outlineDivider.frame.midX, y: w.outlineDivider.frame.midY)
            check(
                strip.hitTest(point) == nil && w.background.hitTest(point) === w.outlineDivider,
                "the hidden index preserves the full outline divider drag area")
            // All real test windows are offscreen. Model only the exposure
            // check and keep the actual inactive app and document callbacks.
            let source = MusicCapture()
            let pulse = MusicPulse(capture: source)
            pulse.refresh(isExposed: { $0 === win })
            check(pulse.state == .stopped && Prefs.musicFollowing, "pinned outlines do not start a listener")
            w.showOutline(false)
            Prefs.set("hoverOutline", false)
            await pause(100)
            let rest = strip.marks().map { $0.rect.width }
            guard rest.count == MusicSpectrum.count else {
                check(false, "the collapsed margin restores every music band")
                return
            }
            check(
                win.alphaValue == 0 && MusicPulse.shared.state == .stopped,
                "a transparent test window never starts the app's shared listener")
            pulse.refresh(isExposed: { $0 === win })
            await pause(85)
            w.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: win))
            pulse.refresh(isExposed: { $0 === win })
            tone(source.fixture, band: 12, rate: 48000)
            await pause(75)
            let playing = strip.marks().map { $0.rect.width }
            let listening = await source.isListening
            check(
                !NSApp.isActive && listening && pulse.state == .listening && playing[12] > rest[12] + 5
                    && playing[12] > playing[2],
                "a non-key manuscript remains responsive while another application is active")
            pulse.refresh(isExposed: { _ in false })
            let cleared = strip.marks().map { $0.rect.width }
            check(
                pulse.state == .stopped && strip.levels == .zero && cleared == rest,
                "covering the last document clears every frequency band \(pulse.state), rest \(rest == cleared)")
            pulse.refresh(isExposed: { $0 === win })
            await pause(80)
            check(pulse.state == .listening, "uncovering a document does not need a focus change")
            w.showOutline(true)
            pulse.refresh(isExposed: { $0 === win })
            check(
                pulse.state == .stopped && strip.levels == .zero && strip.isHidden && Prefs.musicFollowing,
                "pinning the outline silences the index without losing the preference")
            w.showOutline(false)
            pulse.refresh(isExposed: { $0 === win })
            await pause(85)
            check(pulse.state == .listening, "collapsing the outline restores the listener")
            pulse.refresh(excluding: w, isExposed: { $0 === win })
            check(pulse.state == .stopped, "closing the last visible document ends the session")
            pulse.refresh(isExposed: { $0 === win })
            pulse.stop()
            await pause(95)
            let stillListening = await source.isListening
            check(
                pulse.state == .stopped && !stillListening,
                "a cancelled start releases its own listener and stays stopped")
            Prefs.set("hoverOutline", true)
            w.showOutline(true)
        }
        w.toggleOutline()
        settings.hoverOutline.state = .off
        _ = settings.hoverOutline.sendAction(settings.hoverOutline.action, to: settings.hoverOutline.target)
        check(
            !Prefs.hoverOutline && !strip.canOpen && strip.isHidden == !MusicPulse.enabled,
            "the index can respond to music with hover independently disabled")
        settings.music.state = .off
        _ = settings.music.sendAction(settings.music.action, to: settings.music.target)
        check(
            strip.isHidden && !Prefs.musicFollowing && !strip.canOpen && MusicPulse.shared.state == .stopped,
            "turning off both settings removes the gutter affordance")
        Prefs.set("hoverOutline", true)
        win.setContentSize(NSSize(width: 720, height: 400))
        w.instantWidth = -1
        for mode in [0, 1, 2, 3] {
            w.setMode(mode)
            await pause(380)
            strip.arrive(at: 3 + mode)
            await pause(160)
            strip.shift(by: -1000)
            let position = NSPoint(x: strip.frame.minX + 3, y: strip.frame.midY)
            let valid = strip.panel.map {
                w.background.bounds.contains($0.bubble) && $0.index == 3 + mode && $0.visibleRows.count == 5
            }
            check(
                valid == true && strip.hitTest(position) === strip
                    && strip.frame.intersects(strip.panel?.bubble ?? .zero),
                "compact \(LayoutPreferences.modes[mode]) keeps the title on paper and joined to its trigger")
            let spot = strip.convert(NSPoint(x: 15, y: strip.marks()[3 + mode].rect.midY), to: nil)
            func mouse(_ type: NSEvent.EventType, dx: CGFloat = 0) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: spot.x + dx, y: spot.y),
                    modifierFlags: [], timestamp: 3, windowNumber: win.windowNumber, context: nil,
                    eventNumber: 3, clickCount: 1, pressure: 1)!
            }
            if mode == 2 || mode == 3 {
                let before = w.writer.selectedRange()
                let passed = !strip.handle(mouse(.leftMouseDown)) && !strip.handle(mouse(.leftMouseDragged, dx: 10))
                check(
                    passed && strip.panel == nil && w.writer.selectedRange() == before,
                    "a reading-width drag never follows the hovered link")
                strip.leaveStrip()
                strip.arrive(at: 3 + mode)
                await pause(170)
                strip.shift(by: -1000)
                _ = strip.handle(mouse(.leftMouseDown))
                _ = strip.handle(mouse(.leftMouseUp))
            } else {
                strip.mouseDown(with: mouse(.leftMouseDown))
            }
            check(
                w.chapter.current == 3 + mode && strip.panel != nil && w.sidebar.isHidden && w.mode == mode,
                "chapter jump retains view mode \(mode) and the collapsed layout")
            let next = 4 + mode
            let p = strip.convert(NSPoint(x: strip.bounds.maxX - 3, y: strip.marks()[next].rect.midY), to: nil)
            let movement = NSEvent.mouseEvent(
                with: .mouseMoved, location: p, modifierFlags: [], timestamp: 4,
                windowNumber: win.windowNumber, context: nil, eventNumber: 4, clickCount: 0, pressure: 0)!
            strip.mouseMoved(with: movement)
            check(
                strip.panel?.index == next && strip.panel?.focus == next,
                "the next pointer movement previews another dash in \(mode), even near the edge")
            await pause(175)
            let inView = strip.titlesOnPage
            check(
                inView.count >= 2 && inView.contains(3 + mode)
                    && strip.marks().filter(\.onPage).count == inView.count,
                "visible headings after a click in \(mode) match the viewport \(inView)")
            let sameCard = strip.panel
            let slice = strip.startIndex
            for i in [next, next + 1, next, next - 1, next, next + 2] {
                let point = strip.convert(NSPoint(x: strip.bounds.maxX - 3, y: strip.marks()[i].rect.midY), to: nil)
                func event(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: 5,
                        windowNumber: win.windowNumber, context: nil, eventNumber: 5, clickCount: 1, pressure: 1)!
                }
                strip.mouseMoved(with: event(.mouseMoved))
                let responsive = strip.panel === sameCard && strip.panel?.focus == slice + i
                let down = event(.leftMouseDown)
                _ = strip.handle(down)
                if strip.hitTest(w.background.convert(point, from: nil)) === strip {
                    strip.mouseDown(with: down)
                }
                _ = strip.handle(event(.leftMouseUp))
                await pause(45)
                check(
                    responsive && strip.panel === sameCard && w.chapter.current == slice + i
                        && strip.startIndex == slice,
                    "successive clicks keep the same live card and hit map in mode \(mode) at row \(i)")
            }
            let edge = NSPoint(x: 15, y: strip.frame.midY)
            if mode == 2 { check(strip.hitTest(edge) == nil, "preview width drags reach WebKit") }
            if mode == 3 {
                check(
                    strip.hitTest(edge) == nil && w.background.hitTest(edge) === w.instantLeft,
                    "instant width drags reach the native handle")
            }
            strip.endHover()
            if mode == 2 {
                // Move before the split-view echo guard expires. Scroll events
                // can be coalesced indefinitely in an offscreen WebKit view.
                w.jump(w.headings[80].line)
                let physical =
                    try await w.preview.run(
                        """
                        scrollTo(0,0)
                        window.dispatchEvent(new Event('scroll'))
                        return [...document.querySelectorAll('article :is(h1,h2,h3,h4,h5,h6)[data-line]')]
                          .map((el,i) => {
                            const r = el.getBoundingClientRect()
                            return r.top < innerHeight-4 && r.bottom > 4 ? i : -1
                          }).filter(i => i >= 0)
                        """
                    ) as? [Int] ?? []
                await pause(150)
                let ticks = strip.marks().enumerated().filter { $0.element.onPage }.map {
                    strip.startIndex + $0.offset
                }
                check(
                    physical.first == 0 && physical == ticks && w.chapter.current == 0,
                    "an immediate scroll after a preview jump updates all visible dashes in the same interaction")
            }
        }
        check(
            w.writer.string == text && !doc.isDocumentEdited
                && (try? String(contentsOf: url, encoding: .utf8)) == text,
            "music, hover, bookmarking and navigation do not change the Markdown")
        try await verifyPageFollowing(w)
        await verifyStripSizes(w)
        strip.arrive(at: 2)
        await pause(165)
        w.updateHeadings([])
        check(
            strip.panel == nil && strip.isHidden && !strip.accessibilityPerformPress(),
            "removing all headings dismisses the title and leaves no empty menu")
        Prefs.set("musicFollowing", true)
        check(
            !strip.canOpen && strip.isHidden == !MusicPulse.enabled,
            "a manuscript without headings can still display the spectrum")
        Prefs.set("musicFollowing", false)
        try await verifyLongOutline(dir)
        try await verifyOutlineReflow(dir)
    }
}

import AppKit

private final class MotionWindow: NSWindow {
    var exposed = false
    override var isKeyWindow: Bool { exposed }
    override var occlusionState: NSWindow.OcclusionState { exposed ? .visible : [] }
}

private final class SelectionObserver: NSObject, NSTextViewDelegate {
    func textViewDidChangeSelection(_ notification: Notification) {
        if let writer = notification.object as? WritingView { writer.motion.follow(writer) }
    }
}

extension Integration {
    /// Render into a padded bitmap. Window screenshots otherwise hide any
    /// drawing that escapes a narrow overlay into its neighbour.
    private static func edgeImage(_ view: NSView) throws -> NSBitmapImageRep {
        let w = Int(view.bounds.width), h = Int(view.bounds.height)
        guard let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w + 8, pixelsHigh: h + 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: image)
        else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(NSRect(origin: .zero, size: image.size))
        context.cgContext.translateBy(x: 4, y: 4)
        view.draw(view.bounds)
        context.flushGraphics()
        return image
    }

    private static func verifyOutlineEdges(_ w: Workspace) throws {
        let cell = OutlineCell(frame: NSRect(x: 0, y: 0, width: 180, height: 34))
        cell.arrow.isHidden = false
        let title = "一条略长的目录标题，用来检验分栏变窄时的文字渐隐"
        func configure(_ name: String) {
            cell.configure(
                title: name, row: 0, depth: 1, before: nil, after: nil, folded: false, subtitle: nil,
                selected: false, palette: w.palette, type: w.writer.typography, query: "")
            cell.layoutSubtreeIfNeeded()
        }
        configure(title)
        check(
            cell.caption.fadesTail && cell.caption.stringValue == title
                && cell.caption.accessibilityLabel() == title && cell.caption.frame.maxX < cell.arrow.frame.minX,
            "long titles fade within their own label and keep the complete accessible name")
        cell.setFrameSize(NSSize(width: 570, height: 34))
        cell.layoutSubtreeIfNeeded()
        check(!cell.caption.fadesTail, "a wider outline restores the complete title")
        cell.setFrameSize(NSSize(width: 160, height: 34))
        configure("清晨")
        check(!cell.caption.fadesTail && cell.caption.stringValue == "清晨", "a reused short label has no mask")
        check(
            w.sidebar.listHead.isHidden && w.sidebar.listFoot.isHidden,
            "a short outline needs no internal scroll fades")
        if !w.nativeRails {
            var clip = w.outlineScroll.contentView.bounds
            clip.size.height = w.toc.bounds.height / 2
            w.arrangeListEdges(clip: clip)
            check(w.sidebar.listHead.isHidden && !w.sidebar.listFoot.isHidden, "the first heading is clear at the top")
            clip.origin.y = clip.height / 2
            w.arrangeListEdges(clip: clip)
            check(!w.sidebar.listHead.isHidden && !w.sidebar.listFoot.isHidden, "both clipped edges fade mid-scroll")
            clip.origin.y = clip.height
            w.arrangeListEdges(clip: clip)
            check(!w.sidebar.listHead.isHidden && w.sidebar.listFoot.isHidden, "the last heading is clear at the end")
            w.measureOutlineRail()
        }
        let current = w.toc.selectedRow
        let first = try edgeImage(w.outlineDivider)
        let other = current == 0 ? 2 : 0
        w.toc.selectRowIndexes(IndexSet(integer: other), byExtendingSelection: false)
        let moved = try edgeImage(w.outlineDivider)
        check(
            first.representation(using: .png, properties: [:]) == moved.representation(using: .png, properties: [:])
                && w.chapterStrip.isHidden && w.chapterStrip.marks().isEmpty
                && w.outlineDivider.bounds.width == 10,
            "the open directory divider stays unmarked and keeps its drag width as selection moves")
        if current >= 0 { w.toc.selectRowIndexes(IndexSet(integer: current), byExtendingSelection: false) }
        else { w.toc.deselectAll(nil) }
    }

    private static func verifyPaperEdges(_ w: Workspace) throws {
        let head = w.pageHead, foot = w.statusRule
        let before = w.writer.string, selected = w.writer.selectedRange()
        check(
            head.frame.maxY == w.scroll.frame.maxY && w.outlineHead.frame.maxX == head.frame.minX
                && foot.frame.minY == w.scroll.frame.minY && foot.frame.width == w.background.bounds.width,
            "paper edges meet the panes without moving their viewports")
        check(
            [head, w.outlineHead, foot].allSatisfy { $0.hitTest(.zero) == nil && !$0.acceptsFirstResponder },
            "the washes never intercept editing, scrolling or focus")
        for seam in [w.outlineDivider, w.divider] {
            let p = NSPoint(x: seam.bounds.midX, y: seam.bounds.maxY - 3)
            let target = w.background.hitTest(seam.convert(p, to: w.background.superview))
            let image = try edgeImage(seam)
            let x = image.pixelsWide / 2
            check(target === seam, "a splitter remains draggable through the fade")
            check(
                image.colorAt(x: x, y: 2)?.alphaComponent == 0
                    && image.colorAt(x: x, y: image.pixelsHigh - 2)?.alphaComponent == 0,
                "the fold stops before the toolbar and footer")
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            try verifyOutlineEdges(w)
            for strip in [head, foot] {
                let image = try edgeImage(strip)
                let x = image.pixelsWide / 2, bottom = image.pixelsHigh - 5
                let levels = (4...bottom).map { image.colorAt(x: x, y: $0)?.alphaComponent ?? -1 }
                let fade = strip === head ? levels : Array(levels.reversed())
                check(
                    fade[0] > 0.95 && fade[fade.count - 1] < 0.05 && zip(fade, fade.dropFirst()).allSatisfy { $0 >= $1 },
                    "cut glyphs fade toward the bar without a hard inner edge")
                check(
                    image.colorAt(x: 2, y: bottom / 2)?.alphaComponent == 0
                        && image.colorAt(x: image.pixelsWide - 2, y: bottom / 2)?.alphaComponent == 0,
                    "a wash stays inside its own pane")
            }
        }
        w.search.show(replace: true)
        check(
            head.frame.maxY == w.preview.web.frame.maxY && head.frame.minX == w.outlineDivider.frame.maxX
                && w.outlineHead.frame.maxY == w.sidebar.frame.maxY,
            "opening Replace lowers only the document wash")
        w.search.dismiss()
        check(
            w.writer.string == before && w.writer.selectedRange() == selected && w.doc?.isDocumentEdited == false,
            "edge drawing leaves the selection and document untouched")
    }

    static func verifyScenes(_ dir: URL) async throws {
        let keys = ["theme", "mode", "writingMotion", "showIllustration", "viewMode"]
        let old = keys.map { ($0, Prefs.defaults.object(forKey: $0)!) }
        defer { for (k, v) in old { Prefs.set(k, v) } }
        Prefs.set("theme", "jade")
        Prefs.set("mode", "light")
        Prefs.set("writingMotion", true)
        Prefs.set("showIllustration", true)
        Prefs.defaults.set(1, forKey: "viewMode")
        let url = dir.appendingPathComponent("池畔.md")
        let source = "# 池畔\n\n## 游鱼\n\n风来水动。\n\n## 过桥\n\n日影西斜。\n"
        try Data(source.utf8).write(to: url)
        let (doc, w) = try await openFixture(url)
        defer {
            doc.updateChangeCount(.changeCleared)
            doc.close()
            LayoutPreferences.reset()
        }
        let win = w.window!
        let scene = w.sidebar.scene
        w.showOutline(true)
        win.setContentSize(NSSize(width: 1052, height: 680))
        w.setOutlineWidth(230, save: false)
        win.makeFirstResponder(w.writer)
        w.writer.setSelectedRange(NSRange(location: 10, length: 2))
        await pause(230)
        try verifyPaperEdges(w)
        func center() -> NSPoint { NSPoint(x: scene.bounds.midX, y: scene.bounds.midY) }
        func target() -> NSView? {
            let point = scene.convert(center(), to: w.background.superview)
            return w.background.hitTest(point)
        }
        func event(_ kind: NSEvent.EventType, x: CGFloat, y: CGFloat) -> NSEvent {
            let point = NSPoint(x: x * scene.bounds.width, y: y * scene.bounds.height)
            return NSEvent.mouseEvent(
                with: kind, location: scene.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 0, clickCount: kind == .leftMouseDown ? 1 : 0, pressure: 0)!
        }
        if InkArt.visible && InkMotion.enabled {
            check(
                scene.interactive && !scene.isHidden && target() === scene && !scene.acceptsFirstResponder,
                "the painting receives its own pointer events above the transparent outline")
            check(
                scene.coveredHeight == 0 && scene.alphaValue == 1,
                "scene stays below the last chapter")
            for theme in PageTheme.allCases {
                let night = Palette(dark: true, style: theme.rawValue)
                let wash = InkArt.image(for: night)
                check(
                    wash != nil && wash === InkArt.image(for: night)
                        && wash?.representations.contains(where: { $0 is NSCIImageRep }) == false,
                    "\(theme) night painting reuses a rendered wash without live filters")
                Prefs.set("theme", theme.rawValue)
                await pause(100)
                scene.stop()
                let idleStart = scene.dynamics.pond.near.head
                for _ in 0..<240 { scene.advance(by: 1.0 / 24.0) }
                check(
                    scene.dynamics.time > 9.99 && !scene.dynamics.responding
                        && (theme != .jade || scene.dynamics.pond.near.head.distance(to: idleStart) > 20),
                    "\(theme) moves for ten seconds before any gesture without synthetic taps")
                scene.stop()
                scene.mouseMoved(with: event(.mouseMoved, x: 0.71, y: 0.35))
                let start = scene.dynamics.pond.near.head
                for _ in 0..<14 { scene.advance(by: 1.0 / 30.0) }
                check(
                    scene.dynamics.responding && scene.dynamics.pointer != nil && scene.dynamics.touches.count == 1,
                    "\(theme) responds to movement in the painting")
                if theme == .jade {
                    let aim = scene.dynamics.pointer!
                    check(
                        scene.dynamics.pond.near.head.distance(to: aim) < start.distance(to: aim),
                        "the near fish steers toward the pointer")
                }
                scene.mouseDown(with: event(.leftMouseDown, x: 0.36, y: 0.69))
                check(
                    scene.dynamics.touches.last?.force == 1 && (scene.dynamics.touches.last?.position.y ?? 0) > 96,
                    "\(theme) maps the click to the correct side of the canvas")
                for n in 0..<40 {
                    let x: CGFloat = n.isMultiple(of: 2) ? 0.24 : 0.86
                    scene.mouseDragged(with: event(.leftMouseDragged, x: x, y: 0.2))
                    scene.advance(by: 0.05)
                }
                check(
                    scene.dynamics.touches.count <= 6 && scene.dynamics.flights.count <= 2 && target() === scene,
                    "\(theme) bounds repeated drags")
                scene.react(.leave, at: center())
                for _ in 0..<150 { scene.advance(by: 1.0 / 30.0) }
                check(
                    !scene.dynamics.responding && scene.dynamics.pointer == nil && scene.dynamics.touches.isEmpty
                        && scene.dynamics.flights.isEmpty,
                    "\(theme) releases the gesture and returns to ambient movement")
                check(
                    scene.accessibilityPerformPress() && scene.dynamics.responding,
                    "\(theme) supports accessibility press")
            }
            check(
                win.firstResponder === w.writer && w.writer.selectedRange() == NSRange(location: 10, length: 2),
                "the illustration preserves editing focus and selection")
            Prefs.set("writingMotion", false)
            check(
                !scene.isHidden && !scene.interactive && !scene.animating && target() !== scene
                    && !scene.dynamics.responding && !scene.accessibilityPerformPress(),
                "disabling motion keeps a still, click-through painting")
            Prefs.set("writingMotion", true)
            scene.react(.tap, at: center())
            w.showOutline(false)
            check(
                !scene.animating && !scene.dynamics.responding && scene.window == nil,
                "closing the directory cancels all movement")
            w.showOutline(true)
            Prefs.set("showIllustration", false)
            check(
                scene.isHidden && !scene.interactive && !scene.animating && target() !== scene,
                "hiding the illustration removes both visuals and hit testing")
            Prefs.set("showIllustration", true)
            w.setOutlineWidth(150, save: false)
            check(
                !scene.isHidden && target() === scene && scene.frame.maxX <= 145,
                "the scene remains interactive after a sidebar resize")
        } else {
            check(
                !scene.interactive && !scene.animating, "system accessibility preferences suppress scene animation")
        }
        check(
            !doc.isDocumentEdited && w.writer.string == source && (try? Data(contentsOf: url)) == Data(source.utf8),
            "the painting never edits the source or dirties the document")
        verifyPondGeometry()
        var bamboo = SceneDynamics()
        for _ in 0..<30 { bamboo.advance(by: 1.0 / 24, theme: .mono) }
        bamboo.interact(.tap, at: CGPoint(x: 361, y: 140))
        for _ in 0..<8 { bamboo.advance(by: 1.0 / 24, theme: .mono) }
        let initialWind = bamboo.releaseGust[0]
        bamboo.interact(.tap, at: CGPoint(x: 40, y: 140))
        for _ in 0..<9 { bamboo.advance(by: 1.0 / 24, theme: .mono) }
        check(
            initialWind > 0.05 && initialWind == bamboo.releaseGust[0] && initialWind != bamboo.leafGust,
            "a falling bead is detached from subsequent changes in the wind")
        if InkMotion.enabled && InkArt.visible { await verifyOngoingMotion() }
    }

    private static func verifyOngoingMotion() async {
        // Keep the actual window off screen. Override only the signals that
        // AppKit normally delivers as a window is revealed or covered.
        let box = NSRect(x: 0, y: 0, width: 360, height: 230)
        let window = MotionWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        keepOffscreen(window)
        let scene = OutlineScene()
        let writer = WritingView.make()
        let observer = SelectionObserver()
        let clip = NSClipView(frame: NSRect(x: 0, y: 0, width: 360, height: 120))
        window.contentView!.addSubview(clip)
        window.contentView!.addSubview(scene)
        clip.documentView = writer
        writer.isVerticallyResizable = false
        writer.frame = NSRect(x: 0, y: 0, width: 360, height: 520)
        writer.delegate = observer
        writer.string = "风🌙过竹林\n山水之间\n" + String(repeating: "落笔成诗\n", count: 13)
        let jade = Palette(dark: false, style: "jade")
        writer.configure(jade, size: 18, useMono: true)
        let motion = writer.motion
        let nib = motion.pen
        scene.update(palette: jade, frame: NSRect(x: 0, y: 120, width: 220, height: 102))
        defer {
            withExtendedLifetime(observer) {}
            motion.cancel()
            scene.stop()
            window.exposed = false
            window.close()
        }
        check(!window.isVisible && !scene.animating, "an unexposed scene has no clock")
        window.exposed = true
        scene.reveal()
        writer.setSelectedRange(NSRange(location: 0, length: 0))
        _ = window.makeFirstResponder(writer)
        await pause(180)
        check(
            scene.animating && scene.dynamics.time > 0 && !scene.dynamics.responding,
            "the clock starts on visibility alone, without input")
        func aligned() -> Bool {
            guard let caret = writer.insertionSite(), !motion.isHidden else { return false }
            let foot = motion.convertFromLayer(nib.mark.position)
            return abs(foot.x + motion.frame.minX - caret.minX) < 1
                && abs(foot.y + motion.frame.minY - caret.maxY) < 2
                && nib.mark.animation(forKey: "breath") != nil
        }
        check(aligned(), "focus alone leaves a breathing pen at the insertion point")
        writer.moveRight(nil)
        writer.moveRight(nil)
        await pause(25)
        check(
            writer.selectedRange().location == 3 && aligned() && nib.mark.animation(forKey: "glide") != nil,
            "two arrows coalesce at the far side of a composed character")
        writer.moveLeft(nil)
        await pause(24)
        check(
            writer.selectedRange().location == 1 && aligned(), "a rapid reversal keeps the native insertion index")
        writer.setSelectedRange(NSRange(location: 0, length: 1))
        check(motion.isHidden && nib.mark.animationKeys() == nil, "a selection clears all pen animations")
        writer.setSelectedRange(NSRange(location: 1, length: 0))
        await pause(22)
        let current = NSRange(location: NSNotFound, length: 0)
        writer.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: current)
        await pause(32)
        check(writer.hasMarkedText() && motion.isHidden, "composition cancels any queued glide")
        writer.insertText("你", replacementRange: current)
        await pause(42)
        check(writer.string.hasPrefix("风你🌙") && aligned(), "the nib returns at committed Chinese text")
        clip.scroll(to: NSPoint(x: 0, y: 175))
        motion.viewportChanged(in: writer)
        await pause(30)
        check(motion.isHidden && nib.mark.animationKeys() == nil, "scrolling the pen off screen suspends it")
        clip.scroll(to: .zero)
        motion.viewportChanged(in: writer)
        await pause(32)
        check(
            aligned() && nib.mark.animation(forKey: "glide") == nil,
            "the pen returns without a false navigation stroke")
        clip.scroll(to: NSPoint(x: 0, y: 175))
        motion.realign(writer)
        await pause(32)
        clip.scroll(to: .zero)
        motion.viewportChanged(in: writer)
        await pause(112)
        check(aligned(), "a reflow with no available offscreen insertion rect recovers after scrolling")
        for char in ["s", "d", "f"] {
            writer.insertText(char, replacementRange: current)
            await pause(24)
        }
        let glide = nib.mark.animation(forKey: "glide")
        check(
            aligned() && writer.string.hasPrefix("风你sdf🌙") && (glide?.duration ?? 1) < 0.13
                && nib.trail.animation(forKey: "stroke") != nil
                && nib.mark.animation(forKey: "settle") == nil && motion.animating == (false, false),
            "fast typing keeps a faint short trail without pulsing the line")
        var shapes = [CGPath]()
        for theme in PageTheme.allCases {
            writer.configure(Palette(dark: true, style: theme.rawValue), size: 19, useMono: false)
            await pause(28)
            let path = nib.mark.path
            check(
                aligned() && path != nil && !shapes.contains(where: { $0 == path }),
                "\(theme) has a distinct nib and keeps the theme and location after reflow")
            if let path { shapes.append(path) }
        }
        _ = window.makeFirstResponder(nil)
        check(motion.isHidden && nib.mark.animationKeys() == nil, "a blurred editor has no running nib")
        window.exposed = false
        await pause(180)
        let time = scene.dynamics.time
        await pause(100)
        check(!scene.animating && scene.dynamics.time == time, "a covered window pauses without rewinding")
        window.exposed = true
        scene.reveal()
        await pause(180)
        check(
            scene.animating && scene.dynamics.time > time && !window.isVisible && !NSApp.isActive,
            "the same scene resumes without a click or a foreground window")
    }

    private static func verifyPondGeometry() {
        let loop = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 192), CGPoint(x: 420, y: 0),
            CGPoint(x: 420, y: 192), CGPoint(x: 180, y: 98),
        ]
        var pond = Pond()
        var outside = false
        var kink = false
        var stretch: CGFloat = 0
        var gap: CGFloat = .infinity
        var jump: CGFloat = 0
        // Follow the pointer for 20 s, then swim freely for another minute.
        for frame in 0..<4800 {
            let target = frame >= 1200 || frame % 400 > 245 ? nil : loop[(frame / 37) % loop.count]
            let priorFish = [pond.near, pond.far]
            pond.advance(by: 1.0 / 60, toward: target, time: CGFloat(frame) / 60)
            gap = min(gap, pond.near.head.distance(to: pond.far.head))
            for (j, fish) in [pond.near, pond.far].enumerated() {
                for i in 1..<fish.spine.count {
                    let point = fish.spine[i]
                    let prior = fish.spine[i - 1]
                    jump = max(jump, point.distance(to: priorFish[j].spine[i]))
                    if !CGRect(origin: .zero, size: OutlineScene.canvas).contains(point) { outside = true }
                    stretch = max(stretch, abs(point.distance(to: prior) - 8.8 * fish.size))
                    if i > 1 {
                        let turn = prior.bearing(to: point) - fish.spine[i - 2].bearing(to: prior)
                        if abs(atan2(sin(turn), cos(turn))) > 0.34 { kink = true }
                    }
                }
            }
        }
        check(jump < 11, "fish returning to their course cannot flick their tails across the pond in one frame")
        check(
            !outside && !kink && stretch < 0.001 && gap > 25,
            "turns and long idle loops conserve body lengths, separation and pond bounds")
    }
}

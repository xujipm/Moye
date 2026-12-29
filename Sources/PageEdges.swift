import AppKit

/// A narrow strip fixed to the viewport. No changes to text layout, scroll
/// offsets, the WebKit page or exported pages are needed as content moves.
@MainActor final class PageFade: NSView {
    private let depth: CGFloat
    private let atTop: Bool
    private var paper = NSColor.clear
    private var contrast = false
    private var wash: NSGradient?

    init(atTop: Bool, depth: CGFloat = 14) {
        self.depth = depth
        self.atTop = atTop
        super.init(frame: .zero)
        setAccessibilityElement(false)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(from x: CGFloat, to end: CGFloat, at y: CGFloat, paper color: NSColor, visible: Bool = true) {
        let hidden = !visible || end <= x
        if isHidden != hidden { isHidden = hidden }
        guard !hidden else { return }
        let box = NSRect(x: x, y: atTop ? y - depth : y, width: end - x, height: depth)
        if frame != box { frame = box }
        let high = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard color != paper || contrast != high else { return }
        paper = color
        contrast = high
        // Cover clipped glyph fragments quickly, then ease the remaining
        // tint to zero inside the document's existing top and bottom insets.
        let opacity: [CGFloat] = [1, 1, 0.96, 0.5, 0.06, 0]
        wash = NSGradient(
            colors: opacity.map { color.withAlphaComponent($0) },
            atLocations: [0, 0.28, 0.41, 0.63, 0.87, 1], colorSpace: .sRGB)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // A linear gradient extends sideways even with no before/after stops.
        // Do not let a lowered search header fade the outline beside it.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        if contrast {
            NSColor.labelColor.withAlphaComponent(0.6).setFill()
            NSRect(x: 0, y: atTop ? bounds.maxY - 1 : 0, width: bounds.width, height: 1).fill()
            return
        }
        let a = NSPoint(x: 0, y: atTop ? bounds.maxY : bounds.minY)
        let b = NSPoint(x: 0, y: atTop ? bounds.minY : bounds.maxY)
        wash?.draw(from: a, to: b, options: [])
    }
}

extension Workspace {
    func arrangeSceneUnderRows() {
        let scene = sidebar.scene
        guard !scene.isHidden else { return }
        let count = toc.numberOfRows
        guard count > 0 else {
            scene.setCoverage(0)
            return
        }
        let last = toc.convert(toc.rect(ofRow: count - 1), to: sidebar)
        scene.setCoverage(scene.frame.maxY - max(last.minY, outlineScroll.frame.minY))
    }

    // The outline has a separate scrolling viewport below its header.
    // A title at either natural end stays fully opaque.
    func arrangeListEdges(clip: NSRect) {
        arrangeSceneUnderRows()
        let area = outlineScroll.frame
        let visible = !nativeRails && !sidebar.isHidden
        sidebar.listHead.place(
            from: area.minX, to: area.maxX, at: area.maxY, paper: contentPaper,
            visible: visible && clip.minY > 0.5)
        sidebar.listFoot.place(
            from: area.minX, to: area.maxX, at: area.minY, paper: contentPaper,
            visible: visible && clip.maxY < toc.bounds.maxY - 0.5)
    }

    func arrangePageEdges() {
        let b = background.bounds
        let title = window?.backgroundColor ?? palette.editor
        let top = b.maxY - search.barHeight
        // The fold beside Find runs unbroken to the title bar.
        let join = search.visible && leftInset > 0 ? outlineDivider.frame.maxX : leftInset
        pageHead.place(from: join, to: b.maxX, at: top, paper: search.visible ? contentPaper : title)
        outlineHead.place(from: 0, to: join, at: b.maxY, paper: title)
        statusRule.place(from: 0, to: b.maxX, at: statusHeight, paper: contentPaper, visible: statusShown)
    }
}

/// A narrow fold in the paper, independent of the invisible resize target.
/// The stroke tapers on both sides of the theme’s central ornament.
@MainActor struct PaperSeam {
    let palette: Palette
    let box: NSRect
    private var x: CGFloat { box.midX }

    func paint(isOutline: Bool, pointer: CGFloat?, dragging: Bool) {
        let ink = palette.detail
        let alpha: CGFloat = palette.dark ? 0.29 : 0.23
        let end = min(46, box.height * 0.08)
        let tint = ink.withAlphaComponent(isOutline ? alpha * 0.82 : alpha)
        let accent = InkArt.visible && box.height > 120
        // On hover, move the only ornament clear of the resize cursor. Keep
        // a little bare paper on either side, even near the ends of the fold.
        if let pointer {
            let half = min(22, box.height / 2)
            let center = min(box.maxY - half, max(half, pointer))
            // Let the mark disappear into the page head instead of jumping
            // to the other side of the pointer near the top of the window.
            let anchor = center + half + 9
            let start = center - half
            let finish = accent ? anchor + 11 : center + half
            if start > end { stroke(start: end, finish: start, width: 1, tint: tint) }
            if finish < box.maxY - end { stroke(start: box.maxY - end, finish: finish, width: 1, tint: tint) }
            if accent { ornament(at: anchor, strength: dragging ? 0.87 : 0.66) }
            reveal(at: center, radius: half, dragging: dragging)
        } else if !isOutline && accent {
            stroke(start: end, finish: box.midY - 12, width: 1.04, tint: tint)
            stroke(start: box.maxY - end, finish: box.midY + 12, width: 1.04, tint: tint)
            ornament(at: box.midY, strength: palette.dark ? 0.54 : 0.44)
        } else {
            stroke(start: end, finish: box.maxY - end, width: 0.95, tint: tint)
        }
    }

    func reveal(at pointer: CGFloat, radius: CGFloat, dragging: Bool, contrast: Bool = false) {
        let r = min(box.height / 2, radius)
        let center = min(box.maxY - r, max(r, pointer))
        if contrast {
            NSColor.labelColor.setFill()
            NSRect(x: x - 1.5, y: center - r, width: 3, height: 2 * r).fill()
            return
        }
        let color = palette.accent.withAlphaComponent(dragging ? 0.68 : 0.48)
        stroke(start: center - r, finish: center + r, width: dragging ? 3.1 : 2.5, tint: color)
    }

    private func stroke(start: CGFloat, finish: CGFloat, width: CGFloat, tint: NSColor) {
        let span = finish - start
        let curl = min(0.46, abs(span) * 0.0021)
        func p(_ t: CGFloat, _ offset: CGFloat) -> NSPoint {
            NSPoint(x: x + offset, y: start + span * t)
        }
        let path = NSBezierPath()
        path.move(to: p(0, -curl))
        path.curve(to: p(1, curl), controlPoint1: p(0.28, -0.9 * width), controlPoint2: p(0.81, -0.36 * width))
        path.curve(to: p(0, -curl), controlPoint1: p(0.63, 0.84 * width), controlPoint2: p(0.17, 0.59 * width))
        path.close()
        tint.setFill()
        path.fill()
    }

    private func ornament(at center: CGFloat, strength: CGFloat) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        palette.drawEmblem(in: c, at: CGPoint(x: x, y: center), scale: min(1, box.width / 12), strength: strength)
    }
}

extension Palette {
    /// The same small engraving marks both the fold on screen and the foot
    /// of each interior sheet. Both destinations use a bottom-left origin.
    func drawEmblem(in c: CGContext, at point: CGPoint, scale: CGFloat, strength: CGFloat) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: point.x, y: point.y)
        c.scaleBy(x: scale, y: scale)
        let color = theme == .paper ? seal : section
        c.setFillColor(color.withAlphaComponent(strength).cgColor)
        func leaf(_ a: CGPoint, _ b: CGPoint, _ bulge: CGPoint) {
            c.move(to: a)
            c.addQuadCurve(to: b, control: bulge)
            c.addQuadCurve(to: a, control: CGPoint(x: a.x + b.x - bulge.x, y: a.y + b.y - bulge.y))
            c.fillPath()
        }
        switch theme {
        case .jade:
            c.move(to: .init(x: 0, y: 6))
            c.addCurve(to: .init(x: 0, y: -1), control1: .init(x: -0.3, y: 4), control2: .init(x: -5.2, y: -1))
            c.addCurve(to: .init(x: 0, y: 6), control1: .init(x: 5.2, y: -1), control2: .init(x: 0.3, y: 4))
            c.fillPath()
            c.setStrokeColor(color.withAlphaComponent(strength * 0.85).cgColor)
            c.setLineWidth(0.65)
            c.strokeEllipse(in: CGRect(x: -4.6, y: -4, width: 9.2, height: 2.2))
        case .paper:
            for _ in 0..<5 {
                c.fillEllipse(in: CGRect(x: -1.45, y: 0.77, width: 2.9, height: 3.38))
                c.rotate(by: .pi * 0.4)
            }
            c.fillEllipse(in: CGRect(x: -0.55, y: -0.55, width: 1.1, height: 1.1))
        case .mono:
            leaf(.init(x: 0, y: 2), .init(x: -4.4, y: -4), .init(x: -4.4, y: 0.22))
            leaf(.init(x: 0, y: 2), .init(x: 4.3, y: -1.5), .init(x: 1.48, y: -1.37))
            leaf(.init(x: 0, y: 2), .init(x: 0.7, y: -6.8), .init(x: 2.5, y: -2.13))
        case .ink:
            // Two ridges in mist, a thin reflection and a vermilion sun.
            c.move(to: .init(x: -5.9, y: -1.9))
            c.addQuadCurve(to: .init(x: -1.5, y: 3.4), control: .init(x: -3.3, y: 0))
            c.addQuadCurve(to: .init(x: 1.3, y: -0.5), control: .init(x: -0.3, y: 1.1))
            c.addLine(to: .init(x: 3, y: 1.1))
            c.addQuadCurve(to: .init(x: 5.9, y: -2), control: .init(x: 4.4, y: -1.2))
            c.addQuadCurve(to: .init(x: -1.4, y: 0.5), control: .init(x: 1, y: -1.8))
            c.closePath()
            c.fillPath()
            leaf(.init(x: -4.3, y: -3.8), .init(x: 3.4, y: -3.36), .init(x: -1, y: -4.66))
            c.setFillColor(seal.withAlphaComponent(strength).cgColor)
            c.fillEllipse(in: .init(x: 1.35, y: 2.7, width: 2.4, height: 2.4))
        }
    }
}

import AppKit
import ImageIO

enum LiveDecoration {
    case quote, rule, code
    case bullet(CGFloat)
    case task(Bool, CGFloat)
    case photo(LivePhoto, NSSize)
    case table(LiveTableRow)
}

// The attributed buffer holds metadata, never a decoded bitmap for every
// picture. Read dimensions for stable layout, decode visible images on demand.
struct LivePhoto {
    let url: URL
    let size: NSSize

    init?(_ path: String, folder: URL?) {
        guard let folder,
            let url = LocalFiles.resolve(path, in: folder, extensions: Set(LocalFiles.imageTypes.keys)),
            let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 16 * 1024 * 1024,
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = metadata[kCGImagePropertyPixelWidth] as? Int, width > 0,
            let height = metadata[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { return nil }
        self.url = url
        let rotated = (5...8).contains(metadata[kCGImagePropertyOrientation] as? Int ?? 1)
        self.size = rotated ? NSSize(width: height, height: width) : NSSize(width: width, height: height)
    }
}

actor ThumbnailLoader {
    static let shared = ThumbnailLoader()
    func load(_ url: URL, maximum: Int = 1600) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct LiveTableRow {
    let cells: [NSAttributedString]
    let height: CGFloat
    let header: Bool
    private let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    init(
        text: String, alignments: [NSTextAlignment], width: CGFloat, header: Bool, size: CGFloat,
        cellText: (String, NSFont, NSParagraphStyle) -> NSAttributedString
    ) {
        self.header = header
        let values = LiveBlock.cells(text)
        let column = width / CGFloat(alignments.count)
        var content = [NSAttributedString]()
        var tallest = ceil(size * 1.2)
        let font = Typography().prose(size * 0.94, weight: header ? .semibold : .regular)
        for (index, alignment) in alignments.enumerated() {
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineBreakMode = .byWordWrapping
            let cell = cellText(index < values.count ? values[index] : "", font, style)
            let bounds = cell.boundingRect(
                with: NSSize(width: column - 20, height: .greatestFiniteMagnitude),
                options: options)
            tallest = max(tallest, ceil(bounds.height))
            content.append(cell)
        }
        height = tallest + 16
        cells = content
    }

    func draw(in rect: NSRect, colors: Palette) {
        let step = rect.width / CGFloat(cells.count)
        if header {
            colors.tint.setFill()
            let radius = min(10, colors.theme.radius.block)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            NSBezierPath(
                roundedRect: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + radius),
                xRadius: radius, yRadius: radius
            ).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        (header && colors.theme == .paper ? colors.seal.withAlphaComponent(0.44) : colors.line).setFill()
        NSRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
        for (column, cell) in cells.enumerated() {
            cell.draw(
                with: NSRect(
                    x: rect.minX + CGFloat(column) * step + 10, y: rect.minY + 8,
                    width: step - 20, height: rect.height - 12), options: options)
        }
    }
}

extension LiveMarkdown {
    private func request(_ url: URL, view: WritingView) {
        guard !failedImages.contains(url), loading.insert(url).inserted else { return }
        let generation = imageGeneration
        Task { [weak self, weak view] in
            let pixels = await ThumbnailLoader.shared.load(url)
            guard let self, self.imageGeneration == generation else { return }
            self.loading.remove(url)
            if let pixels {
                let image = NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
                self.images.setObject(image, forKey: url as NSURL, cost: pixels.bytesPerRow * pixels.height)
            } else {
                self.failedImages.insert(url)
            }
            if let view, self.enabled { view.setNeedsDisplay(view.visibleRect) }
        }
    }

    func decorations(in view: WritingView, rect: NSRect, visit: (LiveDecoration, NSRect, Int) -> Void) {
        guard !rect.isEmpty, let storage = view.textStorage, storage.length > 0,
            let layout = view.layoutManager, let container = view.textContainer
        else { return }
        let origin = view.textContainerOrigin
        let visible = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let source = storage.string as NSString
        guard chars.location < source.length, NSMaxRange(chars) <= source.length else { return }
        let area = source.lineRange(for: chars)
        storage.enumerateAttribute(.moyeBlock, in: area) { value, range, _ in
            guard let item = value as? LiveDecoration else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            var line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let fullLine: Bool
            switch item {
            case .quote, .code: fullLine = true
            default: fullLine = false
            }
            if fullLine {
                let end = NSMaxRange(source.lineRange(for: NSRange(location: range.location, length: 0))) - 1
                line = line.union(
                    layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: end), effectiveRange: nil)
                )
            }
            line = line.offsetBy(dx: origin.x, dy: origin.y)
            if line.intersects(rect) { visit(item, line, range.location) }
        }
    }

    func pictureHit(_ point: NSPoint, view: WritingView) -> PictureHit? {
        pointerHit(point, view: view).photo
    }
    func pointerHit(_ point: NSPoint, view: WritingView) -> (photo: PictureHit?, action: Bool) {
        var found: PictureHit?
        var action = false
        decorations(in: view, rect: NSRect(x: point.x, y: point.y, width: 1, height: 1)) { item, line, start in
            if case .task(_, let indent) = item {
                action = taskBox(line, indent: indent, size: view.fontSize + 1).insetBy(dx: -4, dy: -4).contains(
                    point)
            }
            guard case .photo(let image, let size) = item else { return }
            let box = NSRect(
                x: line.midX - size.width / 2, y: line.minY + 5, width: size.width, height: size.height)
            if box.contains(point) { found = PictureHit(line: lines.index(at: start), image: image, rect: box) }
        }
        return (found, action)
    }

    private func taskBox(_ rect: NSRect, indent: CGFloat, size: CGFloat) -> NSRect {
        NSRect(x: rect.minX + indent + 1, y: rect.minY + round(size * 0.16), width: size, height: size)
    }

    // Opaque paper and code fills go below the glyphs, so token colors,
    // system selection and the insertion caret keep their contrast.
    func drawBackground(in view: WritingView, rect: NSRect) {
        let colors = view.palette
        let radius = colors.theme.radius.block
        decorations(in: view, rect: rect.intersection(view.visibleRect)) { item, line, start in
            switch item {
            case .quote:
                colors.tint.setFill()
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: line).addClip()
                let shift: CGFloat = colors.theme == .jade ? 0 : radius
                let box = NSRect(x: line.minX - shift, y: line.minY, width: line.width + shift, height: line.height)
                NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
                NSGraphicsContext.restoreGraphicsState()
                colors.seal.setFill()
                switch colors.theme {
                case .paper:
                    for dx: CGFloat in [0, 3] {
                        NSRect(x: line.minX + dx, y: line.minY, width: 1, height: line.height).fill()
                    }
                case .jade:
                    let mark = NSRect(
                        x: line.minX + 7, y: line.minY + 9, width: 2, height: max(2, line.height - 18))
                    NSBezierPath(roundedRect: mark, xRadius: 1, yRadius: 1).fill()
                default:
                    NSRect(x: line.minX, y: line.minY, width: 2, height: line.height).fill()
                }
            case .code:
                colors.codePaper.setFill()
                let n = lines.index(at: start)
                if blocks[n] == .fence {
                    let opening = blocks[n - 1] != .code && (blocks[n + 1] == .code || blocks[n - 1] != .fence)
                    let rounded = NSRect(
                        x: line.minX, y: line.minY - (opening ? 0 : radius), width: line.width,
                        height: line.height + radius
                    )
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: line).addClip()
                    NSBezierPath(roundedRect: rounded, xRadius: radius, yRadius: radius).fill()
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    line.fill()
                }
            default: break
            }
        }
    }

    func draw(in view: WritingView, rect: NSRect) {
        let colors = view.palette
        let size = view.fontSize + 1
        decorations(in: view, rect: rect.intersection(view.visibleRect)) { item, line, start in
            switch item {
            case .photo(let photo, let target):
                let box = NSRect(
                    x: line.midX - target.width / 2, y: line.minY + 5, width: target.width, height: target.height)
                NSGraphicsContext.saveGraphicsState()
                let radius = colors.theme.radius.block
                NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).addClip()
                if let image = images.object(forKey: photo.url as NSURL) {
                    image.draw(
                        in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                } else {
                    colors.detail.withAlphaComponent(0.06).setFill()
                    box.fill()
                    let title = failedImages.contains(photo.url) ? "无法显示图片 · " : ""
                    (title + photo.url.lastPathComponent).draw(
                        at: NSPoint(x: box.minX + 12, y: box.minY + 10),
                        withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: colors.detail])
                    request(photo.url, view: view)
                }
                NSGraphicsContext.restoreGraphicsState()
            case .table(let row): row.draw(in: line, colors: colors)
            case .quote, .code: break
            case .rule:
                colors.line.setFill()
                let inset = line.width * colors.theme.ruleInset
                NSRect(x: line.minX + inset, y: round(line.midY), width: line.width - 2 * inset, height: 1).fill()
            case .bullet(let indent):
                colors.accent.setFill()
                NSBezierPath(
                    ovalIn: NSRect(x: line.minX + indent + 6, y: line.minY + size * 0.5, width: 5, height: 5)
                ).fill()
            case .task(let done, let indent):
                let box = taskBox(line, indent: indent, size: size)
                let radius = size * colors.theme.radius.task
                let path = NSBezierPath(
                    roundedRect: box.insetBy(dx: 0.8, dy: 0.8), xRadius: radius, yRadius: radius)
                if done {
                    colors.accent.setFill()
                    path.fill()
                    let check = NSBezierPath()
                    check.lineWidth = 1.8
                    check.lineJoinStyle = .round
                    check.lineCapStyle = .round
                    check.move(to: NSPoint(x: box.minX + size * 0.26, y: box.midY))
                    check.line(to: NSPoint(x: box.minX + size * 0.44, y: box.minY + size * 0.68))
                    check.line(to: NSPoint(x: box.minX + size * 0.75, y: box.minY + size * 0.31))
                    colors.preview.setStroke()
                    check.stroke()
                } else {
                    colors.detail.withAlphaComponent(0.8).setStroke()
                    path.lineWidth = 1.5
                    path.stroke()
                }
            }
        }
    }

    func handleClick(_ point: NSPoint, in view: WritingView) -> Bool {
        var task: Int?
        var table: (Int, Int)?
        var caret: Int?
        let hit = NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)
        decorations(in: view, rect: hit) { item, rect, start in
            switch item {
            case .task(_, let indent):
                if taskBox(rect, indent: indent, size: view.fontSize + 1).insetBy(dx: -4, dy: -4).contains(point) {
                    task = start
                }
            case .table(let row):
                let fraction = (point.x - rect.minX) / max(1, rect.width)
                table = (lines.index(at: start), Int(fraction * CGFloat(row.cells.count)))
            case .photo, .rule: caret = start
            default: break
            }
        }
        if let table, let owner = view.delegate as? Workspace {
            owner.editTable(line: table.0, column: table.1)
            return true
        }
        guard let offset = task ?? caret else { return false }
        view.window?.makeFirstResponder(view)
        let range = NSRange(location: offset, length: 0)
        if task != nil { return view.apply(.toggleTask, at: range, keepSelection: true) }
        view.setSelectedRange(range)
        return true
    }
}

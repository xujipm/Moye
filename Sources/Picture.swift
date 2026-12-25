import AppKit

/// Optional Obsidian-style width inside the alt label. Keeping the size in
/// the reference lets two uses of one local file have different widths.
struct PictureReference {
    private static let picture = try! NSRegularExpression(
        pattern: #"^ {0,3}!\[((?:\\.|[^\]\\])*)\]\(\s*(<[^>]+>|[^\s]+?)(?:\s+"[^"]*")?\s*\)[ \t]*$"#)
    private static let suffix = try! NSRegularExpression(pattern: #"(?<!\\)\|([1-9][0-9]{0,3})$"#)
    let path: String
    let sizeRange: NSRange
    let width: Int?
    init?(_ line: String) {
        let raw = line as NSString
        guard let match = Self.picture.firstMatch(in: line, range: NSRange(location: 0, length: raw.length)) else {
            return nil
        }
        path = raw.substring(with: match.range(at: 2)).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        let alt = match.range(at: 1)
        if let dimension = Self.suffix.firstMatch(in: line, range: alt),
            let n = Int(raw.substring(with: dimension.range(at: 1))), n <= 4096
        {
            sizeRange = dimension.range
            width = n
        } else {
            sizeRange = NSRange(location: NSMaxRange(alt), length: 0)
            width = nil
        }
    }

    static func target(_ natural: NSSize, available: CGFloat, preferred: Int?) -> NSSize {
        let aspect = natural.height / max(1, natural.width)
        let original = min(natural.width, 440 / max(0.0001, aspect))
        let desired = preferred.map { CGFloat($0) } ?? original
        let width = min(available, desired, 8192 / max(0.0001, aspect))
        return NSSize(width: max(1, floor(width)), height: max(1, floor(min(width * aspect, 8192))))
    }
}

extension Workspace {
    func picture(line: Int) -> (reference: PictureReference, photo: LivePhoto)? {
        guard loaded, !writer.hasMarkedText(), (0..<lines.count).contains(line),
            lines.length == (writer.string as NSString).length,
            let reference = PictureReference((writer.string as NSString).substring(with: lines.range(line))),
            let photo = LivePhoto(reference.path, folder: preview.folder)
        else { return nil }
        return (reference, photo)
    }

    func resizePicture(line: Int, width: Int) {
        guard width == 0 || (1...4096).contains(width), let (reference, _) = picture(line: line),
            (reference.width ?? 0) != width
        else { return }
        let local = reference.sizeRange
        let target = NSRange(location: lines.start(line) + local.location, length: local.length)
        editBlock(Change(target, width == 0 ? "" : "|\(width)"), action: "调整图片宽度")
    }
}

struct PictureHit {
    let line: Int
    let image: LivePhoto
    let rect: NSRect
}

/// No text edits during tracking. This view lives in the scrolling text view
/// and only occupies the small bottom corner of the hovered image.
@MainActor final class PictureHandle: NSView {
    private var writer: WritingView? { superview as? WritingView }
    private var owner: Workspace? { writer?.delegate as? Workspace }
    private(set) var hit: PictureHit?
    private var originX: CGFloat?
    private var proposed: Int?
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        toolTip = "拖动调整大小，双击还原。按住 ⌘ 点按图片可放大。"
        setAccessibilityLabel("调整图片宽度")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    private func place(_ box: NSRect) {
        let w: CGFloat = proposed == nil ? 26 : 72
        frame = NSRect(x: floor(box.maxX) - w - 3, y: floor(box.maxY) - 29, width: w, height: 26)
        isHidden = false
        needsDisplay = true
    }
    func hover(_ picture: PictureHit?) {
        guard originX == nil else { return }
        if let picture, picture.rect.width >= 30, picture.rect.height >= 22 {
            hit = picture
            place(picture.rect)
        } else {
            hit = nil
            isHidden = true
        }
    }
    func clear() {
        _ = cancel()
        hover(nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 2, dy: 2)
        NSColor.black.withAlphaComponent(proposed == nil ? 0.43 : 0.72).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        if let proposed {
            let label = "\(proposed) px" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(
                at: NSPoint(x: round(box.midX - size.width / 2), y: round(box.midY - size.height / 2)),
                withAttributes: attrs)
        } else {
            NSColor.white.setStroke()
            let line = NSBezierPath()
            line.lineWidth = 1.6
            line.lineCapStyle = .round
            for d: CGFloat in [4, 9] {
                line.move(to: NSPoint(x: box.maxX - 6 - d, y: box.maxY - 6))
                line.line(to: NSPoint(x: box.maxX - 6, y: box.maxY - 6 - d))
            }
            line.stroke()
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard let hit, let writer, !writer.hasMarkedText(), writer.live.enabled else { return }
        if event.clickCount >= 2 {
            owner?.resizePicture(line: hit.line, width: 0)
            return
        }
        originX = event.locationInWindow.x
    }
    override func mouseDragged(with event: NSEvent) {
        guard let writer, let hit, let originX, let available = writer.textContainer?.containerSize.width else {
            return
        }
        let dx = event.locationInWindow.x - originX
        if proposed == nil && abs(dx) < 2 { return }
        let next = Int(min(4096, available, max(48, (hit.rect.width + dx * 2).rounded())))
        guard next != proposed else { return }
        proposed = next
        writer.live.stagePicture(hit.image, line: hit.line, width: next, view: writer)
        let size = PictureReference.target(hit.image.size, available: available, preferred: next)
        place(NSRect(x: hit.rect.midX - size.width / 2, y: hit.rect.minY, width: size.width, height: size.height))
    }
    override func mouseUp(with event: NSEvent) {
        guard let hit, originX != nil else { return }
        let width = proposed
        let changed = width != nil && width != Int(hit.rect.width)
        _ = cancel()
        if let width, changed { owner?.resizePicture(line: hit.line, width: width) }
    }
    @discardableResult func cancel() -> Bool {
        guard originX != nil else { return false }
        originX = nil
        let changed = proposed != nil
        proposed = nil
        if changed, let writer, let hit {
            writer.live.stagePicture(hit.image, line: hit.line, width: nil, view: writer)
        }
        if let hit { place(hit.rect) }
        return true
    }
}

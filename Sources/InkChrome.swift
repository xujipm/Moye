import AppKit
import CoreImage

// The stamp and the miniature live in the window, outside the document's
// text storage and HTML. No art is painted behind the user's writing.
@MainActor enum InkArt {
    static var visible: Bool {
        Prefs.showIllustration && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    private static let cache = NSCache<NSString, NSImage>()
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])
    static func image(for palette: Palette) -> NSImage? {
        let name = palette.theme.illustration
        let key = (name + (palette.dark ? "-night" : "")) as NSString
        if let image = cache.object(forKey: key) { return image }
        let url = Asset.url(name)
        let image: NSImage
        if palette.dark {
            // Tint the negative in the palette's own hue. A plain inversion
            // would turn plum blossoms blue and jade fish pink.
            guard let source = CIImage(contentsOf: url) else { return nil }
            let color = palette.theme == .paper ? palette.seal : palette.accent
            let pigment = CIColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
            let negative = source.applyingFilter("CIColorInvert").applyingFilter(
                "CIColorMonochrome", parameters: [kCIInputColorKey: pigment, kCIInputIntensityKey: 1.0])
            // Resolve the static wash once per theme. A lazy CI image would
            // redo both filters every time a leaf or a bird moves over it.
            guard let bitmap = imageContext.createCGImage(
                negative, from: negative.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB),
                deferred: false)
            else { return nil }
            image = NSImage(cgImage: bitmap, size: negative.extent.size)
        } else {
            guard let original = NSImage(contentsOf: url) else { return nil }
            image = original
        }
        cache.setObject(image, forKey: key)
        return image
    }
    static func stamp(in rect: NSRect, palette: Palette) {
        let theme = palette.theme
        let radius: CGFloat = theme == .jade ? rect.height / 2 : theme == .paper ? 2 : 2.6
        let outline = theme == .paper || theme == .mono
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        palette.seal.set()
        if outline { path.stroke() } else { path.fill() }
        let size = rect.height * (theme == .ink ? 0.82 : 0.74)
        let face = NSFont(name: "STKaitiSC-Bold", size: size) ?? .systemFont(ofSize: size, weight: .medium)
        ChromeText.draw("墨", in: rect, font: face, color: outline ? palette.seal : palette.preview)
    }
    static func draw(in rect: NSRect, palette: Palette, opacity: CGFloat) {
        guard visible, rect.width > 0, rect.height > 0, let art = image(for: palette) else { return }
        let scale = min(rect.width / art.size.width, rect.height / art.size.height)
        let size = NSSize(width: art.size.width * scale, height: art.size.height * scale)
        let box = NSRect(
            x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        art.draw(
            in: box, from: .zero, operation: .sourceOver, fraction: palette.dark ? opacity * 0.68 : opacity,
            respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
}

// Keep text selection precise. Only the command cursor has a brush tip.
// Use native cursors for increased contrast or when the user opts out.
@MainActor enum InkCursor {
    static var enabled: Bool {
        Prefs.inkCursor && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    static var action: NSCursor { enabled ? brush : .pointingHand }
    static var text: NSCursor { enabled ? pen : .iBeam }

    private struct Pair {
        let pen, brush: NSCursor
        let web: String
    }
    private static var pairs = [PageTheme: Pair]()
    private static var current: Pair {
        let theme = Prefs.page
        if let pair = pairs[theme] { return pair }
        let colors = Palette(dark: false, style: theme.rawValue)
        let brush = makeBrush(colors)
        let pair = Pair(pen: makePen(colors), brush: brush, web: webPointer(brush))
        pairs[theme] = pair
        return pair
    }
    static var pen: NSCursor { current.pen }
    static var brush: NSCursor { current.brush }
    static var webBrush: String { current.web }

    private static func makePen(_ colors: Palette) -> NSCursor {
        let native = NSCursor.iBeam
        let original = native.image
        let size = NSSize(width: max(original.size.width, 14), height: original.size.height + 4)
        let x = round((size.width - original.size.width) / 2)
        let hot = NSPoint(x: x + native.hotSpot.x, y: native.hotSpot.y)
        let image = NSImage(size: size, flipped: false) { _ in
            original.draw(at: NSPoint(x: x, y: 4), from: .zero, operation: .sourceOver, fraction: 1)
            let dot = NSBezierPath(ovalIn: NSRect(x: hot.x - 1.7, y: 0.5, width: 3.4, height: 3.4))
            NSColor.white.setStroke()
            dot.lineWidth = 1.1
            dot.stroke()
            colors.seal.setFill()
            dot.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: hot)
    }

    private static func makeBrush(_ colors: Palette) -> NSCursor {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: false) { _ in
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 6.5, y: 9.5))
            body.line(to: NSPoint(x: 20.1, y: 22.1))
            body.curve(
                to: NSPoint(x: 22.1, y: 20.1), controlPoint1: NSPoint(x: 21.6, y: 23.4),
                controlPoint2: NSPoint(x: 23.4, y: 21.6))
            body.line(to: NSPoint(x: 9.5, y: 6.5))
            body.close()
            let tip = NSBezierPath()
            tip.move(to: NSPoint(x: 2, y: 2))
            tip.curve(
                to: NSPoint(x: 6.5, y: 9.5), controlPoint1: NSPoint(x: 4, y: 4),
                controlPoint2: NSPoint(x: 2.6, y: 8))
            tip.line(to: NSPoint(x: 9.5, y: 6.5))
            tip.curve(
                to: NSPoint(x: 2, y: 2), controlPoint1: NSPoint(x: 8.5, y: 2.9),
                controlPoint2: NSPoint(x: 6, y: 3))
            for path in [body, tip] {
                NSColor.white.setStroke()
                path.lineJoinStyle = .round
                path.lineWidth = 2
                path.stroke()
            }
            colors.title.setFill()
            body.fill()
            tip.fill()
            let binding = NSBezierPath()
            binding.move(to: NSPoint(x: 7.2, y: 10.2))
            binding.line(to: NSPoint(x: 10.2, y: 7.2))
            let bindingColor = Palette(dark: true, style: colors.style).seal
            bindingColor.setStroke()
            binding.lineWidth = 2.2
            binding.stroke()
            return true
        }
        // AppKit's hot spot coordinates start at the top left.
        return NSCursor(image: image, hotSpot: NSPoint(x: 2, y: 22))
    }

    // WebKit gets the same tip and hit point as the native controls.
    private static func webPointer(_ brush: NSCursor) -> String {
        let size = brush.image.size
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return "pointer" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        brush.image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = bitmap.representation(using: .png, properties: [:]) else { return "pointer" }
        return
            "url(data:image/png;base64,\(image.base64EncodedString())) \(Int(brush.hotSpot.x)) \(Int(brush.hotSpot.y)),pointer"
    }
}

/// Shared hover/press feedback for borderless controls. NSButton continues
/// to handle keyboard activation, tooltips and accessibility.
class InkButton: NSButton {
    private(set) var hovering = false {
        didSet { if hovering != oldValue { needsDisplay = true } }
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited, .cursorUpdate],
                owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
    }
    override func cursorUpdate(with event: NSEvent) { (isEnabled ? InkCursor.action : NSCursor.arrow).set() }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(visibleRect, cursor: InkCursor.action) }
    }
    override var isEnabled: Bool {
        didSet {
            if oldValue != isEnabled { window?.invalidateCursorRects(for: self) }
        }
    }
    func drawFeedback() {
        guard isEnabled, !isBordered, hovering || isHighlighted else { return }
        let palette = (window?.windowController as? Workspace)?.palette
        let tone = (palette?.accent ?? .labelColor)
        tone.withAlphaComponent(isHighlighted ? 0.17 : (palette?.dark == true ? 0.105 : 0.065)).setFill()
        let tile = bounds.insetBy(dx: 1, dy: min(3, bounds.height * 0.08))
        NSBezierPath(roundedRect: tile, xRadius: 6, yRadius: 6).fill()
    }
    override func draw(_ dirtyRect: NSRect) {
        drawFeedback()
        super.draw(dirtyRect)
    }
}

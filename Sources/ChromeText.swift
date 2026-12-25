import AppKit
import CoreText

/// Font ascenders and descenders reserve different amounts of space in
/// PingFang, Songti and fallback glyphs. Align the ink, not the line box.
@MainActor enum ChromeText {
    @discardableResult
    static func draw(
        _ value: String, in rect: CGRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .center,
        kern: CGFloat = 0, truncate: CTLineTruncationType = .end
    ) -> CGRect {
        guard !value.isEmpty, rect.width > 0, let graphics = NSGraphicsContext.current else { return .zero }
        let context = graphics.cgContext
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        func line(_ string: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        }
        var text = line(value)
        if CTLineGetTypographicBounds(text, nil, nil, nil) > rect.width,
            let short = CTLineCreateTruncatedLine(text, rect.width, truncate, line("…"))
        {
            text = short
        }
        let ink = CTLineGetBoundsWithOptions(text, .useGlyphPathBounds)
        guard !ink.isNull else { return .zero }
        let x: CGFloat
        switch alignment {
        case .left: x = rect.minX - ink.minX
        case .right: x = rect.maxX - ink.maxX
        default: x = rect.midX - ink.midX
        }
        context.saveGState()
        let previous = context.textMatrix
        context.clip(to: rect)
        context.translateBy(x: x, y: rect.midY)
        if graphics.isFlipped { context.scaleBy(x: 1, y: -1) }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 0, y: -ink.midY)
        CTLineDraw(text, context)
        context.textMatrix = previous
        context.restoreGState()
        return ink.offsetBy(dx: x, dy: rect.midY - ink.midY)
    }
}

final class StatusItem: NSButton {
    var inkAlignment: NSTextAlignment = .center
    override func draw(_ dirtyRect: NSRect) {
        let color = contentTintColor ?? .secondaryLabelColor
        let width: CGFloat = image == nil ? 0 : 16
        let gap: CGFloat = width == 0 || title.isEmpty ? 0 : 7
        let font = self.font ?? .systemFont(ofSize: 11.5)
        let labelWidth = (title as NSString).size(withAttributes: [.font: font]).width
        var area = bounds
        if let image {
            let x = round((bounds.width - width - gap - labelWidth) / 2)
            let mark = NSRect(x: x, y: bounds.midY - width / 2, width: width, height: width)
            let shape = NSImage(size: mark.size, flipped: false) { _ in
                let local = NSRect(origin: .zero, size: mark.size)
                let scale = min(local.width / image.size.width, local.height / image.size.height)
                let box = local.insetBy(
                    dx: (local.width - image.size.width * scale) / 2,
                    dy: (local.height - image.size.height * scale) / 2)
                image.draw(in: box)
                color.setFill()
                local.fill(using: .sourceIn)
                return true
            }
            shape.draw(in: mark, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            area.origin.x = mark.maxX + gap
            area.size.width = max(0, bounds.maxX - area.minX)
        }
        ChromeText.draw(
            title, in: area, font: font, color: isHighlighted ? .labelColor : color,
            alignment: image == nil ? inkAlignment : .left, kern: 0.15)
    }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

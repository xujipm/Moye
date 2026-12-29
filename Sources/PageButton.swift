import AppKit

/// Draw at one weight across all three compact title-bar controls. The full
/// button remains a keyboard and accessibility target.
final class PageButton: InkButton {
    enum Kind { case outline, pages, more }
    let kind: Kind
    private weak var owner: Workspace?
    override var intrinsicContentSize: NSSize { NSSize(width: kind == .more ? 32 : 64, height: 28) }

    init(kind: Kind, owner: Workspace) {
        self.kind = kind
        self.owner = owner
        super.init(frame: .zero)
        frame.size = intrinsicContentSize
        title = ""
        isBordered = false
        refusesFirstResponder = true
        target = owner
        switch kind {
        case .outline: action = #selector(Workspace.toggleOutline)
        case .pages: action = #selector(Workspace.showViewChoices)
        case .more: action = #selector(Workspace.moreActions)
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func refresh() {
        guard let owner else { return }
        switch kind {
        case .outline:
            toolTip = (owner.sidebar.isHidden ? "显示" : "隐藏") + "文稿目录  ⌥⌘O"
        case .pages:
            tag = owner.mode
            toolTip = "切换视图 · " + LayoutPreferences.modes[tag] + "  ⌘\(tag + 1)"
        case .more: toolTip = "设置、外观与导出"
        }
        setAccessibilityLabel(toolTip)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        drawFeedback()
        let p = owner.palette
        let color = hovering || isHighlighted ? p.accent : p.detail
        let weight: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1.9 : 1.35
        let cx: CGFloat = kind == .more ? round(bounds.midX) : 15
        if kind != .more {
            let label = kind == .outline ? "目录" : ["源码", "双栏", "预览", "即时"][tag]
            let active = kind == .outline && !owner.sidebar.isHidden
            let font = owner.writer.typography.headline(p.theme.literary ? 13.5 : 12, weight: .medium)
            ChromeText.draw(
                label, in: NSRect(x: 29, y: 0, width: 33, height: bounds.height), font: font,
                color: active ? p.title : color, alignment: .left, kern: 0.6)
        }
        let cy = round(bounds.midY)
        let sheet = NSRect(x: cx - 8.5, y: cy - 6.5, width: 17, height: 13)
        let frame = NSBezierPath(roundedRect: sheet, xRadius: 2.5, yRadius: 2.5)
        frame.lineWidth = weight
        func rule(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 1.35) {
            let line = NSBezierPath()
            line.lineCapStyle = .round
            line.lineWidth = max(width, weight - 0.35)
            line.move(to: NSPoint(x: cx + a, y: cy + b))
            line.line(to: NSPoint(x: cx + x, y: cy + y))
            line.stroke()
        }
        color.setStroke()
        color.setFill()
        switch kind {
        case .outline:
            frame.stroke()
            rule(-2.5, -6, -2.5, 6)
            if !owner.sidebar.isHidden { p.seal.setStroke() }
            rule(-6.4, 2.1, -4.7, 2.1, 1.2)
            rule(-6.4, -0.9, -5, -0.9, 1.2)
        case .pages:
            switch tag {
            case 0, 2:
                frame.stroke()
                let x: CGFloat = tag == 0 ? -5.5 : 1.5
                for y: CGFloat in [-3, 0, 3] { rule(x, y, x + 4, y, 1.1) }
            case 1:
                frame.stroke()
                rule(0, -6, 0, 6)
            default:
                let direction: CGFloat = isFlipped ? -1 : 1
                func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                    NSPoint(x: cx + x, y: cy + y * direction)
                }
                let page = NSBezierPath()
                page.lineWidth = weight
                page.lineCapStyle = .round
                page.move(to: pt(0, 5.75))
                page.line(to: pt(-5.5, 5.75))
                page.curve(to: pt(-7.5, 3.75), controlPoint1: pt(-7, 5.75), controlPoint2: pt(-7.5, 5.25))
                page.line(to: pt(-7.5, -4.75))
                page.curve(to: pt(-5.5, -6.75), controlPoint1: pt(-7.5, -6.25), controlPoint2: pt(-7, -6.75))
                page.line(to: pt(3.5, -6.75))
                page.curve(to: pt(5.5, -4.75), controlPoint1: pt(5, -6.75), controlPoint2: pt(5.5, -6.25))
                page.line(to: pt(5.5, 0))
                page.stroke()
                let nib = NSBezierPath()
                nib.move(to: pt(-3.25, -3.1))
                nib.curve(to: pt(-0.15, -2.1), controlPoint1: pt(-1.85, -2.8), controlPoint2: pt(-1.3, -3.4))
                nib.line(to: pt(6.1, 4.15))
                nib.line(to: pt(4.5, 5.75))
                nib.line(to: pt(-1.75, -0.5))
                nib.close()
                nib.fill()
                rule(6.2, 6.0 * direction, 7.0, 6.8 * direction, 2.15)
            }
        case .more:
            let radius = weight * 1.07
            for x: CGFloat in [-6, 0, 6] {
                NSBezierPath(
                    ovalIn: NSRect(x: cx + x - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                ).fill()
            }
        }
    }
}

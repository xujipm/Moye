import AppKit

private final class SettingsSurface: NSView {
    override var isFlipped: Bool { true }
}

/// The tiles show the built-in pairings, while the sample below reflects
/// any personal overrides. The actual NSButton remains keyboard accessible.
private final class ThemeCard: NSButton {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let key = Typography.themeKeys[tag]
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = Palette(dark: dark, style: key)
        let type = Typography(theme: key, body: Typography.auto, code: Typography.auto)
        let selected = state == .on
        let tile = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 12, yRadius: 12)
        palette.preview.setFill()
        tile.fill()
        palette.accent.withAlphaComponent(isHighlighted ? 0.14 : key == "jade" ? 0.055 : 0.02).setFill()
        tile.fill()
        (selected ? palette.accent : NSColor.labelColor.withAlphaComponent(0.13)).setStroke()
        tile.lineWidth = selected ? 1.6 : 0.8
        tile.stroke()
        ("山海之间" as NSString).draw(
            at: NSPoint(x: 15, y: 12),
            withAttributes: [
                .font: type.prose(18, weight: .medium), .kern: 1.1, .foregroundColor: palette.text,
            ])
        (title as NSString).draw(
            at: NSPoint(x: 15, y: 47),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: palette.accent,
            ])
        if selected {
            let mark = NSRect(x: bounds.width - 31, y: 47, width: 15, height: 15)
            palette.accent.setFill()
            NSBezierPath(ovalIn: mark).fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: mark.minX + 3.8, y: mark.minY + 7.7))
            tick.line(to: NSPoint(x: mark.minX + 6.6, y: mark.minY + 10.2))
            tick.line(to: NSPoint(x: mark.minX + 11.3, y: mark.minY + 4.8))
            tick.lineWidth = 1.6
            tick.lineJoinStyle = .round
            tick.lineCapStyle = .round
            palette.preview.setStroke()
            tick.stroke()
        }
    }
}

private final class TypeSample: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let type = Typography()
        let palette = Palette(
            dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, style: Prefs.theme)
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        palette.preview.setFill()
        box.fill()
        NSColor.labelColor.withAlphaComponent(0.10).setStroke()
        box.stroke()
        let prose = NSAttributedString(
            string: "潮水退去，月光落在沙滩上。",
            attributes: [.font: type.prose(Prefs.size + 1), .foregroundColor: palette.text])
        let code = NSMutableAttributedString()
        for (word, color) in [
            ("let ", palette.keyword), ("tide = ", palette.text), ("\"moonlight\"", palette.string),
        ] {
            code.append(
                NSAttributedString(
                    string: word, attributes: [.font: type.fixed(Prefs.size), .foregroundColor: color]))
        }
        let start = floor((bounds.height - prose.size().height - code.size().height - 7) / 2)
        prose.draw(at: NSPoint(x: 18, y: start))
        code.draw(at: NSPoint(x: 18, y: start + prose.size().height + 7))
    }
}

@MainActor final class AppearanceSettings: NSWindowController {
    static let modes = ["system", "light", "dark"]
    let appearance = NSSegmentedControl(
        labels: ["跟随系统", "浅色", "深色"], trackingMode: .selectOne, target: nil, action: nil)
    let toolbar = NSSegmentedControl(
        labels: ["优雅模式", "快捷操作模式"], trackingMode: .selectOne, target: nil, action: nil)
    let body = NSPopUpButton()
    let code = NSPopUpButton()
    let stepper = NSStepper()
    let mono = NSButton(checkboxWithTitle: "源码使用等宽字体", target: nil, action: nil)
    private let value = NSTextField(labelWithString: "")
    private let sample = TypeSample()
    private(set) var cards = [NSButton]()

    init() {
        let surface = SettingsSurface(frame: NSRect(x: 0, y: 0, width: 524, height: 502))
        let window = NSWindow(
            contentRect: surface.bounds, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.contentView = surface
        window.title = "设置"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.center()
        func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            view.frame = NSRect(x: x, y: y, width: width, height: height)
            surface.addSubview(view)
        }
        func label(_ text: String, _ y: CGFloat) {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: 13, weight: .medium)
            add(field, 28, y, 92, 20)
        }
        func line(_ y: CGFloat) {
            let rule = NSBox()
            rule.boxType = .separator
            add(rule, 28, y, 468, 1)
        }
        label("外观", 22)
        add(appearance, 185, 14, 312, 31)
        appearance.target = self
        appearance.action = #selector(changeAppearance)
        appearance.segmentDistribution = .fillEqually
        appearance.setAccessibilityLabel("外观")
        for (i, name) in Typography.themeNames.enumerated() {
            let card = ThemeCard()
            card.tag = i
            card.title = name
            card.isBordered = false
            card.setButtonType(.toggle)
            card.target = self
            card.action = #selector(selectTheme)
            card.setAccessibilityLabel("主题 · " + name)
            add(card, 26 + CGFloat(i) * 161, 60, 150, 79)
            cards.append(card)
        }
        label("工具栏", 165)
        add(toolbar, 185, 157, 312, 31)
        toolbar.target = self
        toolbar.action = #selector(changeToolbar)
        toolbar.segmentDistribution = .fillEqually
        toolbar.setAccessibilityLabel("工具栏模式")
        line(207)
        label("正文字体", 231)
        add(body, 184, 224, 314, 29)
        label("代码字体", 271)
        add(code, 184, 264, 314, 29)
        addFonts(body, fixed: false)
        addFonts(code, fixed: true)
        label("字号", 314)
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        add(value, 186, 314, 52, 20)
        add(stepper, 233, 308, 22, 29)
        stepper.minValue = 11
        stepper.maxValue = 32
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(changeSize)
        stepper.setAccessibilityLabel("字号")
        add(mono, 351, 308, 147, 28)
        mono.target = self
        mono.action = #selector(changeSourceFont)
        add(sample, 28, 359, 468, 115)
        sync()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func addFonts(_ menu: NSPopUpButton, fixed: Bool) {
        menu.target = self
        menu.action = #selector(changeFont(_:))
        menu.setAccessibilityLabel(fixed ? "代码字体" : "正文字体")
        func append(_ family: String) {
            menu.addItem(withTitle: Typography.label(family, monospace: fixed))
            menu.lastItem?.representedObject = family
        }
        append(Typography.auto)
        append(Typography.system)
        let favorites =
            fixed
            ? ["Menlo", "Monaco", "Courier New", "SF Mono", "JetBrains Mono", "Fira Code", "Source Code Pro"]
            : [
                "PingFang SC", "Songti SC", "Hiragino Sans GB", "Kaiti SC", "Georgia", "Iowan Old Style",
                "Avenir Next", "Helvetica Neue",
            ]
        var seen = Set<String>()
        let families = NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        for group in [favorites, families] {
            var first = true
            for family in group {
                guard !family.hasPrefix("."), seen.insert(family).inserted,
                    let font = NSFont(name: family, size: 14), !fixed || font.isFixedPitch
                else { continue }
                if first {
                    menu.menu?.addItem(.separator())
                    first = false
                }
                append(family)
            }
        }
    }
    func sync() {
        appearance.selectedSegment = Self.modes.firstIndex(of: Prefs.mode) ?? 0
        toolbar.selectedSegment = Prefs.elegant ? 0 : 1
        for (i, card) in cards.enumerated() {
            card.state = Prefs.theme == Typography.themeKeys[i] ? .on : .off
            card.needsDisplay = true
        }
        let pair = Typography(theme: Prefs.theme, body: Typography.auto, code: Typography.auto)
        for (menu, selection, normal) in [(body, Prefs.bodyFont, pair.body), (code, Prefs.codeFont, pair.code)] {
            menu.item(at: 0)?.title = "跟随主题 · " + Typography.label(normal, monospace: menu === code)
            let idx = menu.indexOfItem(withRepresentedObject: selection)
            menu.selectItem(at: idx < 0 ? 0 : idx)
        }
        mono.state = Prefs.mono ? .on : .off
        stepper.integerValue = Int(Prefs.size)
        value.stringValue = "\(stepper.integerValue) pt"
        sample.needsDisplay = true
    }
    @objc private func changeAppearance() {
        guard Self.modes.indices.contains(appearance.selectedSegment) else { return }
        Prefs.set("mode", Self.modes[appearance.selectedSegment])
    }
    @objc private func changeToolbar() {
        Prefs.set("toolbarMode", toolbar.selectedSegment == 0 ? "elegant" : "quick")
    }
    @objc private func selectTheme(_ sender: NSButton) { Prefs.set("theme", Typography.themeKeys[sender.tag]) }
    @objc private func changeFont(_ sender: NSPopUpButton) {
        guard let name = sender.selectedItem?.representedObject as? String else { return }
        Prefs.set(sender === body ? "bodyFont" : "codeFont", name)
    }
    @objc private func changeSize() { Prefs.set("size", stepper.integerValue) }
    @objc private func changeSourceFont() { Prefs.set("mono", mono.state == .on) }
}

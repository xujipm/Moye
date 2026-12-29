import AppKit

private final class SettingsSurface: NSView {
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        (window?.windowController as? AppearanceSettings)?.refreshColors()
    }
}

private final class PointerSample: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let images = [InkCursor.action.image, InkCursor.text.image]
        for (i, image) in images.enumerated() {
            let s = image.size
            let center = NSPoint(x: i == 0 ? 17 : 51, y: bounds.midY)
            image.draw(
                at: NSPoint(x: round(center.x - s.width / 2), y: round(center.y - s.height / 2)),
                from: .zero, operation: .sourceOver, fraction: 1)
        }
    }
}

/// The tiles show the built-in pairings, while the sample below reflects
/// any personal overrides. The actual NSButton remains keyboard accessible.
private final class ThemeCard: InkButton {
    override var isFlipped: Bool { true }
    override func keyDown(with event: NSEvent) {
        guard let settings = window?.windowController as? AppearanceSettings,
            event.modifierFlags.intersection([.control, .option, .command]).isEmpty,
            event.keyCode == 123 || event.keyCode == 124
        else {
            super.keyDown(with: event)
            return
        }
        let step = event.keyCode == 123 ? -1 : 1
        let cards = settings.cards
        let next = cards[(tag + cards.count + step) % cards.count]
        window?.makeFirstResponder(next)
        next.performClick(nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        let key = Typography.themeKeys[tag]
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = Palette(dark: dark, style: key)
        let type = Typography(theme: key, body: Typography.auto, code: Typography.auto)
        let selected = state == .on
        let tile = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 11, yRadius: 11)
        palette.preview.setFill()
        tile.fill()
        palette.accent.withAlphaComponent(isHighlighted ? 0.14 : hovering ? 0.07 : 0.02).setFill()
        tile.fill()
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        (selected ? palette.seal : (hovering || contrast ? palette.detail : palette.hairline)).setStroke()
        tile.lineWidth = selected ? 1.6 : 0.8
        tile.stroke()
        ChromeText.draw(
            title, in: NSRect(x: 14, y: 8, width: bounds.width - 43, height: 25),
            font: type.headline(palette.theme.literary ? 18 : 16, weight: .medium), color: palette.title,
            alignment: .left, kern: 0.8)
        if InkArt.visible {
            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            let inset: CGFloat = palette.theme == .jade ? 9 : 1
            InkArt.draw(
                in: NSRect(x: inset, y: 35, width: bounds.width - 2 * inset, height: bounds.height - 36),
                palette: palette, opacity: (selected || hovering ? 0.96 : 0.74) * (palette.theme == .mono ? 0.8 : 1)
            )
            NSGraphicsContext.restoreGraphicsState()
        } else {
            ChromeText.draw(
                palette.theme.sample.title, in: NSRect(x: 14, y: 44, width: bounds.width - 24, height: 28),
                font: type.prose(14), color: palette.detail, alignment: .left, kern: 0.25)
        }
        if selected {
            let mark = NSRect(x: bounds.width - 29, y: 13, width: 15, height: 15)
            palette.seal.setFill()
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
        palette.hairline.setStroke()
        box.stroke()
        let theme = palette.theme
        let withTitle = Prefs.size <= 21
        let phrase = theme.sample
        let leading = theme.leading(Prefs.spacing(for: theme))
        let gap = leading.lineGap(size: Prefs.size, instant: true)
        let prose = NSAttributedString(
            string: phrase.text,
            attributes: [.font: type.prose(Prefs.size + 1), .foregroundColor: palette.text])
        let code = NSMutableAttributedString()
        for (word, color) in [
            ("let ", palette.keyword), ("note = ", palette.text), ("\"\(phrase.code)\"", palette.string),
        ] {
            code.append(
                NSAttributedString(
                    string: word, attributes: [.font: type.fixed(Prefs.size), .foregroundColor: color]))
        }
        let headingHeight: CGFloat = withTitle ? 24 + gap : 0
        let start = floor((bounds.height - prose.size().height - code.size().height - gap + headingHeight) / 2)
        let lineWidth = bounds.width - 36
        if withTitle {
            ChromeText.draw(
                phrase.title, in: NSRect(x: 18, y: start - headingHeight, width: lineWidth, height: 24),
                font: type.headline(theme.literary ? 21 : 19), color: palette.title,
                alignment: .left, kern: 20 * theme.heading.tracking)
            let width = bounds.width - max(ceil(prose.size().width), ceil(code.size().width)) - 60
            if width >= 120 {
                let w = min(width, 183)
                InkArt.draw(
                    in: NSRect(x: bounds.width - w - 18, y: bounds.midY - 42, width: w, height: 84),
                    palette: palette, opacity: theme == .mono ? 0.42 : 0.65)
            }
        }
        let options: NSString.DrawingOptions = [.truncatesLastVisibleLine, .usesLineFragmentOrigin]
        prose.draw(
            with: NSRect(x: 18, y: start, width: lineWidth, height: ceil(prose.size().height)), options: options)
        code.draw(
            with: NSRect(
                x: 18, y: start + prose.size().height + gap, width: lineWidth,
                height: ceil(code.size().height)), options: options)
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
    let cursor = NSButton(checkboxWithTitle: "水墨指针", target: nil, action: nil)
    let motion = NSButton(checkboxWithTitle: "书写动效", target: nil, action: nil)
    let illustration = NSButton(checkboxWithTitle: "纸上小景", target: nil, action: nil)
    let hoverOutline = NSButton(checkboxWithTitle: "悬停目录", target: nil, action: nil)
    let music = NSButton(checkboxWithTitle: "音乐随动", target: nil, action: nil)
    private let musicNote = NSTextField(labelWithString: "")
    let spacing = NSSegmentedControl(
        labels: LineSpacing.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let value = NSTextField(labelWithString: "")
    private let sample = TypeSample()
    private let pointerSample = PointerSample()
    private(set) var cards = [NSButton]()

    init() {
        let surface = SettingsSurface(frame: NSRect(x: 0, y: 0, width: 524, height: 622))
        let window = NSWindow(
            contentRect: surface.bounds, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.contentView = surface
        window.title = "设置"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        #if INTEGRATION
            Integration.keepOffscreen(window)
        #else
            window.center()
        #endif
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
        let span = (surface.bounds.width - 44) / CGFloat(Typography.themeKeys.count)
        for (i, name) in Typography.themeNames.enumerated() {
            let card = ThemeCard()
            card.tag = i
            card.title = name
            card.isBordered = false
            card.setButtonType(.toggle)
            card.target = self
            card.action = #selector(selectTheme)
            card.setAccessibilityLabel("主题 · " + name)
            card.toolTip = name + " · " + Typography.label(Typography.preferredBody(Typography.themeKeys[i]))
            add(card, 26 + CGFloat(i) * span, 59, span - 8, 89)
            cards.append(card)
        }
        label("工具栏", 170)
        add(toolbar, 185, 162, 312, 31)
        toolbar.target = self
        toolbar.action = #selector(changeToolbar)
        toolbar.segmentDistribution = .fillEqually
        toolbar.setAccessibilityLabel("工具栏模式")
        line(210)
        label("正文字体", 232)
        add(body, 184, 225, 314, 29)
        label("代码字体", 272)
        add(code, 184, 265, 314, 29)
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
        label("行距", 355)
        add(spacing, 185, 347, 312, 31)
        spacing.target = self
        spacing.action = #selector(changeSpacing)
        spacing.segmentDistribution = .fillEqually
        spacing.setAccessibilityLabel("当前主题的行距")
        spacing.toolTip = "每个主题分别记住行距。选择「随主题」恢复默认。"
        add(sample, 28, 396, 468, 121)
        add(illustration, 28, 532, 118, 30)
        illustration.target = self
        illustration.action = #selector(changeIllustration)
        illustration.toolTip = "在空白页与目录留白处添一幅小景。移过或轻点目录下的画面，看看它如何回应。"
        add(motion, 179, 532, 124, 30)
        motion.target = self
        motion.action = #selector(changeMotion)
        motion.toolTip = "笔尖随光标游走，停笔时目录小景仍在流动。开启「减弱动态效果」时自动暂停。"
        add(cursor, 330, 532, 104, 30)
        add(pointerSample, 429, 532, 66, 30)
        pointerSample.setAccessibilityElement(false)
        cursor.target = self
        cursor.action = #selector(changeCursor)
        cursor.toolTip = "在正文中保留文字光标，指向章节和按钮时换成笔锋。增强对比度时使用系统指针。"
        add(hoverOutline, 28, 567, 118, 30)
        hoverOutline.target = self
        hoverOutline.action = #selector(changeHover)
        hoverOutline.toolTip = "收起目录后，移到短线上看前后标题。深色短线标出眼前的章节。点标题跳转，点书签留记。"
        add(music, 179, 567, 116, 30)
        music.target = self
        music.action = #selector(changeMusic)
        musicNote.font = .systemFont(ofSize: 11.5)
        musicNote.textColor = .secondaryLabelColor
        musicNote.maximumNumberOfLines = 2
        musicNote.lineBreakMode = .byWordWrapping
        add(musicNote, 290, 573, 208, 34)
        sync()
    }

    func refreshMusic() {
        music.state = Prefs.musicFollowing ? .on : .off
        music.isEnabled = MusicPulse.supported && (InkMotion.permitted || Prefs.musicFollowing)
        let tip = "收起目录后，页边刻度随 Mac 播放的声音起伏。切换应用也会继续。仅在本机分析，不使用麦克风，不保存音频。"
        let access = "如无响应，请在系统设置的「隐私与安全性」中允许墨页录制系统音频。"
        let note: String
        if !MusicPulse.supported {
            note = "随动需要 macOS 14.2 或更高版本"
        } else if !InkMotion.permitted {
            note = "已按系统辅助功能设置暂停随动"
        } else {
            switch MusicPulse.shared.state {
            case .stopped: note = Prefs.musicFollowing ? "页边刻度可见时继续" : "只分析系统声音，不保存音频"
            case .starting: note = "正在连接系统声音…"
            case .listening: note = "刻度随声起伏，切换应用也会继续"
            case .quiet: note = "暂未听到声音，请检查播放和权限"
            case .failed: note = "未能连接系统声音，请检查录制权限"
            }
        }
        musicNote.stringValue = note
        musicNote.toolTip = access
        music.toolTip = tip + access
        music.setAccessibilityHelp(note + "。" + tip + access)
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
    func refreshColors() {
        if let window {
            let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let colors = Palette(dark: dark, style: Prefs.theme)
            window.backgroundColor = colors.editor
        }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        refreshMusic()
        motion.isEnabled = InkMotion.permitted
        motion.setAccessibilityHelp(motion.isEnabled ? motion.toolTip : "已按系统辅助功能设置暂停动效")
        cursor.isEnabled = !contrast
        illustration.isEnabled = !contrast
        let note = "增强对比度已开启，暂时停用"
        cursor.setAccessibilityHelp(contrast ? note : cursor.toolTip)
        illustration.setAccessibilityHelp(contrast ? note : illustration.toolTip)
        pointerSample.needsDisplay = true
        sample.needsDisplay = true
        for card in cards {
            window?.invalidateCursorRects(for: card)
            card.needsDisplay = true
        }
    }
    func sync() {
        refreshColors()
        appearance.selectedSegment = Self.modes.firstIndex(of: Prefs.mode) ?? 0
        toolbar.selectedSegment = Prefs.elegant ? 0 : 1
        for (i, card) in cards.enumerated() {
            card.state = Prefs.theme == Typography.themeKeys[i] ? .on : .off
        }
        let pair = Typography(theme: Prefs.theme, body: Typography.auto, code: Typography.auto)
        for (menu, selection, normal) in [(body, Prefs.bodyFont, pair.body), (code, Prefs.codeFont, pair.code)] {
            menu.item(at: 0)?.title = "跟随主题 · " + Typography.label(normal, monospace: menu === code)
            let idx = menu.indexOfItem(withRepresentedObject: selection)
            menu.selectItem(at: idx < 0 ? 0 : idx)
        }
        mono.state = Prefs.mono ? .on : .off
        motion.state = Prefs.writingMotion ? .on : .off
        hoverOutline.state = Prefs.hoverOutline ? .on : .off
        cursor.state = Prefs.inkCursor ? .on : .off
        illustration.state = Prefs.showIllustration ? .on : .off
        spacing.selectedSegment = LineSpacing.allCases.firstIndex(of: Prefs.spacing(for: Prefs.page)) ?? 0
        stepper.integerValue = Int(Prefs.size)
        value.stringValue = "\(stepper.integerValue) pt"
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
    @objc private func changeHover() { Prefs.set("hoverOutline", hoverOutline.state == .on) }
    @objc private func changeMusic() { Prefs.set("musicFollowing", music.state == .on) }
    @objc private func changeMotion() { Prefs.set("writingMotion", motion.state == .on) }
    @objc private func changeCursor() { Prefs.set("inkCursor", cursor.state == .on) }
    @objc private func changeIllustration() { Prefs.set("showIllustration", illustration.state == .on) }
    @objc private func changeSpacing() {
        guard LineSpacing.allCases.indices.contains(spacing.selectedSegment) else { return }
        Prefs.set(Prefs.page.lineKey, LineSpacing.allCases[spacing.selectedSegment].rawValue)
    }
}

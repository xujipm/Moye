import AppKit

/// Keep the reference beside the document so the reader can try a command.
@MainActor final class ShortcutGuide: NSWindowController {
    private let surface = NSView(frame: NSRect(x: 0, y: 0, width: 574, height: 558))
    private var headings = [NSTextField]()
    private var labels = [NSTextField]()
    private var keys = [NSTextField]()
    private let rule = NSBox()
    private let sample = NSTextField(labelWithString: "在空行输入 / 选择格式。试试 /3x4 插入表格，或 /code swift 写一段代码。")
    init() {
        let panel = NSPanel(
            contentRect: surface.bounds, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.contentView = surface
        panel.title = "快捷键"
        panel.titlebarAppearsTransparent = true
        panel.isRestorable = false
        panel.isReleasedWhenClosed = false
        panel.tabbingMode = .disallowed
        #if INTEGRATION
            Integration.keepOffscreen(panel)
        #else
            panel.center()
        #endif
        func column(_ title: String, _ x: CGFloat, _ top: CGFloat, _ entries: [(String, String)]) {
            let heading = NSTextField(labelWithString: title)
            heading.frame = NSRect(x: x, y: top, width: 200, height: 22)
            headings.append(heading)
            surface.addSubview(heading)
            for (i, pair) in entries.enumerated() {
                let name = NSTextField(labelWithString: pair.0)
                let key = NSTextField(labelWithString: pair.1)
                let y = top - 29 - CGFloat(i) * 26
                name.frame = NSRect(x: x, y: y, width: 150, height: 21)
                name.font = .systemFont(ofSize: 13)
                key.frame = NSRect(x: x + 148, y: y, width: 88, height: 21)
                key.font = .systemFont(ofSize: 13, weight: .medium)
                key.alignment = .right
                surface.addSubview(name)
                surface.addSubview(key)
                labels.append(name)
                keys.append(key)
            }
        }
        column(
            "文稿", 26, 516,
            [
                ("新建与打开", "⌘N   ⌘O"), ("保存与另存为", "⌘S   ⇧⌘S"), ("查找与替换", "⌘F   ⌥⌘F"), ("下一处与上一处", "⌘G   ⇧⌘G"),
                ("导出 PDF 与 HTML", "⇧⌘P   ⇧⌘H"), ("导出 PNG 长图", "⇧⌘E"), ("设置", "⌘,"),
                ("新建标签页", "⌘T"), ("切换标签页", "⇧⌘[   ⇧⌘]"),
            ])
        column(
            "视图", 310, 516,
            [
                ("源码与双栏", "⌘1   ⌘2"), ("预览与即时渲染", "⌘3   ⌘4"), ("文稿目录", "⌥⌘O"), ("工具栏与状态栏", "⌥⌘T   ⌥⌘/"),
                ("前往章节", "⌥⌘J"), ("同步滚动", "⌥⌘S"), ("收窄与加宽正文", "⌥⌘[   ⌥⌘]"),
                ("专注书写", "⌥⌘I"),
            ])
        column(
            "排版", 26, 248,
            [
                ("粗体与斜体", "⌘B   ⌘I"), ("链接与图片", "⌘K   ⇧⌘I"), ("一至六级标题", "⌃⌘1–6"), ("恢复正文", "⌃⌘0"), ("任务列表", "⇧⌘L"),
                ("粘贴为纯文本", "⇧⌘V"),
            ])
        column(
            "表格与代码", 310, 248,
            [
                ("插入或编辑表格", "⇧⌘T"), ("下一格与上一格", "Tab    ⇧Tab"), ("下一行", "回车"), ("行内代码与代码块", "⌘E   ⇧⌘C"),
                ("复制当前行", "⌥⌘C"), ("复制整段代码", "⇧⌥⌘C"),
            ])
        rule.boxType = .separator
        rule.frame = NSRect(x: 28, y: 65, width: 518, height: 1)
        surface.addSubview(rule)
        sample.frame = NSRect(x: 26, y: 22, width: 524, height: 21)
        sample.font = .systemFont(ofSize: 12.5)
        sample.alignment = .center
        surface.addSubview(sample)
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    func restyle() {
        guard let window else { return }
        let palette = Palette(
            dark: window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, style: Prefs.theme)
        window.backgroundColor = palette.preview
        let type = Typography()
        for label in headings {
            label.textColor = palette.accent
            label.font = type.headline(palette.theme.literary ? 17 : 15)
        }
        for label in labels { label.textColor = palette.text }
        for label in keys { label.textColor = palette.detail }
        sample.textColor = palette.detail
    }
}

import AppKit

/// Both the native pages and the WebKit reader take their colors from here.
/// A standalone export includes the light palettes, even when written at night.
struct Palette {
    let dark: Bool
    let style: String
    let editor, preview, title, text, detail, accent, line, tint, inline, codePaper: NSColor
    let keyword, string, number, function, comment, removed: NSColor
    var symbol: NSColor { detail }
    var strong: NSColor { function }
    var code: NSColor { accent }
    var theme: PageTheme { PageTheme(rawValue: style) ?? .jade }
    var isInk: Bool { theme == .ink }
    /// The bound edge of each sheet is a little darker than the writing area.
    var margin: NSColor {
        switch theme {
        case .jade: return NSColor(hex: dark ? 0x121e1c : 0xe8f2ee)
        case .paper: return NSColor(hex: dark ? 0x1e1b18 : 0xf3ecdf)
        case .mono: return NSColor(hex: dark ? 0x14161a : 0xedeff2)
        case .ink: return NSColor(hex: dark ? 0x191e1c : 0xeeeee5)
        }
    }
    // The seal is used sparingly, on the caret, bookmark and current section.
    var seal: NSColor {
        switch theme {
        case .jade: return NSColor(hex: dark ? 0x83dacc : 0x087468)
        case .paper: return NSColor(hex: dark ? 0xf2ac9b : 0xa04436)
        case .mono: return NSColor(hex: dark ? 0xc1cee1 : 0x3a485a)
        case .ink: return NSColor(hex: dark ? 0xf49b82 : 0xa43827)
        }
    }
    var hairline: NSColor { detail.withAlphaComponent(dark ? 0.34 : 0.23) }
    var bookmark: NSColor {
        theme == .mono ? NSColor(hex: dark ? 0x99c8fc : 0x225f98) : seal
    }
    var section: NSColor {
        switch theme {
        case .mono: return NSColor(hex: dark ? 0xa6c8ef : 0x305981)
        case .paper: return NSColor(hex: dark ? 0xe4b889 : 0x824925)
        case .ink: return NSColor(hex: dark ? 0xa3d1bd : 0x2b6355)
        case .jade: return accent
        }
    }
    func headingInk(_ level: Int) -> NSColor {
        switch level {
        case 1, 2: return title
        case 3: return section
        case 4: return detail.blended(withFraction: 0.24, of: text)?.usingColorSpace(.sRGB) ?? detail
        case 5: return accent
        default: return detail
        }
    }
    var hover: NSColor { accent.withAlphaComponent(dark ? 0.10 : 0.055) }
    var selected: NSColor { accent.withAlphaComponent(dark ? 0.17 : 0.095) }
    var lineWash: NSColor { accent.withAlphaComponent(dark ? 0.083 : 0.054) }
    init(dark: Bool, style: String) {
        self.dark = dark
        self.style = style
        // Page colors go from background to ink. Each syntax color is checked
        // on the source page as well as on the slightly tinted code block.
        let page:
            (
                editor: Int, preview: Int, title: Int, text: Int, detail: Int, accent: Int, line: Int, tint: Int,
                inline: Int, codePaper: Int
            )
        let syntax: (keyword: Int, string: Int, number: Int, function: Int, comment: Int, removed: Int)
        switch (style, dark) {
        case ("ink", false):
            page = (
                0xf4f3ed, 0xfcfbf6, 0x1d2926, 0x303b37, 0x58635d, 0x305f54, 0xdcded5, 0xefefe7, 0xe9ede4, 0xf2f2ea
            )
            syntax = (0x844733, 0x356048, 0x825424, 0x385a72, 0x61685c, 0xa23829)
        case ("ink", true):
            page = (
                0x1c2120, 0x222826, 0xf8f3e5, 0xe6e5d9, 0xb2bdb3, 0xa0cfba, 0x434d46, 0x303833, 0x36433c, 0x2b332e
            )
            syntax = (0xf3ab90, 0xb7d39f, 0xedc891, 0xa5c9dd, 0xb1bbac, 0xfba391)
        case ("paper", false):
            page = (
                0xf8f2e8, 0xfffbf3, 0x3f2a20, 0x49372b, 0x715644, 0x8a442b, 0xe1d2bf, 0xf7ecdb, 0xf4e6cf, 0xf8efe1
            )
            syntax = (0x933b2b, 0x476038, 0x845018, 0x445c79, 0x71604f, 0xa1332c)
        case ("paper", true):
            page = (
                0x221f1b, 0x29241f, 0xfff2de, 0xeee3d2, 0xc4b39b, 0xeeb58e, 0x504439, 0x382f27, 0x43362b, 0x342e27
            )
            syntax = (0xf0b090, 0xbed295, 0xe8c088, 0xa9c8e3, 0xb9aa94, 0xf6a197)
        case ("mono", false):
            page = (
                0xf4f5f7, 0xfdfdfd, 0x1f252d, 0x2e343c, 0x545e6a, 0x3d536f, 0xdce0e5, 0xeff1f4, 0xe6ebf0, 0xf2f4f6
            )
            syntax = (0x644575, 0x285e51, 0x844823, 0x32517d, 0x5d6570, 0xa43646)
        case ("mono", true):
            page = (
                0x17191d, 0x1c1f24, 0xf2f4f7, 0xdfe3e9, 0xb3bdca, 0xb3cbee, 0x3c424c, 0x262c34, 0x303a48, 0x242930
            )
            syntax = (0xd6afde, 0xa8d3bc, 0xe7bd98, 0xacc5f0, 0xa1a9b7, 0xf0a5ab)
        case (_, true):
            page = (
                0x162220, 0x192927, 0xebfaf5, 0xdcece7, 0xaac7be, 0x93dbcc, 0x37534e, 0x213b36, 0x294740, 0x1f3531
            )
            syntax = (0xd4afe8, 0xa2d9ae, 0xf2bd8b, 0x97c9eb, 0xa3bab2, 0xffafa5)
        default:
            page = (
                0xeff7f4, 0xfbfffd, 0x153932, 0x263d37, 0x48665f, 0x09655c, 0xd1e6df, 0xe7f4ee, 0xdcf0e9, 0xedf6f3
            )
            syntax = (0x654980, 0x1b6249, 0x865020, 0x305b82, 0x516861, 0xa43f40)
        }
        editor = NSColor(hex: page.editor)
        preview = NSColor(hex: page.preview)
        title = NSColor(hex: page.title)
        text = NSColor(hex: page.text)
        detail = NSColor(hex: page.detail)
        accent = NSColor(hex: page.accent)
        line = NSColor(hex: page.line)
        tint = NSColor(hex: page.tint)
        inline = NSColor(hex: page.inline)
        codePaper = NSColor(hex: page.codePaper)
        keyword = NSColor(hex: syntax.keyword)
        string = NSColor(hex: syntax.string)
        number = NSColor(hex: syntax.number)
        function = NSColor(hex: syntax.function)
        comment = NSColor(hex: syntax.comment)
        removed = NSColor(hex: syntax.removed)
    }
    var variables: [(String, NSColor)] {
        [
            ("paper", preview), ("title", title), ("ink", text), ("muted", detail), ("accent", accent),
            ("line", line), ("tint", tint), ("inline", inline), ("code", codePaper), ("codeInk", text),
            ("keyword", keyword), ("string", string), ("number", number), ("function", function),
            ("comment", comment), ("removed", removed), ("seal", seal),
            ("section", section), ("subhead", headingInk(4)),
        ]
    }
    static let css: String = {
        var css = ""
        for dark in [false, true] {
            if dark { css += "@media screen {\n" }
            for name in Typography.themeKeys {
                let palette = Palette(dark: dark, style: name)
                let selector = name == "jade" ? ":root" : ":root[data-theme=\"\(name)\"]"
                var declarations = palette.variables.map { key, color -> String in
                    let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map {
                        String(format: "%02x", Int(round($0 * 255)))
                    }.joined()
                    return "--\(key):#\(rgb)"
                }.joined(separator: ";")
                if !dark {
                    let page = palette.theme
                    let radius = page.radius
                    declarations += ";--block-r:\(radius.block)px;--tag-r:\(radius.tag)px;--task-r:\(radius.task)em"
                    for level in 1...6 { declarations += ";--h\(level):\(page.headingScale(level))rem" }
                    declarations += ";--tracking:\(page.heading.tracking)em;--rule-inset:\(page.ruleInset * 100)%"
                }
                css += selector + (dark ? "[data-dark=\"true\"]" : "") + "{" + declarations + "}\n"
            }
            if dark { css += "}\n" }
        }
        return css
    }()
}

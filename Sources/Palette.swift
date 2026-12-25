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
        case ("paper", false):
            page = (
                0xf9f5ec, 0xfffbf3, 0x392c21, 0x4a3d31, 0x75604c, 0x94502e, 0xe6dccc, 0xf8efdf, 0xf4ead7, 0xf7f1e6
            )
            syntax = (0x93432e, 0x47633d, 0x86501e, 0x445c79, 0x766655, 0xa7382d)
        case ("paper", true):
            page = (
                0x221f1b, 0x29241f, 0xfff2de, 0xeee3d2, 0xc4b39b, 0xeeb58e, 0x504439, 0x382f27, 0x43362b, 0x342e27
            )
            syntax = (0xf0b090, 0xbed295, 0xe8c088, 0xa9c8e3, 0xb9aa94, 0xf6a197)
        case ("mono", false):
            page = (
                0xf7f7f8, 0xfefefe, 0x202126, 0x303137, 0x60646b, 0x474f5c, 0xe1e2e5, 0xf2f3f5, 0xedeff2, 0xf4f5f7
            )
            syntax = (0x73477e, 0x326454, 0x855029, 0x3d5785, 0x626973, 0xa43646)
        case ("mono", true):
            page = (
                0x18191c, 0x1e1f22, 0xf5f5f7, 0xe4e5e8, 0xb1b5be, 0xc8cfdb, 0x3f4249, 0x2a2d32, 0x343740, 0x25272c
            )
            syntax = (0xd6afde, 0xa8d3bc, 0xe7bd98, 0xacc5f0, 0xa1a9b7, 0xf0a5ab)
        case (_, true):
            page = (
                0x161f1e, 0x1a2523, 0xeef8f4, 0xdce9e4, 0xacc1b9, 0x86cfbb, 0x364b45, 0x233631, 0x2b403a, 0x21302d
            )
            syntax = (0xd4afe8, 0xa2d9ae, 0xf2bd8b, 0x97c9eb, 0xa3bab2, 0xffafa5)
        default:
            page = (
                0xf5f9f8, 0xfdfffe, 0x17332e, 0x253933, 0x516d66, 0x116f62, 0xd9e6e0, 0xeef6f2, 0xe8f2ee, 0xf1f7f4
            )
            syntax = (0x774987, 0x216447, 0x895023, 0x315b8b, 0x576e66, 0xa43f40)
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
            ("comment", comment), ("removed", removed),
        ]
    }
    static let css: String = {
        var css = ""
        for dark in [false, true] {
            if dark { css += "@media screen {\n" }
            for name in Typography.themeKeys {
                let palette = Palette(dark: dark, style: name)
                let selector = name == "jade" ? ":root" : ":root[data-theme=\"\(name)\"]"
                let declarations = palette.variables.map { key, color -> String in
                    let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map {
                        String(format: "%02x", Int(round($0 * 255)))
                    }.joined()
                    return "--\(key):#\(rgb)"
                }.joined(separator: ";")
                css += selector + (dark ? "[data-dark=\"true\"]" : "") + "{" + declarations + "}\n"
            }
            if dark { css += "}\n" }
        }
        return css
    }()
}

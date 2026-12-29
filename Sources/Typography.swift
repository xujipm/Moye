import AppKit

/// "auto" is a preference, not a concrete face: switching themes changes
/// the pairing until the reader explicitly selects an installed font.
struct Typography {
    static let themeKeys = PageTheme.allCases.map(\.rawValue)
    static let themeNames = PageTheme.allCases.map(\.name)
    static let defaultTheme = "ink"
    static let labels = [
        "PingFang SC": "苹方", "Songti SC": "宋体", "Kaiti SC": "楷体",
        "Hiragino Sans GB": "冬青黑体", "system": "系统字体",
    ]
    static let system = "system"
    static let auto = "auto"
    let body: String
    let code: String
    let heading: String
    init(theme: String = Prefs.theme, body: String = Prefs.bodyFont, code: String = Prefs.codeFont) {
        let chosen = body == Self.auto ? Self.preferredBody(theme) : body
        let mono = code == Self.auto ? Self.preferredCode(theme) : code
        self.body = chosen == Self.system || NSFont(name: chosen, size: 14) != nil ? chosen : Self.system
        heading =
            theme == "ink" && body == Self.auto && NSFont(name: "Kaiti SC", size: 14) != nil
            ? "Kaiti SC" : self.body
        self.code = mono == Self.system || NSFont(name: mono, size: 14)?.isFixedPitch == true ? mono : Self.system
    }
    static func preferredBody(_ theme: String) -> String {
        switch theme {
        case "ink", "paper": return "Songti SC"
        case "mono": return system
        default: return "PingFang SC"
        }
    }
    static func preferredCode(_ theme: String) -> String { ["paper", "ink"].contains(theme) ? "Menlo" : system }
    func headline(_ size: CGFloat, weight: NSFont.Weight = .semibold) -> NSFont {
        if heading != body, let font = NSFont(name: heading, size: size) {
            if weight >= .medium, let bold = NSFont(name: "STKaitiSC-Bold", size: size) { return bold }
            return font
        }
        return prose(size, weight: weight)
    }
    static func label(_ family: String, monospace: Bool = false) -> String {
        if monospace && family == system { return "系统等宽" }
        return labels[family] ?? family
    }
    func prose(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if body == Self.system { return .systemFont(ofSize: size, weight: weight) }
        if body == "PingFang SC" {
            let face = weight >= .semibold ? "Semibold" : weight >= .medium ? "Medium" : "Regular"
            if let f = NSFont(name: "PingFangSC-" + face, size: size) { return f }
        }
        if body == "Songti SC", weight >= .medium, let f = NSFont(name: "STSongti-SC-Bold", size: size) { return f }
        guard let font = NSFont(name: body, size: size) else { return .systemFont(ofSize: size, weight: weight) }
        if weight >= .semibold,
            let bold = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.bold), size: size)
        {
            return bold
        }
        return font
    }
    func fixed(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        guard code != Self.system, let font = NSFont(name: code, size: size) else {
            return .monospacedSystemFont(ofSize: size, weight: weight)
        }
        if weight >= .semibold,
            let bold = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.bold), size: size)
        {
            return bold
        }
        return font
    }
}

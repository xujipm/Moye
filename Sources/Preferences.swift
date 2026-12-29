import AppKit

enum Prefs {
    static let defaults = UserDefaults.standard
    static func register() {
        defaults.register(defaults: LayoutPreferences.initial)
        defaults.register(defaults: [
            "rememberReading": true, "hoverOutline": true, "musicFollowing": false,
            "toolbarMode": "elegant", "bodyFont": "auto", "codeFont": "auto",
            "theme": Typography.defaultTheme, "mode": "system", "size": 16, "mono": true, "sync": true,
            "remote": false, "css": "", "inkCursor": true, "showIllustration": true, "writingMotion": true,
        ])
    }
    static var size: CGFloat { CGFloat(max(11, min(32, defaults.integer(forKey: "size")))) }
    static var mode: String { defaults.string(forKey: "mode") ?? "system" }
    static var theme: String {
        guard let key = defaults.string(forKey: "theme"), Typography.themeKeys.contains(key) else {
            return Typography.defaultTheme
        }
        return key
    }
    static var inkCursor: Bool { defaults.bool(forKey: "inkCursor") }
    static var hoverOutline: Bool { defaults.bool(forKey: "hoverOutline") }
    static var musicFollowing: Bool { defaults.bool(forKey: "musicFollowing") }
    static var writingMotion: Bool { defaults.bool(forKey: "writingMotion") }
    static var showIllustration: Bool { defaults.bool(forKey: "showIllustration") }
    static var page: PageTheme { PageTheme(rawValue: theme) ?? .ink }
    static func spacing(for page: PageTheme) -> LineSpacing {
        defaults.string(forKey: page.lineKey).flatMap(LineSpacing.init(rawValue:)) ?? .automatic
    }
    static var bodyFont: String { defaults.string(forKey: "bodyFont") ?? "auto" }
    static var codeFont: String { defaults.string(forKey: "codeFont") ?? "auto" }
    static var elegant: Bool { defaults.string(forKey: "toolbarMode") != "quick" }
    static var sync: Bool { defaults.bool(forKey: "sync") }
    static var mono: Bool { defaults.bool(forKey: "mono") }
    static var remote: Bool { defaults.bool(forKey: "remote") }
    static var css: String { defaults.string(forKey: "css") ?? "" }
    @MainActor static func appearance() {
        switch mode {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    @MainActor static func set(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        if key == "mode" { appearance() }
        for window in NSApp.windows {
            if let guide = window.windowController as? ShortcutGuide {
                guide.restyle()
                continue
            }
            guard let w = window.windowController as? Workspace else { continue }
            if key == "toolbarMode" {
                w.installToolbar()
            } else if key == "sync" {
                w.scrollJob?.cancel()
                w.scrollJob = nil
                w.readingPosition = nil
                w.preview.setSync(sync)
                if sync && w.mode == 1 { w.alignPreviewToEditor() }
                w.refreshStatus()
            } else if key == "hoverOutline" || key == "musicFollowing" {
                w.chapterStrip.arrange()
            } else if key == "writingMotion" {
                w.motionPreferenceChanged()
            } else if key == "inkCursor" {
                w.refreshPointers()
            } else if key == "showIllustration" {
                w.sidebar.layoutScene()
                w.outlineDivider.needsDisplay = true
                w.divider.needsDisplay = true
                w.toc.setNeedsDisplay(w.toc.visibleRect)
                w.writer.setNeedsDisplay(w.writer.visibleRect)
            } else {
                w.restyle()
            }
        }
        if key == "musicFollowing" { MusicPulse.shared.refresh() }
        (NSApp.delegate as? ApplicationDelegate)?.preferences?.sync()
    }
}

extension Workspace {
    func refreshPointers() {
        window?.discardCursorRects()
        window?.resetCursorRects()
        preview.refreshPointer()
    }
}

final class Background: NSView {
    var onAppearance: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearance?()
    }
}

func symbol(_ name: String, _ title: String) -> NSImage {
    NSImage(systemSymbolName: name, accessibilityDescription: title) ?? NSImage(
        systemSymbolName: "ellipsis", accessibilityDescription: title)!
}

extension NSMenu {
    @discardableResult func command(
        _ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
        target: AnyObject? = nil, tag: Int = 0
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = target
        item.tag = tag
        addItem(item)
        return item
    }
    func divider() { addItem(.separator()) }
    func sub(_ title: String) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        addItem(item)
        return menu
    }
}

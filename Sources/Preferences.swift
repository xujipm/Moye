import AppKit

enum Prefs {
    static let defaults = UserDefaults.standard
    static func register() {
        defaults.register(defaults: LayoutPreferences.initial)
        defaults.register(defaults: [
            "rememberReading": true,
            "toolbarMode": "elegant", "bodyFont": "auto", "codeFont": "auto",
            "theme": "jade", "mode": "system", "size": 16, "mono": true, "sync": true, "remote": false, "css": "",

        ])
    }
    static var size: CGFloat { CGFloat(max(11, min(32, defaults.integer(forKey: "size")))) }
    static var mode: String { defaults.string(forKey: "mode") ?? "system" }
    static var theme: String { defaults.string(forKey: "theme") ?? "jade" }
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
            if key == "toolbarMode" { w.installToolbar() } else { w.restyle() }
        }
        (NSApp.delegate as? ApplicationDelegate)?.preferences?.sync()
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

import AppKit

/// The outline and the document use the same text field and native input
/// method. Draw one quiet outline around a group, not a bezel per button.
@MainActor final class SearchField: NSView, NSTextFieldDelegate {
    let input = NSTextField()
    private let clear = NSButton()
    private let icon = NSImageView()
    var onChange: (() -> Void)?
    var onSubmit: ((Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onFocus: (() -> Void)?
    private let hint: String
    private let enclosed: Bool
    var stringValue: String {
        get { input.stringValue }
        set {
            input.stringValue = newValue
            refresh()
        }
    }
    var hasFocus: Bool { input.currentEditor() != nil }
    init(_ prompt: String, icon name: String = "magnifyingglass", enclosed: Bool = false) {
        hint = prompt
        self.enclosed = enclosed
        super.init(frame: .zero)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.font = .systemFont(ofSize: 13)
        input.usesSingleLineMode = true
        input.lineBreakMode = .byClipping
        input.cell?.isScrollable = true
        input.delegate = self
        input.setAccessibilityLabel(prompt)
        icon.image = symbol(name, prompt).withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        clear.title = ""
        clear.isBordered = false
        clear.imagePosition = .imageOnly
        clear.image = symbol("xmark.circle.fill", "清空").withSymbolConfiguration(
            .init(pointSize: 11, weight: .regular))
        clear.target = self
        clear.action = #selector(clearValue)
        clear.refusesFirstResponder = true
        clear.toolTip = "清空"
        clear.setAccessibilityLabel("清空" + prompt)
        clear.contentTintColor = .tertiaryLabelColor
        for view in [input, icon, clear] { addSubview(view) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func refresh() {
        clear.isHidden = stringValue.isEmpty
        input.placeholderAttributedString = NSAttributedString(
            string: hint,
            attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12.5)])
        icon.contentTintColor =
            hasFocus ? (window?.windowController as? Workspace)?.palette.accent : .secondaryLabelColor
        needsLayout = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let left: CGFloat = enclosed ? 9 : 2
        let mid = bounds.midY
        icon.frame = NSRect(x: left, y: mid - 8, width: 16, height: 16)
        clear.frame = NSRect(x: bounds.width - 22 - (enclosed ? 3 : 0), y: mid - 10, width: 20, height: 20)
        let height = input.fittingSize.height
        let end = clear.isHidden ? bounds.width - 5 : clear.frame.minX - 1
        input.frame = NSRect(
            x: left + 21, y: floor(mid - height / 2), width: max(1, end - left - 21), height: height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard enclosed else { return }
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor.labelColor.withAlphaComponent(0.048).setFill()
        box.fill()
        if hasFocus, let w = window?.windowController as? Workspace {
            w.palette.accent.withAlphaComponent(0.38).setStroke()
            box.stroke()
        }
    }
    func focus() {
        window?.makeFirstResponder(input)
        input.selectText(nil)
        refresh()
    }
    @objc func clearValue() {
        stringValue = ""
        focus()
        onChange?()
    }
    override func mouseDown(with event: NSEvent) { focus() }
    func controlTextDidBeginEditing(_ obj: Notification) {
        if let editor = input.currentEditor() as? NSTextView {
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
        }
        refresh()
        onFocus?()
    }
    func controlTextDidChange(_ obj: Notification) {
        refresh()
        if (input.currentEditor() as? NSTextView)?.hasMarkedText() != true { onChange?() }
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        refresh()
        onFocus?()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch action {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            onSubmit?(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
        case #selector(NSResponder.cancelOperation(_:)): onCancel?()
        default: return false
        }
        return true
    }
}

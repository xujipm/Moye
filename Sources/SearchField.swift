import AppKit

/// The outline and the document use the same text field and native input
/// method. Draw one quiet outline around a group, not a bezel per button.
@MainActor final class SearchField: NSView, NSTextFieldDelegate {
    let input = NSTextField()
    private let clear = InkButton()
    private let icon = NSImageView()
    var onChange: (() -> Void)?
    var onSubmit: ((Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onFocus: (() -> Void)?
    var onReveal: (() -> Void)?
    var onNavigate: ((Int) -> Void)?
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
        icon.isHidden = enclosed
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
        let palette = (window?.windowController as? Workspace)?.palette
        let detail = palette?.detail ?? .secondaryLabelColor
        input.textColor = palette?.text ?? .labelColor
        clear.contentTintColor = detail
        input.placeholderAttributedString = NSAttributedString(
            string: hint,
            attributes: [.foregroundColor: detail, .font: NSFont.systemFont(ofSize: 12.5)])
        icon.contentTintColor = hasFocus ? palette?.accent ?? detail : detail
        needsLayout = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let left: CGFloat = 2
        let mid = bounds.midY
        icon.frame = NSRect(x: left, y: mid - 8, width: 16, height: 16)
        clear.frame = NSRect(x: bounds.width - 22 - (enclosed ? 3 : 0), y: mid - 10, width: 20, height: 20)
        let height = input.fittingSize.height
        let end = clear.isHidden ? bounds.width - 5 : clear.frame.minX - 1
        let start = enclosed ? left : left + 21
        input.frame = NSRect(
            x: start, y: floor(mid - height / 2), width: max(1, end - start), height: height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard enclosed else { return }
        let palette = (window?.windowController as? Workspace)?.palette
        guard hasFocus, let palette else { return }
        palette.accent.withAlphaComponent(0.72).setFill()
        NSRect(x: 1, y: 0, width: max(0, bounds.width - 2), height: 1).fill()
    }
    func focus() {
        onReveal?()
        window?.makeFirstResponder(input)
        input.selectText(nil)
        refresh()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .iBeam)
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
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            guard let onNavigate else { return false }
            onNavigate(action == #selector(NSResponder.moveUp(_:)) ? -1 : 1)
        default: return false
        }
        return true
    }
}

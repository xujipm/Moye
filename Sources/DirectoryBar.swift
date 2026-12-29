import AppKit

/// Native buttons keep their own focus, keyboard access and tooltips. Move
/// the same controls back to the sheet when the title bar isn't available.
final class DirectoryBar: NSView {
    let toggle: PageButton
    private var preferredWidth: CGFloat = 64
    override var intrinsicContentSize: NSSize { NSSize(width: preferredWidth, height: 28) }

    init(_ button: PageButton) {
        toggle = button
        super.init(frame: button.frame)
        addSubview(toggle)
        setAccessibilityRole(.group)
        setAccessibilityLabel("目录")
    }
    required init?(coder: NSCoder) { fatalError() }

    func arrange(_ owner: Workspace, embedded: Bool, search: Bool) {
        let fold = !owner.foldAll.isHidden
        let width: CGFloat = !embedded ? 64 : search ? 168 : fold ? 120 : 92
        if preferredWidth != width {
            preferredWidth = width
            invalidateIntrinsicContentSize()
            frame.size.width = width
        }
        let h = max(22, bounds.height)
        toggle.frame = NSRect(x: 0, y: 0, width: 64, height: h)
        toggle.isHidden = embedded && search
        guard embedded else { return }
        owner.outlineFind.frame = NSRect(x: search ? 0 : 64, y: 0, width: 28, height: h)
        owner.foldAll.frame = NSRect(x: 92, y: 0, width: 28, height: h)
        owner.outlineSearch.frame = NSRect(x: 28, y: 0, width: 140, height: h)
    }
}

extension Workspace {
    var directoryBar: DirectoryBar? { outlineButton?.view as? DirectoryBar }

    func arrangeDirectory() {
        let search = !outlineSearch.isHidden
        let bar = directoryBar
        let compact = bar != nil && window?.toolbar?.isVisible == true && !sidebar.isHidden
        let target: NSView
        if compact, let bar { target = bar } else { target = sidebar }
        let changing = outlineFind.superview !== target
        let refocus = changing && outlineSearch.hasFocus
        if changing {
            for control: NSView in [outlineFind, foldAll, outlineSearch] {
                control.removeFromSuperview()
                control.autoresizingMask = []
                target.addSubview(control)
            }
        }
        if outlineTitle.isHidden != (compact || search) {
            outlineTitle.isHidden = compact || search
            sidebar.needsDisplay = true
        }
        bar?.arrange(self, embedded: compact, search: search)
        let width = sidebar.bounds.width
        let height = sidebar.bounds.height
        if !compact {
            let x = search ? 12 : width - (foldAll.isHidden ? 42 : 71)
            outlineFind.frame = NSRect(x: x, y: height - 42, width: 28, height: 28)
            foldAll.frame = NSRect(x: width - 42, y: height - 42, width: 28, height: 28)
            outlineSearch.frame = NSRect(x: 43, y: height - 43, width: max(80, width - 60), height: 30)
            outlineTitle.frame = NSRect(x: 18, y: height - 44, width: max(42, x - 21), height: 32)
        }
        let top: CGFloat = compact ? 14 : 60
        let area = NSRect(x: 0, y: 9, width: max(1, width - 5), height: max(1, height - top - 9))
        if outlineScroll.frame != area { outlineScroll.frame = area }
        // AppKit otherwise preserves the column's initial unused width as
        // the outline grows, making titles fade well before the fold.
        if let column = toc.tableColumns.first, abs(column.width - outlineScroll.contentSize.width) > 0.5 {
            toc.sizeLastColumnToFit()
        }
        outlineRail.place(over: outlineScroll)
        measureOutlineRail()
        emptyOutline.frame = NSRect(x: 12, y: height - top - 49, width: max(1, width - 24), height: 38)
        if refocus && search { outlineSearch.focus() }
    }
}

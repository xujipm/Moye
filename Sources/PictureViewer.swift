import AppKit

extension Workspace {
    func showPicture(line: Int) {
        guard let window, window.attachedSheet == nil, viewer == nil, let (_, photo) = picture(line: line) else {
            return
        }
        let viewer = PictureViewer(photo, parent: window)
        self.viewer = viewer
        viewer.show(in: window) { [weak self] in self?.viewer = nil }
    }
}

/// A separate viewing scale never edits the image or the Markdown reference.
@MainActor final class PictureViewer: NSObject {
    let panel: NSPanel
    let scroll = NSScrollView()
    let canvas = NSView()
    let picture = NSImageView()
    let slider = NSSlider(value: 1, minValue: 0.01, maxValue: 3, target: nil, action: nil)
    let percent = NSTextField(labelWithString: "")
    let photo: LivePhoto

    init(_ photo: LivePhoto, parent: NSWindow) {
        self.photo = photo
        let w = min(980, max(610, parent.frame.width - 60))
        let h = min(740, max(330, parent.frame.height - 110))
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled],
            backing: .buffered, defer: false)
        super.init()
        panel.title = photo.url.lastPathComponent
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        #if INTEGRATION
            Integration.keepOffscreen(panel)
        #endif
        let root = SheetSurface(frame: panel.contentView!.bounds)
        let colors = (parent.windowController as? Workspace)?.palette
        root.color = colors?.preview ?? .windowBackgroundColor
        panel.contentView = root
        scroll.frame = NSRect(x: 0, y: 60, width: w, height: h - 60)
        scroll.backgroundColor = colors?.editor ?? .underPageBackgroundColor
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = canvas
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.setAccessibilityLabel(panel.title)
        canvas.addSubview(picture)
        root.addSubview(scroll)
        let fit = NSButton(title: "适合窗口", target: self, action: #selector(fit))
        let actual = NSButton(title: "原始尺寸", target: self, action: #selector(actual))
        let done = NSButton(title: "完成", target: self, action: #selector(close))
        done.keyEquivalent = "\u{1b}"
        fit.frame = NSRect(x: 12, y: 13, width: 102, height: 34)
        actual.frame = NSRect(x: 114, y: 13, width: 102, height: 34)
        slider.frame = NSRect(x: 231, y: 19, width: w - 425, height: 22)
        slider.target = self
        slider.action = #selector(zoom)
        slider.setAccessibilityLabel("查看缩放比例")
        slider.isContinuous = true
        percent.frame = NSRect(x: w - 184, y: 18, width: 67, height: 22)
        percent.alignment = .center
        percent.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        done.frame = NSRect(x: w - 107, y: 13, width: 95, height: 34)
        for item: NSView in [fit, actual, slider, percent, done] { root.addSubview(item) }
    }
    func show(in parent: NSWindow, finished: @escaping () -> Void) {
        parent.beginSheet(panel) { _ in finished() }
        fit()
        Task { [weak self, url = photo.url] in
            let bitmap = await ThumbnailLoader.shared.load(url, maximum: 4096)
            guard let self, self.panel.sheetParent != nil else { return }
            if let bitmap {
                self.picture.image = NSImage(cgImage: bitmap, size: self.photo.size)
            } else {
                self.percent.stringValue = "无法打开图片"
            }
        }
    }
    @objc func close() { panel.sheetParent?.endSheet(panel) }
    @objc func fit() {
        let size = scroll.contentSize
        let scale = min(1, (size.width - 32) / photo.size.width, (size.height - 32) / photo.size.height)
        slider.minValue = min(scale, 0.05)
        slider.doubleValue = scale
        zoom()
    }
    @objc func actual() {
        slider.doubleValue = 1
        zoom()
    }
    @objc func zoom() {
        let scale = CGFloat(slider.doubleValue)
        let view = scroll.contentSize
        let width = max(1, round(photo.size.width * scale))
        let height = max(1, round(photo.size.height * scale))
        let content = NSSize(width: max(view.width, width), height: max(view.height, height))
        canvas.setFrameSize(content)
        picture.frame = NSRect(
            x: (content.width - width) / 2, y: (content.height - height) / 2,
            width: width, height: height)
        scroll.contentView.scroll(
            to: NSPoint(x: (content.width - view.width) / 2, y: (content.height - view.height) / 2))
        scroll.reflectScrolledClipView(scroll.contentView)
        percent.stringValue = "\(Int(round(scale * 100)))%"
    }
}

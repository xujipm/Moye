import AppKit

/// A single row on the save sheet. Its state is local until a file has
/// actually been written. Artwork can be chosen independently of the editor.
@MainActor final class ExportFooterPicker: NSView {
    static let choices: [PageTheme?] = [nil, .ink, .jade, .paper, .mono]
    private(set) var selection: PageTheme?
    private var buttons: [Sample] = []

    init(selection: PageTheme?) {
        self.selection = selection
        super.init(frame: CGRect(x: 0, y: 0, width: 438, height: 84))
        let label = NSTextField(labelWithString: "页尾")
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.frame = CGRect(x: 3, y: 41, width: 38, height: 19)
        addSubview(label)
        for (index, choice) in Self.choices.enumerated() {
            let button = Sample(frame: CGRect(x: 46 + 78 * index, y: 6, width: 76, height: 72))
            button.setButtonType(.radio)
            button.tag = index
            button.isBordered = false
            button.title = choice?.sceneTitle ?? "留白"
            button.setAccessibilityLabel("页尾，" + button.title)
            button.toolTip = choice?.sceneName ?? "只保留文稿"
            button.art = choice
            button.target = self
            button.action = #selector(pick(_:))
            button.state = choice == selection ? .on : .off
            buttons.append(button)
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pick(_ sender: NSButton) {
        selection = Self.choices[sender.tag]
        for button in buttons {
            button.state = button === sender ? .on : .off
            button.needsDisplay = true
        }
    }

    private final class Sample: InkButton {
        var art: PageTheme?

        override func draw(_ dirtyRect: NSRect) {
            let chosen = state == .on
            let face = Palette(dark: false, style: (art ?? Prefs.page).rawValue)
            let accent = Palette(
                dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                style: Prefs.page.rawValue
            ).section
            let box = CGRect(x: 3, y: isFlipped ? 6 : 26, width: bounds.width - 6, height: 40)
            let tile = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
            face.preview.setFill()
            tile.fill()
            if art != nil, let illustration = InkArt.image(for: face) {
                let w = box.width - 5
                let h = w * illustration.size.height / illustration.size.width
                let rect = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
                illustration.draw(
                    in: rect, from: .zero, operation: .sourceOver, fraction: 0.9, respectFlipped: true,
                    hints: [.interpolation: NSImageInterpolation.high.rawValue])
            }
            tile.lineWidth = chosen ? 1.5 : 0.7
            (chosen || hovering ? accent : .separatorColor).setStroke()
            tile.stroke()
            let caption = CGRect(x: 0, y: isFlipped ? 49 : 3, width: bounds.width, height: 20)
            _ = ChromeText.draw(
                title, in: caption, font: .systemFont(ofSize: 12, weight: chosen ? .semibold : .regular),
                color: chosen ? accent : .labelColor, alignment: .center)
        }
    }
}

/// Artwork is always the original, light-paper version. Window contrast,
/// animation and sidebar visibility do not change an explicit export choice.
struct FooterArtwork {
    let image: CGImage
    let theme: PageTheme

    static func load(_ theme: PageTheme?) async throws -> FooterArtwork? {
        guard let theme else { return nil }
        guard let image = await ThumbnailLoader.shared.load(Asset.url(theme.illustration), maximum: 640)
        else { throw CocoaError(.fileReadUnknown) }
        return FooterArtwork(image: image, theme: theme)
    }

    func draw(in context: CGContext, width: CGFloat, clearance: CGFloat, last: Bool) {
        guard clearance >= 24 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if !last {
            let colors = Palette(dark: false, style: theme.rawValue)
            let center = CGPoint(x: width * 0.5, y: min(23, clearance * 0.5))
            colors.drawEmblem(in: context, at: center, scale: 1.08, strength: 0.72)
            context.setFillColor(colors.detail.withAlphaComponent(0.44).cgColor)
            for side: CGFloat in [-1, 1] {
                context.move(to: CGPoint(x: center.x + side * 12, y: center.y + 0.37))
                context.addLine(to: CGPoint(x: center.x + side * 51, y: center.y))
                context.addLine(to: CGPoint(x: center.x + side * 12, y: center.y - 0.37))
                context.closePath()
                context.fillPath()
            }
            return
        }
        let available = min(clearance, 176)
        let h = floor(available * 0.60)
        let w = h * CGFloat(image.width) / CGFloat(image.height)
        let box = CGRect(x: (width - w) / 2, y: floor((available - h) / 2), width: w, height: h)
        context.setAlpha(theme == .mono ? 0.56 : 0.78)
        context.interpolationQuality = .high
        context.draw(image, in: box)
    }
}

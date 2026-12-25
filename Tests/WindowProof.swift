import AppKit
import WebKit

/// Render the test fixture from our own AppKit hierarchy and WebKit snapshot.
/// Only compiled into the integration harness.
extension Integration {
    private static func proofRetina(_ rep: NSBitmapImageRep, for file: URL) throws {
        guard ProcessInfo.processInfo.environment["MOYE_RETINA"] == "1" else { return }
        let folder = file.deletingLastPathComponent().appendingPathComponent("retina", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(
            to: folder.appendingPathComponent(file.lastPathComponent))
    }
    static func proofPanel(_ panel: NSWindow, to file: URL, withFrame: Bool = false) throws {
        guard let view = withFrame ? panel.contentView?.superview : panel.contentView,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try proofRetina(rep, for: file)
        let thumb = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: thumb)
        NSColor.windowBackgroundColor.setFill()
        view.bounds.fill()
        rep.draw(in: view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        try thumb.representation(using: .png, properties: [:])?.write(to: file)
    }
    static func proof(_ w: Workspace, to path: URL) async throws {
        guard let view = w.window?.contentView?.superview else { return }
        let snap: NSImage? =
            w.preview.web.isHidden || w.versions != nil
            ? nil
            : try await withCheckedThrowingContinuation { continuation in
                w.preview.web.takeSnapshot(with: nil) { image, error in
                    if let image {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    }
                }
            }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let rect = w.preview.web.convert(w.preview.web.bounds, to: view)
        let inline = w.tableEditor
        for overlay in [inline.fieldBox, inline.tools, inline.addRow, inline.addColumn]
        where overlay.window != nil && !overlay.isHidden {
            let clip = NSBezierPath(rect: rect)
            let box = overlay.convert(overlay.bounds, to: view).insetBy(dx: 1, dy: 1)
            let radius: CGFloat = overlay === inline.fieldBox ? 5 : 10
            clip.appendRoundedRect(box, xRadius: radius, yRadius: radius)
            clip.windingRule = .evenOdd
            clip.addClip()
        }
        snap?.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        try proofRetina(rep, for: path)
        let thumb = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: thumb)
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        try thumb.representation(using: .png, properties: [:])?.write(to: path)
    }
}

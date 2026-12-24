import AppKit
import WebKit

/// Render the test fixture from our own AppKit hierarchy and WebKit snapshot.
/// Only compiled into the integration harness.
extension Integration {
    static func proof(_ w: Workspace, to path: URL) async throws {
        guard let view = w.window?.contentView?.superview else { return }
        let snap: NSImage? =
            w.preview.web.isHidden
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
        snap?.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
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

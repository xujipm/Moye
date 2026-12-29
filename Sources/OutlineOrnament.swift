import AppKit

/// Small vector details share the guide's baseline, in the leading margin of
/// the row. Coordinates below are in points relative to the stem, y down.
struct OutlineOrnament {
    let palette: Palette
    let index: Int
    let x: CGFloat
    let y: CGFloat
    private var ink: NSColor { palette.detail.withAlphaComponent(palette.dark ? 0.64 : 0.55) }
    private var accent: NSColor { palette.bookmark }

    private func stroke(_ points: [NSPoint], _ color: NSColor, _ width: CGFloat) {
        guard let first = points.first else { return }
        let p = NSBezierPath()
        p.move(to: first)
        for pt in points.dropFirst() { p.line(to: pt) }
        p.lineWidth = width
        p.lineJoinStyle = .round
        p.lineCapStyle = .round
        color.setStroke()
        p.stroke()
    }
    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }

    /// A tapered, asymmetric brushstroke.
    private func leaf(_ start: NSPoint, _ end: NSPoint, _ weight: CGFloat, _ color: NSColor) {
        let p = NSBezierPath()
        let d = NSPoint(x: end.x - start.x, y: end.y - start.y)
        let k = weight / max(1, hypot(d.x, d.y))
        func point(_ a: CGFloat, _ b: CGFloat) -> NSPoint {
            NSPoint(x: start.x + a * d.x + b * d.y * k, y: start.y + a * d.y - b * d.x * k)
        }
        p.move(to: start)
        p.curve(to: end, controlPoint1: point(0.36, 0.12), controlPoint2: point(0.53, 0.12))
        p.curve(to: start, controlPoint1: point(0.65, 0.82), controlPoint2: point(0.19, 1.13))
        p.close()
        color.setFill()
        p.fill()
    }

    private func plum(at origin: NSPoint, size: CGFloat, vivid: Bool) {
        let tone = vivid ? accent : accent.withAlphaComponent(0.56)
        for i in 0..<5 {
            let a = CGFloat(i) * 2 * .pi / 5 - 0.29
            let axis = NSPoint(x: sin(a), y: -cos(a))
            let r = size * (i == 1 || i == 4 ? 0.94 : 1)
            func pt(_ t: CGFloat, _ n: CGFloat) -> NSPoint {
                NSPoint(x: origin.x + (axis.x * t - axis.y * n) * r, y: origin.y + (axis.y * t + axis.x * n) * r)
            }
            let p = NSBezierPath()
            p.move(to: origin)
            p.curve(to: pt(0.94, 0), controlPoint1: pt(0.36, -0.55), controlPoint2: pt(1.07, -0.55))
            p.curve(to: origin, controlPoint1: pt(1.03, 0.53), controlPoint2: pt(0.34, 0.56))
            p.close()
            tone.withAlphaComponent(tone.alphaComponent * (i.isMultiple(of: 2) ? 1 : 0.82)).setFill()
            p.fill()
        }
        if vivid {
            dot(origin.x, origin.y, 1.65, palette.margin)
            for i in 0..<5 {
                let a = CGFloat(i) * 2 * .pi / 5
                dot(origin.x + sin(a) * 2.15, origin.y - cos(a) * 2.15, 0.44, palette.margin)
            }
        }
        dot(origin.x, origin.y, vivid ? 0.73 : 0.53, palette.dark ? palette.editor : NSColor(hex: 0xd69e53))
    }

    func draw(marked: Bool, progress: CGFloat = 1) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: x, yBy: y)
        let remaining = 1 - progress
        if marked && palette.theme == .mono {
            transform.rotate(byDegrees: -18 * remaining)
        }
        if !marked {
            let size: CGFloat = [0.82, 1, 0.76, 0.93][(index / 5) % 4]
            let flipped = (index / 5).isMultiple(of: 2) && palette.theme != .jade
            transform.scaleX(by: size, yBy: flipped ? -size : size)
        }
        transform.concat()
        let branch = marked ? accent.withAlphaComponent(0.88) : ink
        let joint = NSPoint(x: 0, y: 2)
        switch palette.theme {
        case .paper:
            stroke(
                [
                    .init(x: 0, y: 8), .init(x: -2.2, y: 3.2), .init(x: -7.1, y: -0.8),
                    .init(x: -8.4, y: -4.4), .init(x: -14, y: -8.6),
                ], ink, marked ? 1.2 : 0.96)
            stroke([.init(x: -6.1, y: 0.1), .init(x: -10.8, y: -0.5), .init(x: -14.9, y: -3.5)], ink, 0.74)
            stroke([.init(x: -9.7, y: -5.5), .init(x: -9.3, y: -10.8)], ink, 0.7)
            leaf(.init(x: -7.3, y: -2), .init(x: -4.9, y: -6.5), 2.3, ink)
            let bud = accent.withAlphaComponent(marked ? 0.84 : 0.52)
            dot(-14.7, -8.9, 1.55, bud)
            dot(-9.3, -11.1, 1.1, bud)
            if marked {
                plum(at: .init(x: -0.2, y: 0), size: 6.6 - 3.8 * remaining, vivid: true)
            } else {
                plum(at: .init(x: -13, y: -2.3), size: 3.85, vivid: false)
            }
        case .mono:
            stroke([.init(x: -1.7, y: 2), .init(x: 0, y: 1.4), .init(x: 1.7, y: 2)], branch, 1.35)
            stroke([joint, .init(x: -6.3, y: -2.2), .init(x: -13, y: -4.8)], ink, 0.75)
            leaf(.init(x: -4.1, y: -0.6), .init(x: -14.5, y: 8.8), 3.5, branch)
            leaf(.init(x: -7.6, y: -2.7), .init(x: -17.8, y: -0.4), 2.95, ink)
            leaf(.init(x: -6.4, y: -2.5), .init(x: -10, y: -12), 2.8, branch)
            if marked {
                dot(0, 0, 3.85, accent)
                dot(0, 0, 1.45, palette.margin)
            }
        case .jade:
            if marked {
                let drop = NSBezierPath()
                drop.move(to: .init(x: 0, y: -6.5))
                drop.curve(
                    to: .init(x: 0, y: 3.6), controlPoint1: .init(x: -1.2, y: -4.1),
                    controlPoint2: .init(x: -7.7, y: 2.9))
                drop.curve(
                    to: .init(x: 0, y: -6.5), controlPoint1: .init(x: 7.7, y: 2.9),
                    controlPoint2: .init(x: 1.2, y: -4.1))
                NSGraphicsContext.saveGraphicsState()
                let fall = NSAffineTransform()
                fall.translateX(by: 0, yBy: -5 * remaining)
                fall.concat()
                accent.setFill()
                drop.fill()
                dot(-1.4, 0.6, 0.85, palette.margin)
                NSGraphicsContext.restoreGraphicsState()
                let width = 7.6 - remaining * 6
                let ring = NSBezierPath(ovalIn: NSRect(x: -width, y: 3.5, width: 2 * width, height: 3.6))
                ring.lineWidth = 0.82
                branch.setStroke()
                ring.stroke()
            } else {
                let ripple = NSBezierPath(ovalIn: NSRect(x: -16.8, y: -1, width: 13.5, height: 3))
                ripple.lineWidth = 0.68
                ink.withAlphaComponent(0.36).setStroke()
                ripple.stroke()
                leaf(.init(x: -10.5, y: -0.8), .init(x: -4, y: -8.6), 4.45, accent.withAlphaComponent(0.42))
                leaf(.init(x: -10.1, y: -0.5), .init(x: -16, y: -4.4), 3.5, ink)
            }
        case .ink:
            stroke(
                [
                    .init(x: 0, y: 7.5), .init(x: -4, y: 1.7), .init(x: -10.3, y: -0.8),
                    .init(x: -12.3, y: -4.3),
                ], ink, 1.15)
            stroke([.init(x: -5.6, y: 1.3), .init(x: -6.2, y: -5.9)], ink, 0.85)
            for (i, v) in [(-12.4, -4.35), (-6.1, -5.9), (-9.3, -0.65)].enumerated() {
                let base = NSPoint(x: v.0, y: v.1)
                for n in 0...6 {
                    let t = CGFloat(n) * 0.48 - 1.45
                    let len = CGFloat([5, 4, 6, 5, 4, 5, 4][(n + i) % 7])
                    leaf(base, .init(x: base.x + sin(t) * len, y: base.y - cos(t) * len * 0.77), 1.4, ink)
                }
            }
            if marked {
                let press = NSAffineTransform()
                press.scale(by: 1 + remaining * 0.38)
                press.rotate(byDegrees: -9 * remaining)
                press.concat()
                let sheet = NSRect(x: -4.35, y: -4.35, width: 8.7, height: 8.7)
                accent.setFill()
                NSBezierPath(roundedRect: sheet, xRadius: 1.5, yRadius: 1.5).fill()
                stroke(
                    [
                        .init(x: -1.9, y: 1.2), .init(x: -1.9, y: -1.7),
                        .init(x: 1.7, y: -1.7), .init(x: 1.7, y: 1.7),
                    ], palette.margin, 0.9)
                dot(0, 0.9, 0.68, palette.margin)
            }
        }
    }
}

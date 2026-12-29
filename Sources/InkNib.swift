import AppKit
import QuartzCore

/// The pen's heel glides just below the letters. TextKit still owns the
/// vertical bar, insertion position, blink timing and all input handling.
@MainActor final class InkNib {
    let mark = CAShapeLayer()
    let trail = CAShapeLayer()
    private var face: PageTheme?
    private var penScale: CGFloat = 0
    private var down: CGFloat = 1

    init() {
        mark.fillRule = .evenOdd
        mark.opacity = 0.82
        trail.opacity = 0
        for shape in [trail, mark] {
            shape.bounds = CGRect(x: -64, y: -24, width: 128, height: 48)
            shape.contentsScale = 2
        }
    }

    func cancel() {
        trail.removeAllAnimations()
        mark.removeAllAnimations()
        trail.path = nil
    }

    func place(
        at end: CGPoint, from delta: CGPoint?, palette: Palette, height: CGFloat,
        rapidTyping: Bool, down sign: CGFloat
    ) {
        let ratio = min(1.18, max(0.8, height / 25))
        if face != palette.theme || ratio != penScale || sign != down {
            face = palette.theme
            penScale = ratio
            down = sign
            mark.path = Self.impression(for: palette.theme, scale: ratio, down: sign)
        }
        mark.fillColor = palette.seal.cgColor
        trail.fillColor = palette.seal.cgColor
        mark.position = end
        trail.position = end
        // Let Core Animation breathe at rest, without an editor redraw loop.
        if mark.animation(forKey: "breath") == nil {
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 0.38
            breath.toValue = 0.96
            breath.duration = 1.24
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mark.add(breath, forKey: "breath")
        }
        mark.removeAnimation(forKey: "glide")
        mark.removeAnimation(forKey: "settle")
        trail.removeAllAnimations()
        guard let delta, hypot(delta.x, delta.y) > 0.45 else { return }
        let across = abs(delta.y) < height * 0.48
        let length = min(44, height * 1.85)
        // On a line change the tip emerges along the stem so it cannot
        // sweep through letters on either side of the insertion point.
        let offset =
            across
            ? CGPoint(x: min(length, max(-length, delta.x)), y: 0)
            : CGPoint(x: 0, y: (delta.y < 0 ? -1.8 : 1.8) * ratio)
        let distance = hypot(offset.x, offset.y)
        let seconds = rapidTyping ? 0.105 : min(0.225, 0.155 + distance * 0.002)
        let curve = CAMediaTimingFunction(controlPoints: 0.19, 0.76, 0.32, 1)
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = end.shifted(offset.x, offset.y)
        glide.toValue = end
        glide.duration = seconds
        glide.timingFunction = curve
        mark.add(glide, forKey: "glide")
        if !rapidTyping {
            // Light pressure on arrival, then let the ink settle.
            let settle = CAKeyframeAnimation(keyPath: "transform.scale")
            settle.values = across ? [0.88, 1.15, 1] : [0.25, 1.18, 1]
            settle.keyTimes = [0, 0.55, 1]
            settle.calculationMode = .cubic
            settle.duration = seconds + 0.06
            mark.add(settle, forKey: "settle")
        }

        guard across, distance > 0.45 else { return }
        let stroke = CABasicAnimation(keyPath: "path")
        stroke.fromValue = Self.stroke(offset: offset, width: ratio * (rapidTyping ? 0.78 : 1.16), down: sign)
        stroke.toValue = Self.stroke(offset: .zero, width: 0, down: sign)
        stroke.timingFunction = curve
        stroke.duration = seconds
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        let strength: Float = rapidTyping ? 0.34 : 0.75
        fade.values = [strength, strength * 0.82, Float(0)]
        fade.keyTimes = [0, 0.42, 1]
        fade.duration = seconds
        let group = CAAnimationGroup()
        group.animations = [stroke, fade]
        group.duration = seconds
        trail.add(group, forKey: "stroke")
    }

    // Both ends of the path animation use identical curve topology.
    private static func stroke(offset: CGPoint, width: CGFloat, down: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let x = offset.x
        let y = width * down
        path.move(to: .zero)
        path.addCurve(to: offset, control1: CGPoint(x: x * 0.36, y: -y), control2: CGPoint(x: x * 0.78, y: y * 0.5))
        path.addCurve(
            to: .zero, control1: CGPoint(x: x * 0.78, y: y * 3.3), control2: CGPoint(x: x * 0.36, y: y * 0.8))
        path.closeSubpath()
        return path
    }

    // Small silhouettes designed for the baseline at 1x and 2x.
    private static func impression(for theme: PageTheme, scale: CGFloat, down: CGFloat) -> CGPath {
        let path = CGMutablePath()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: scale * x, y: scale * y * down) }
        switch theme {
        case .jade:
            path.move(to: pt(0, -3.3))
            path.addCurve(to: pt(0, 2.7), control1: pt(-0.1, -1.8), control2: pt(-4.3, 2.5))
            path.addCurve(to: pt(0, -3.3), control1: pt(4.3, 2.5), control2: pt(0.1, -1.8))
            path.closeSubpath()
            let center = pt(-0.62, 0.88)
            let r = 0.52 * scale
            path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        case .paper:
            path.move(to: pt(0.34, -2.55))
            path.addCurve(to: pt(-3.87, 0.8), control1: pt(-0.22, -1.5), control2: pt(-3.76, -1.68))
            path.addQuadCurve(to: pt(-2.86, 1.45), control: pt(-3.85, 1.74))
            path.addCurve(to: pt(-0.53, 2.64), control1: pt(-3.24, 2.45), control2: pt(-1.74, 3.45))
            path.addCurve(to: pt(0.34, -2.55), control1: pt(0.99, 1.79), control2: pt(1.3, -0.49))
            path.closeSubpath()
        case .mono:
            path.move(to: pt(-0.26, -2.2))
            path.addQuadCurve(to: pt(4.55, 2.36), control: pt(0.26, 2.15))
            path.addQuadCurve(to: pt(-0.26, -2.2), control: pt(3.14, -0.39))
            path.closeSubpath()
        case .ink:
            path.move(to: pt(-0.86, -3.8))
            path.addCurve(to: pt(-3.85, 2.76), control1: pt(-0.46, 0.7), control2: pt(-1.0, 1.57))
            path.addCurve(to: pt(0.9, -3.8), control1: pt(1.16, 2.58), control2: pt(1.5, 0.32))
            path.closeSubpath()
        }
        return path
    }
}

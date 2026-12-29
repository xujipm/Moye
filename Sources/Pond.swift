import AppKit

// The painting has a fixed logical size. Physics, brushwork and pointer
// coordinates all use the same space, independently of sidebar width.
extension CGPoint {
    func shifted(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { .init(x: x + dx, y: y + dy) }
    func along(_ angle: CGFloat, _ distance: CGFloat) -> CGPoint {
        shifted(cos(angle) * distance, sin(angle) * distance)
    }
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
    func bearing(to other: CGPoint) -> CGFloat { atan2(other.y - y, other.x - x) }
}

struct Pond {
    var near = Fish(head: .init(x: 213, y: 118), angle: -0.52, size: 1, phase: 0.1)
    var far = Fish(head: .init(x: 283, y: 76), angle: 2.41, size: 0.72, phase: 2.9)

    mutating func advance(by dt: CGFloat, toward point: CGPoint?, time: CGFloat) {
        // Leave a small opening between the two mouths, even when feeding
        // them in a corner. The smaller fish approaches a little later.
        let aim = point.map { CGPoint(x: min(348, max(69, $0.x)), y: min(128, max(64, $0.y))) }
        // Two offset courses make a slow circuit. Steering targets keep
        // travelling during a gesture, so rejoining the current is gradual.
        let a = time * 0.37 + 0.12 * sin(time * 0.78) + 0.19
        let b = a + 2.65 + 0.19 * sin(time * 0.34)
        let nearGoal = aim?.shifted(-17, 24) ?? CGPoint(x: 210 + 120 * sin(a), y: 96 + 51 * cos(a))
        let farGoal = aim?.shifted(26, -24) ?? CGPoint(x: 210 + 111 * sin(b), y: 96 + 47 * cos(b))
        let other = near.head
        near.swim(by: dt, toward: nearGoal, avoiding: far.head, engaged: aim != nil)
        far.swim(by: dt, toward: farGoal, avoiding: other, engaged: aim != nil)
    }

    /// Each joint follows the preceding one at fixed spacing. A bounded
    /// turn passes from nose to tail rather than rotating a flat sprite.
    struct Fish {
        let size: CGFloat
        private(set) var phase: CGFloat
        private(set) var spine: [CGPoint]
        private var heading: CGFloat
        private var speed: CGFloat = 0
        var head: CGPoint { spine[0] }

        init(head: CGPoint, angle: CGFloat, size: CGFloat, phase: CGFloat) {
            self.size = size
            self.phase = phase
            heading = angle
            spine = [head]
            for i in 1...20 {
                let a = angle + CGFloat(i) * (size == 1 ? 0.063 : 0.045)
                spine.append(spine[i - 1].along(a, -8.8 * size))
            }
        }

        mutating func swim(by dt: CGFloat, toward goal: CGPoint, avoiding other: CGPoint, engaged: Bool) {
            let gap = head.distance(to: other)
            let away = other.bearing(to: head)
            let target = goal.along(away, max(0, 52 - gap) * 1.2)
            let safe = CGPoint(x: min(369, max(54, target.x)), y: min(150, max(42, target.y)))
            let distance = head.distance(to: safe)
            let change = head.bearing(to: safe) - heading
            let turn = atan2(sin(change), cos(change))
            let throttle = min(1, max(0, distance - 6) / 50)
            let desired = (engaged ? 117 : 87) * (0.5 + 0.5 * size) * throttle
            let maxTurn = (engaged ? 2.36 : 1.76) * dt
            if distance > 7 { heading += max(-maxTurn, min(maxTurn, turn)) }
            speed += (desired * max(0.34, cos(turn)) - speed) * (1 - exp(-dt * 5.5))
            phase += dt * (2.4 + speed * 0.055)
            let separation = min(max(0, 44 - gap) / 2, dt * 105)
            var prior = head
            spine[0] = head.along(heading, speed * dt).along(away, separation)
            var angle = heading
            for i in 1..<spine.count {
                let prev = spine[i - 1]
                let diff = spine[i].bearing(to: prev) - angle
                // Spread a turn over the body. The final joints flex less so
                // the two long lobes cannot fold back over the caudal fin.
                let limit: CGFloat = i < 8 ? 0.24 : i < 14 ? 0.28 : 0.21
                let bend = min(limit, max(-limit, atan2(sin(diff), cos(diff))))
                let targetBend = bend * exp(-dt * 0.42)
                // Limit angular velocity as well as curvature. Otherwise a
                // resting tail can whip across the pool in a single frame.
                let previous = spine[i].bearing(to: prior) - angle
                let previousBend = atan2(sin(previous), cos(previous))
                let step = dt * 2.95
                angle += min(previousBend + step, max(previousBend - step, targetBend))
                prior = spine[i]
                spine[i] = prev.along(angle, -8.8 * size)
            }
            // Let a turning fish slide along the bank as one body. Snapping
            // individual tail joints to the border creates sharp right angles.
            var lo = spine[0]
            var hi = spine[0]
            for p in spine {
                lo.x = min(lo.x, p.x)
                lo.y = min(lo.y, p.y)
                hi.x = max(hi.x, p.x)
                hi.y = max(hi.y, p.y)
            }
            func shift(_ low: CGFloat, _ high: CGFloat, _ extent: CGFloat) -> CGFloat {
                let margin = min(32 * size, (extent - high + low) / 2)
                return max(0, margin - low) - max(0, high + margin - extent)
            }
            let dx = shift(lo.x, hi.x, 420)
            let dy = shift(lo.y, hi.y, 192)
            if dx != 0 || dy != 0 {
                for i in spine.indices { spine[i] = spine[i].shifted(dx, dy) }
            }
        }

        func draw(in context: CGContext, color: NSColor, paper: NSColor) {
            let wave = 0.65 + min(speed / 130, 0.65)
            var knots = spine
            for i in 1..<spine.count {
                let tangent = spine[i - 1].bearing(to: spine[i])
                let f = CGFloat(i) / 20
                let sway = sin(phase - f * 5.4) * f * f * 13 * size * wave
                knots[i] = spine[i].along(tangent + .pi / 2, sway)
            }
            func p(_ i: Int, _ lateral: CGFloat = 0) -> CGPoint {
                let before = knots[max(0, i - 1)]
                let after = knots[min(i + 1, knots.count - 1)]
                return knots[i].along(before.bearing(to: after) + .pi / 2, lateral * size)
            }
            let strength: CGFloat = size == 1 ? 1 : 0.74
            func ink(_ alpha: CGFloat) -> CGColor { color.withAlphaComponent(alpha * strength).cgColor }
            func ribbon(_ path: CGPath, from a: CGPoint, to b: CGPoint, first: CGFloat, last: CGFloat) {
                context.saveGState()
                context.addPath(path)
                context.clip()
                let colors = [ink(first), ink((first + last) * 0.57), ink(last)] as CFArray
                if let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.42, 1]) {
                    context.drawLinearGradient(
                        gradient, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                context.restoreGState()
            }
            func filament(
                _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ opacity: CGFloat, _ width: CGFloat
            ) {
                context.beginPath()
                context.move(to: a)
                context.addCurve(to: d, control1: b, control2: c)
                context.setStrokeColor(ink(opacity))
                context.setLineWidth(size * width)
                context.strokePath()
            }

            // Translucent caudal lobes, with individual tapering rays.
            for sign: CGFloat in [-1, 1] {
                let spread = sign * (18 + 3.2 * sin(phase * 0.76 + sign))
                let tail = CGMutablePath()
                let tip = p(sign < 0 ? 20 : 19, spread)
                tail.move(to: p(10, sign * 2.4))
                tail.addCurve(to: tip, control1: p(14, spread * 0.28), control2: p(17, spread * 1.43))
                tail.addCurve(to: p(11, 0), control1: p(17, spread * 0.86), control2: p(16, sign * 0.4))
                tail.closeSubpath()
                ribbon(tail, from: p(11), to: tip, first: 0.54, last: 0.045)
                for ray in 0...2 {
                    let bend = spread * (0.48 + 0.23 * CGFloat(ray))
                    filament(
                        p(12), p(15, bend * 0.7), p(17, bend * 1.54), p(20 - ray % 2, bend),
                        0.22 - CGFloat(ray) * 0.028, ray == 1 ? 1.55 : 0.77)
                }
                let sweep = sign * (27 + 4.6 * sin(phase + sign))
                let fin = CGMutablePath()
                fin.move(to: p(3, sign * 8))
                fin.addCurve(to: p(8, sweep), control1: p(4, sweep * 0.98), control2: p(6, sweep * 1.1))
                fin.addQuadCurve(to: p(4, sign * 7), control: p(6, sign * 9))
                ribbon(fin, from: p(4, sign * 6), to: p(8, sweep), first: 0.42, last: 0.1)
                filament(p(3, sign * 9), p(4, sweep * 0.9), p(6, sweep), p(8, sweep), 0.29, 1.25)
                let pelvic = CGMutablePath()
                pelvic.move(to: p(6, sign * 6))
                pelvic.addQuadCurve(to: p(10, sign * 15), control: p(8, sign * 16))
                pelvic.addQuadCurve(to: p(7, sign * 5), control: p(9, sign * 10))
                ribbon(pelvic, from: p(7), to: p(10, sign * 15), first: 0.42, last: 0.08)
            }

            let body = CGMutablePath()
            body.move(to: p(0))
            body.addCurve(to: p(4, -12.5), control1: p(0, -6), control2: p(2, -12.8))
            body.addCurve(to: p(13, -2), control1: p(7, -13), control2: p(9, -3.6))
            body.addQuadCurve(to: p(13, 2), control: p(14))
            body.addCurve(to: p(4, 12.5), control1: p(9, 3.6), control2: p(7, 13))
            body.addCurve(to: p(0), control1: p(2, 12.8), control2: p(0, 6))
            body.closeSubpath()
            ribbon(body, from: p(0), to: p(13), first: 0.86, last: 0.28)
            context.saveGState()
            context.addPath(body)
            context.clip()
            filament(p(0, 2), p(4, 7), p(8, -1), p(13), 0.27, 6)
            filament(p(2, 7), p(5, 12), p(8, 6), p(12, 2), 0.34, 1.7)
            filament(p(3, -8), p(4, -2), p(4, 2), p(3, 8), 0.34, 0.9)
            context.setStrokeColor(paper.withAlphaComponent(0.24).cgColor)
            context.setLineWidth(2.5 * size)
            context.move(to: p(1, -3))
            context.addCurve(to: p(10, -2), control1: p(3, -11), control2: p(6, -7))
            context.strokePath()
            context.restoreGState()
            for side: CGFloat in [-1, 1] {
                let eye = p(1, 5.6 * side)
                let r = 1.9 * size
                context.setFillColor(ink(0.96))
                context.fillEllipse(in: CGRect(x: eye.x - r, y: eye.y - r, width: r * 2, height: r * 2))
                context.setFillColor(paper.withAlphaComponent(0.88).cgColor)
                context.fillEllipse(
                    in: CGRect(x: eye.x - r * 0.2, y: eye.y - r * 0.5, width: r * 0.84, height: r * 0.84))
            }
        }
    }
}

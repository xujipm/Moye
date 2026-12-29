import AppKit

/// A few moving strokes on the same paper as the outline. The stationary
/// wash in three themes is the original painting and is never deformed.
struct ScenePainting {
    let c: CGContext
    let palette: Palette
    let state: SceneDynamics
    private var t: CGFloat { state.time }

    func draw() {
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch palette.theme {
        case .jade: pond()
        case .paper: plum()
        case .mono: bamboo()
        case .ink: lake()
        }
    }

    private func dot(_ point: CGPoint, _ r: CGFloat, _ color: NSColor, _ alpha: CGFloat) {
        c.setFillColor(color.withAlphaComponent(alpha).cgColor)
        c.fillEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
    }
    private func stroke(_ a: CGPoint, _ b: CGPoint, bend: CGFloat, width: CGFloat, color: NSColor, alpha: CGFloat) {
        let angle = a.bearing(to: b)
        let length = a.distance(to: b)
        let control = a.along(angle, length * 0.45).along(angle + .pi / 2, bend)
        c.beginPath()
        c.move(to: a)
        c.addQuadCurve(to: b, control: control.along(angle + .pi / 2, width))
        c.addQuadCurve(to: a, control: control.along(angle - .pi / 2, width))
        c.closePath()
        c.setFillColor(color.withAlphaComponent(alpha).cgColor)
        c.fillPath()
    }

    /// Tapered, broken circles are lighter than mechanically closed ellipses.
    private func arc(
        _ center: CGPoint, _ r: CGFloat, _ a: CGFloat, _ b: CGFloat,
        _ alpha: CGFloat, _ weight: CGFloat = 1.6
    ) {
        guard alpha > 0.008, r > 0 else { return }
        func part(_ i: Int, _ side: CGFloat) -> CGPoint {
            let k = CGFloat(i) / 18
            let theta = a + k * (b - a)
            let radius = r + side * weight * sin(k * .pi)
            let x = cos(theta) * radius
            return center.shifted(x, sin(theta) * radius * 0.36 - 0.09 * x)
        }
        c.beginPath()
        c.move(to: part(0, 0))
        for i in 1...18 { c.addLine(to: part(i, 1)) }
        for i in (0..<18).reversed() { c.addLine(to: part(i, -1)) }
        c.closePath()
        c.setFillColor(palette.accent.withAlphaComponent(alpha).cgColor)
        c.fillPath()
    }
    private func ripple(_ center: CGPoint, age: CGFloat, force: CGFloat) {
        for i in 0..<(force > 0.8 ? 2 : 1) {
            let u = (age - CGFloat(i) * 0.19) / 1.45
            guard (0...1).contains(u) else { continue }
            let radius = 6 + (27 + 46 * force) * (1 - pow(1 - u, 1.7))
            let alpha = force * (1 - u) * 0.53
            arc(center, radius, -0.6, 2.45, alpha, 1.6)
            arc(center, radius, 2.5, 5.45, alpha * 0.76)
        }
    }

    private func pond() {
        let water = CGPoint(x: 211, y: 100)
        let drift = sin(t * 1.2) * 2
        arc(water, 179 + drift, -0.53, 1.44, 0.23, 1.85)
        arc(water, 161 - drift, 0.96, 2.86, 0.27)
        arc(water, 140 + drift, 4.08, 5.22, 0.25)
        arc(water, 107 - drift, 4.01, 5.52, 0.17)
        arc(water, 120, -0.45, 0.47, 0.23, 1.4)
        let green = palette.dark ? palette.accent : NSColor(hex: 0x788957)
        let pad = CGPoint(x: 46 + drift, y: 44 + drift * 0.5)
        arc(pad, 26 + drift * 1.3, -0.16, 2.7, 0.37, 1.9)
        for (center, r) in [(pad.shifted(-7, -5), CGFloat(11)), (pad.shifted(8, 0), CGFloat(9))] {
            c.saveGState()
            c.translateBy(x: center.x, y: center.y)
            c.rotate(by: -0.21 + drift * 0.035)
            c.scaleBy(x: 1, y: 0.57)
            c.beginPath()
            c.move(to: .zero)
            c.addArc(center: .zero, radius: r, startAngle: 0.23, endAngle: 6.01, clockwise: false)
            c.closePath()
            c.setFillColor(green.withAlphaComponent(0.56).cgColor)
            c.fillPath()
            dot(CGPoint(x: -r * 0.3, y: -2), 2.6, palette.margin, 0.64)
            c.restoreGState()
        }
        let pair = state.pond
        pair.far.draw(in: c, color: palette.accent, paper: palette.margin)
        pair.near.draw(
            in: c, color: palette.section.blended(withFraction: 0.42, of: palette.title) ?? palette.title,
            paper: palette.margin)
        for touch in state.touches {
            let age = t - touch.start
            ripple(touch.position, age: age, force: touch.force)
            if touch.force > 0.8 && age < 0.72 {
                for i in 0..<3 {
                    let angle = touch.seed + CGFloat(i) * 2.09
                    let mote = touch.position.along(angle, 4 + age * 18).shifted(0, 9 * age * age)
                    dot(mote, 2.4, green, 0.76 * (1 - age / 0.72))
                }
            }
        }
    }

    private func petal(at center: CGPoint, angle: CGFloat, size: CGFloat, alpha: CGFloat) {
        guard alpha > 0.015 else { return }
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: angle)
        c.scaleBy(x: size, y: size)
        c.move(to: .zero)
        c.addCurve(
            to: .init(x: 0.92, y: 0.02), control1: .init(x: 0.28, y: -0.53), control2: .init(x: 1.06, y: -0.56))
        c.addCurve(to: .zero, control1: .init(x: 1.14, y: 0.48), control2: .init(x: 0.35, y: 0.59))
        c.closePath()
        c.setFillColor(palette.seal.withAlphaComponent(alpha).cgColor)
        c.fillPath()
        stroke(
            .zero, CGPoint(x: 0.76, y: -0.18), bend: -0.06, width: 0.15,
            color: palette.preview, alpha: 0.38 * alpha)
        c.restoreGState()
    }

    private func plum() {
        let buds = [
            CGPoint(x: 73, y: 104), CGPoint(x: 155, y: 95), CGPoint(x: 213, y: 48),
            CGPoint(x: 115, y: 79), CGPoint(x: 242, y: 25),
        ]
        // A petal is already part way down the sheet when it opens.
        // Stagger release times so there is always a small, quiet motion.
        for i in 0..<4 {
            let n = CGFloat(i)
            // A shared period keeps the four phases apart over long
            // writing sessions. The fall paths still vary on each pass.
            let phase = t / 8.95 + 0.13 + n * 0.25
            let u = phase - floor(phase)
            let seed = n * 2.4 + floor(phase) * 1.73
            let bud = buds[[2, 4, 1, 0][i]]
            let x = u * (86 + 52 * sin(seed) + state.breeze * 22) + 17 * sin(seed + u * 9)
            let y = u * (172 - bud.y) + 8 * u * u + 4 * sin(seed + u * 12)
            let tilt = seed + 4.8 * u + 0.7 * sin(7 * u)
            let alpha = max(0, min(1, u * 10, (0.78 - u) * 5))
            petal(
                at: bud.shifted(x, y), angle: tilt, size: 6.3 + 4.2 * abs(cos(tilt)),
                alpha: alpha * (0.4 + 0.15 * cos(n)))
        }
        for touch in state.touches {
            let age = t - touch.start
            guard let bud = buds.min(by: { $0.distance(to: touch.position) < $1.distance(to: touch.position) })
            else { continue }
            let bloom = min(1, 5 * age) * min(1, max(0, (1.35 - age) * 2))
            if bloom > 0 {
                for i in 0..<5 {
                    petal(
                        at: bud, angle: CGFloat(i) * 1.257 + 0.43 + bloom * 0.38,
                        size: 5 + bloom * 8, alpha: 0.51 * bloom * touch.force)
                }
                for i in 0..<8 {
                    let tip = bud.along(CGFloat(i) * .pi / 4 + 0.21, (4 + sin(CGFloat(i) * 5)) * bloom)
                    stroke(bud, tip, bend: 0.36, width: 0.57, color: palette.title, alpha: 0.62 * bloom)
                    dot(tip, 0.85, palette.title, 0.84 * bloom)
                }
                dot(bud, 1.25, palette.preview, 0.9 * bloom)
            }
            let count = touch.force > 0.9 ? 5 : touch.force > 0.5 ? 2 : 1
            for i in 0..<count {
                let a = touch.seed + CGFloat(i) * 2.398
                let u = (age - 0.069 * CGFloat(i)) / 2.24
                guard (0...1).contains(u) else { continue }
                let start = i == 0 ? touch.position : (i % 3 == 0 ? buds[i % buds.count] : bud)
                let x = (50 + sin(a) * 63 + 45 * state.breeze) * u + sin(u * 7 + a) * u * 16
                let y = (116 - cos(a) * 39) * u * u - 18 * sin(.pi * u) - 5 * sin(a)
                let flip = abs(sin(6 * u + a))
                petal(
                    at: start.shifted(x, y), angle: a + u * 4.6, size: 5.6 + flip * 5.4,
                    alpha: (0.27 + 0.43 * touch.force) * min(1, u * 18) * min(1, 4 * (1 - u)))
            }
        }
    }

    private func leafAngle(at time: CGFloat, index: CGFloat, gust: CGFloat) -> CGFloat {
        let air = 0.115 * sin(time * 1.57 - index * 0.74) + 0.061 * sin(time * 2.68 + index)
        return min(0.52, max(-0.52, gust + air)) * (1 - 0.12 * index)
    }

    private func bamboo() {
        let knots = [CGPoint(x: 166, y: 94), CGPoint(x: 272, y: 39), CGPoint(x: 322, y: 75)]
        let gust = state.leafGust
        for (i, origin) in knots.enumerated() {
            let n = CGFloat(i)
            let theta = leafAngle(at: t, index: n, gust: gust)
            let length = 68 - 6 * n
            let end = origin.along(1.84 + theta, length)
            stroke(
                origin, end,
                bend: 13, width: 9.5, color: palette.title, alpha: 0.39)
            stroke(
                origin, origin.along(0.87 + theta * 0.73, 54 + 3 * n),
                bend: -10, width: 7.5, color: palette.detail, alpha: 0.37)
            // A bead collects at the swaying tip, then leaves the leaf
            // behind and falls under gravity. Its ripple stays at the impact.
            let age = state.dewAge(i)
            if age < SceneDynamics.dewRelease {
                let size = 3.1 * sin(.pi * 0.5 * age / SceneDynamics.dewRelease)
                dot(end.shifted(0, size * 0.44), size, palette.accent, 0.61)
                dot(end.shifted(-size * 0.24, 0), size * 0.37, palette.margin, 0.94)
            } else if age < 4.0 {
                let fallen = age - SceneDynamics.dewRelease
                let angle = leafAngle(at: t - fallen, index: n, gust: state.releaseGust[i])
                let from = origin.along(1.84 + angle, length).shifted(0, 1.36)
                let surface = CGPoint(x: from.x + 3, y: 174 + sin(n) * 4)
                let duration = sqrt((surface.y - from.y) / 230)
                if fallen < duration {
                    let p = from.shifted(3 * fallen / duration, 230 * fallen * fallen)
                    dot(p, 3, palette.accent, 0.65)
                    dot(p.shifted(-0.7, -0.8), 1, palette.margin, 0.92)
                } else {
                    ripple(surface, age: fallen - duration, force: 0.54)
                }
            }
            if i == 1 {
                stroke(
                    origin, origin.along(2.72 + theta, 73), bend: 10, width: 8, color: palette.detail, alpha: 0.42)
            }
        }
        for touch in state.touches {
            let age = t - touch.start
            for i in 0..<(touch.force > 0.8 ? 3 : 1) {
                let u = (age - CGFloat(i) * 0.13) / 0.68
                if u < 0 { continue }
                let leaf = knots[(Int(touch.seed) + i) % knots.count]
                let from = i == 0 ? touch.position : leaf.along(1.84, 60)
                let start = CGPoint(x: from.x, y: min(147, from.y))
                let dx = cos(CGFloat(i) + touch.seed) * 10
                if u < 1 {
                    let drop = start.shifted(dx * u, (175 - start.y) * u * u)
                    dot(drop, 2.75, palette.accent, 0.71)
                    dot(drop.shifted(-0.8, -0.8), 1, palette.margin, 0.94)
                } else {
                    ripple(CGPoint(x: start.x + dx, y: 175), age: (u - 1) * 1.25, force: 0.46)
                }
            }
        }
    }

    private func lake() {
        // Distant swallows cross the pass. Birds startled by a click
        // have a nearer, faster flight path below.
        for i in 0..<3 {
            let n = CGFloat(i)
            let cycle = t / 13.8 + 0.39 - 0.072 * n
            let u = cycle - floor(cycle)
            let alpha = min(1, u * 9, (1 - u) * 7) * (0.65 - n * 0.1)
            let x = 394 - 268 * u
            let y = 59 - 26 * sin(.pi * u) + 8 * n + 4.5 * sin(12 * u + n)
            let wing = sin(t * 5.15 - 1.9 * n)
            for side: CGFloat in [-1, 1] {
                let point = CGPoint(x: x, y: y)
                let tip = point.shifted(side * (10.2 - n * 1.25 + 1.5 * wing), -3.8 - 5 * wing)
                stroke(point, tip, bend: -4.6 * side, width: 2.2 - n * 0.36, color: palette.title, alpha: alpha)
            }
        }
        let boat = CGPoint(x: 302, y: 149)
        arc(boat, 37 + 3 * cos(t * 2), 0.25, 2.7, 0.22)
        arc(boat, 21 + 2 * sin(t), -0.26, 2.5, 0.26)
        for n: CGFloat in [0, 0.5] {
            let phase = t / 4.9 + n
            let u = phase - floor(phase)
            arc(boat, 13 + 58 * u, 0.34, 2.84, 0.20 * sin(.pi * u), 1.5)
        }
        for touch in state.touches {
            let age = t - touch.start
            let surface = CGPoint(x: touch.position.x, y: max(121, min(173, touch.position.y)))
            ripple(surface, age: age, force: touch.force * 0.82)
        }
        for flight in state.flights { flock(flight) }
    }

    private func flock(_ rise: SceneDynamics.Touch) {
        let sign: CGFloat = rise.position.x > 224 ? -1 : 1
        for i in 0..<(rise.force >= 0.9 ? 4 : 2) {
            let delay = CGFloat(i) * 0.17
            let u = (t - rise.start - delay) / 2.27
            guard (0...1).contains(u) else { continue }
            let p = CGPoint(
                x: rise.position.x + sign * (u * (174 + cos(rise.seed) * 18) + 9 * sin(7 * delay)),
                y: 116 - 85 * u - 17 * sin(.pi * u) - 23 * delay)
            let wing = sin(27 * u + 5 * delay + 0.4 * sin(rise.seed))
            let alpha = 0.82 * min(1, 6 * u, 4 * (1 - u))
            for side: CGFloat in [-1, 1] {
                let tip = p.shifted(side * (11 + 2.5 * wing), -5 - 7.4 * wing)
                stroke(p, tip, bend: -5.2 * side, width: 2.6 - delay, color: palette.title, alpha: alpha)
            }
        }
    }
}

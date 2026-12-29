import AppKit

/// Run only for deliberate chapter jumps. In particular, a cursor movement,
/// document restore or continuous preview scroll should not retrigger the art.
@MainActor final class OutlineMotion {
    struct Frame {
        let start: Int
        let end: Int
        let progress: CGFloat

        func arrival(at row: Int) -> CGFloat {
            guard row == end else { return 1 }
            // Near jumps leave a short trace along the existing guide. Long
            // jumps simply land, without racing through intervening chapters.
            let delay: CGFloat = start == end ? 0 : 0.32
            let remaining = min(1, (1 - progress) / (1 - delay))
            return 1 - remaining * remaining * remaining
        }

        func trace(_ line: NSBezierPath, at row: Int, in rect: NSRect, color: NSColor) {
            guard start != end, progress < 0.82 else { return }
            let t = min(1, progress / 0.54)
            let center = (CGFloat(start - row) + CGFloat(end - start) * (1 - (1 - t) * (1 - t)) + 0.5) * rect.height
            guard center > -14, center < rect.height + 14 else { return }
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: 0, y: center - 14, width: rect.width, height: 28).clip()
            color.withAlphaComponent(0.56 * (1 - progress / 0.82)).setStroke()
            line.lineWidth = 1.5
            line.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private weak var table: NSTableView?
    private var task: Task<Void, Never>?
    private(set) var frame: Frame? {
        didSet {
            guard let table, let range = frame ?? oldValue else { return }
            for row in min(range.start, range.end)...max(range.start, range.end) where row < table.numberOfRows {
                guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCell else {
                    continue
                }
                cell.setNeedsDisplay(NSRect(x: 0, y: 0, width: cell.guide.inset, height: cell.bounds.height))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        frame = nil
        table = nil
    }

    func land(in w: Workspace, from previous: Int?) {
        stop()
        let end = w.toc.selectedRow
        guard InkMotion.enabled, InkArt.visible, !w.sidebar.isHidden, w.headingQuery.isEmpty,
            w.visibleHeadings.indices.contains(end)
        else { return }
        let start = previous.flatMap { $0 >= 0 && abs($0 - end) <= 4 ? $0 : nil } ?? end
        table = w.toc
        let began = CACurrentMediaTime()
        frame = Frame(start: start, end: end, progress: 0)
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let self, !Task.isCancelled else { return }
                let t = (CACurrentMediaTime() - began) / 0.22
                guard t < 1, self.table?.selectedRow == end else {
                    self.stop()
                    return
                }
                self.frame = Frame(start: start, end: end, progress: t)
            }
        }
    }
}

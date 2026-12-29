import AppKit

/// A single reader serves the visible page-edge indexes. Switching keyboard focus
/// (for instance, to a music player on another display) never tears it down.
@MainActor final class MusicPulse {
    static let shared = MusicPulse()
    static var supported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }
    enum State { case stopped, starting, listening, quiet, failed }
    private(set) var state = State.stopped {
        didSet {
            if oldValue != state { (NSApp.delegate as? ApplicationDelegate)?.preferences?.refreshMusic() }
        }
    }
    static var enabled: Bool { Prefs.musicFollowing && supported && InkMotion.permitted }
    private let capture: MusicCapture
    init(capture: MusicCapture = MusicCapture()) { self.capture = capture }
    private var task: Task<Void, Never>?
    private var session: UUID?
    private var strips = [ChapterStrip]()

    func refresh(
        excluding closing: Workspace? = nil,
        isExposed: @MainActor (NSWindow) -> Bool = { $0.alphaValue > 0 && $0.occlusionState.contains(.visible) }
    ) {
        guard Self.enabled, !NSApp.isHidden else {
            stop()
            return
        }
        let targets = NSApp.windows.compactMap { window -> ChapterStrip? in
            guard let w = window.windowController as? Workspace, w !== closing, w.loaded,
                w.sidebar.isHidden, !w.chapterStrip.isHidden,
                window.isVisible, !window.isMiniaturized, isExposed(window)
            else { return nil }
            return w.chapterStrip
        }
        monitor(targets)
    }

    private func monitor(_ targets: [ChapterStrip]) {
        for strip in strips where !targets.contains(strip) { strip.setSpectrum(.zero) }
        strips = targets
        guard !targets.isEmpty else {
            stop()
            return
        }
        guard task == nil, state != .failed else { return }
        state = .starting
        let id = UUID()
        session = id
        task = Task { [weak self, capture] in
            let meter = await capture.start(id)
            guard !Task.isCancelled, let self, id == session else {
                await capture.stop(id)
                return
            }
            guard let meter else {
                self.state = .failed
                self.task = nil
                self.session = nil
                return
            }
            var curve = MusicSpectrum.Envelope()
            var last = ProcessInfo.processInfo.systemUptime
            var heard = last
            self.state = .listening
            while !Task.isCancelled && id == self.session {
                let now = ProcessInfo.processInfo.systemUptime
                if curve.advance(power: meter.take(), seconds: now - last) {
                    for strip in self.strips { strip.setSpectrum(curve.levels) }
                }
                last = now
                if curve.levels != .zero {
                    heard = now
                    self.state = .listening
                } else if now - heard > 6 {
                    self.state = .quiet
                }
                let slow = self.state == .quiet || ProcessInfo.processInfo.isLowPowerModeEnabled
                try? await Task.sleep(nanoseconds: slow ? 80_000_000 : 33_333_333)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if let session { Task { [capture] in await capture.stop(session) } }
        session = nil
        for strip in strips { strip.setSpectrum(.zero) }
        strips.removeAll()
        state = .stopped
    }
}

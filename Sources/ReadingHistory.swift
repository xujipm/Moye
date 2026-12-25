import AppKit
import CryptoKit

/// Store positions, never file paths, selections' contents or document text.
/// The line and the fractional offset survive font, width and mode changes.
struct ReadingMark: Codable, Equatable {
    let key: String
    let caretLine: Int
    let column: Int
    let selection: Int
    let length: Int
    let firstLine: CGFloat  // -1 is a pinned bottom
    let preview: Pin?
    let readingPreview: Bool

    struct Pin: Codable, Equatable {
        let line: CGFloat
        let ratio: CGFloat
        func valid(_ lines: Lines) -> Bool {
            line.isFinite && ratio.isFinite && (0...CGFloat(lines.count)).contains(line) && (0...1).contains(ratio)
        }
    }
    func range(in text: NSString, lines: Lines) -> NSRange {
        guard lines.length == text.length, (0..<lines.count).contains(caretLine), column >= 0 else {
            return NSRange(location: 0, length: 0)
        }
        let row = lines.range(caretLine)
        let start = row.location + min(row.length, column)
        let end = start + (text.length == length ? min(max(0, selection), text.length - start) : 0)
        func boundary(_ i: Int) -> Int {
            i < text.length ? text.rangeOfComposedCharacterSequence(at: i).location : i
        }
        let safeStart = boundary(start)
        return NSRange(location: safeStart, length: boundary(end) - safeStart)
    }
}

@MainActor enum ReadingHistory {
    static let storageKey = "readingMarks.v1"
    static let capacity = 100
    static var enabled: Bool { Prefs.defaults.bool(forKey: "rememberReading") }

    static func key(for url: URL?) -> String? {
        guard let url, url.isFileURL else { return nil }
        let name = url.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        return Data(SHA256.hash(data: Data(name.utf8))).base64EncodedString()
    }
    static func entries(in defaults: UserDefaults = Prefs.defaults) -> [ReadingMark] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? PropertyListDecoder().decode([ReadingMark].self, from: data)) ?? []
    }
    static func store(_ mark: ReadingMark, in defaults: UserDefaults = Prefs.defaults) {
        var marks = entries(in: defaults)
        if marks.first == mark { return }
        marks.removeAll { $0.key == mark.key }
        marks.insert(mark, at: 0)
        if let data = try? PropertyListEncoder().encode(Array(marks.prefix(capacity))) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

extension Workspace {
    func checkpointSoon() {
        guard loaded, readingKey != nil, ReadingHistory.enabled else { return }
        checkpoint?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.savePosition() }
        checkpoint = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
    }
    func savePosition() {
        checkpoint?.cancel()
        checkpoint = nil
        guard loaded, ReadingHistory.enabled, let key = readingKey, !writer.hasMarkedText(),
            lines.length == (writer.string as NSString).length
        else { return }
        let selection = writer.selectedRange()
        guard selection.location != NSNotFound, NSMaxRange(selection) <= lines.length else { return }
        let row = lines.index(at: selection.location)
        let top: CGFloat
        if !editing {
            top = priorEditorLine
        } else {
            switch editorAnchor() {
            case .top: top = 0
            case .bottom: top = -1
            case .line(let value): top = value
            }
        }
        let web = (mode == 2 || !Prefs.sync) ? webPosition : editorPin()
        ReadingHistory.store(
            ReadingMark(
                key: key, caretLine: row, column: selection.location - lines.start(row),
                selection: selection.length,
                length: lines.length, firstLine: top, preview: web, readingPreview: mode == 2 && Prefs.sync))
    }

    func editorPin() -> ReadingMark.Pin? {
        let y = scroll.contentView.bounds.minY
        let maxY = writer.bounds.height - scroll.contentSize.height
        guard maxY > 1 else { return nil }
        let ratio = min(1, max(0, y / maxY))
        let focus = y + ratio * max(0, scroll.contentSize.height - 2 * writer.textContainerInset.height)
        return ReadingMark.Pin(line: writer.linePosition(lines, scrollY: focus), ratio: ratio)
    }

    func markForOpening() -> ReadingMark? {
        checkpoint?.cancel()
        webPosition = nil
        preview.openingPin = nil
        priorEditorLine = 0
        readingKey = ReadingHistory.key(for: doc?.fileURL)
        guard let readingKey, ReadingHistory.enabled,
            let mark = ReadingHistory.entries().first(where: { $0.key == readingKey })
        else { return nil }
        if let pin = mark.preview, pin.valid(lines) {
            webPosition = pin
            if mode == 2 || !Prefs.sync { preview.openingPin = pin }
            if mode == 2 && Prefs.sync { readingPosition = (pin.line, pin.ratio) }
        }
        priorEditorLine = mark.firstLine
        return mark
    }

    func restorePosition(_ mark: ReadingMark) {
        guard editing, writer.string.utf16.count == lines.length else { return }
        if mark.readingPreview, let webPosition, Prefs.sync {
            alignEditorToPreview(webPosition.line, webPosition.ratio)
        } else if mark.firstLine == -1 {
            restoreEditor(.bottom)
        } else if mark.firstLine > 0, mark.firstLine < CGFloat(lines.count) {
            restoreEditor(.line(mark.firstLine))
        }
        if mode == 3 {
            writer.live.update(in: writer, preservingPosition: true)
        } else if lines.usesViewport {
            writer.highlight()
        }
        syncPreview()
    }
}

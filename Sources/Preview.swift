import AppKit
import JavaScriptCore
import WebKit

struct Heading: Equatable {
    let level: Int
    let line: Int
    let title: String
    var embedded = false
    static func decode(_ value: Any?) -> [Heading] {
        (value as? [[String: Any]] ?? []).compactMap { obj in
            guard let level = obj["level"] as? Int, let line = obj["line"] as? Int,
                let title = obj["title"] as? String
            else { return nil }
            return Heading(level: level, line: line, title: title, embedded: obj["embedded"] as? Bool ?? false)
        }
    }
}

// Hidden WKWebViews can throttle callbacks. Reuse the same offline parser on a
// serial background actor for single-pane editing, without a DOM or a bridge.
private actor OutlineParser {
    static let shared = OutlineParser()
    private var function: JSValue?
    func parse(_ source: String) -> [Heading]? {
        if function == nil {
            guard let context = JSContext() else { return nil }
            context.evaluateScript(Asset.text("render.min.js"))
            function = context.objectForKeyedSubscript("moyeOutline")
        }
        guard let result = function?.call(withArguments: [source]), result.isArray else { return nil }
        return Heading.decode(result.toArray())
    }
}
enum Asset {
    static func url(_ name: String) -> URL { Bundle.main.resourceURL!.appendingPathComponent(name) }
    static func text(_ name: String) -> String { try! String(contentsOf: url(name), encoding: .utf8) }
}

@MainActor final class Preview: NSObject, WKNavigationDelegate {
    let web: WKWebView
    var folder: URL?
    var onReady: (() -> Void)?
    var onScroll: ((CGFloat, CGFloat) -> Void)?
    var onJump: ((Int) -> Void)?
    var onTask: ((Int) -> Void)?
    var onTable: ((Int, Int) -> Void)?
    var onCellFrame: ((String, [CGFloat]) -> Void)?
    var onPicture: ((Int, Int) -> Void)?
    var onHeadings: (([Heading]) -> Void)?
    var onError: ((Error) -> Void)?
    private(set) var ready = false
    private(set) var rendering = false
    private(set) var outlineOnly = false
    private var requested = 0
    var openingPin: ReadingMark.Pin?
    private(set) var readingWidth = LayoutPreferences.readingWidth
    private(set) var measuring = false
    func cancelMeasure() -> Bool {
        guard ready && measuring else { return false }
        measuring = false
        web.evaluateJavaScript("window.moyeCancelMeasure()", completionHandler: nil)
        return true
    }
    func stepMeasure(by points: Int) {
        guard ready && !measuring else { return }
        web.callAsyncJavaScript(
            "window.moyeStepMeasure(n)", arguments: ["n": points], in: nil, in: .page, completionHandler: nil)
    }
    func setReadingWidth(_ value: Int, fromWeb: Bool = false) {
        readingWidth = LayoutPreferences.normalized(value)
        Prefs.defaults.set(readingWidth, forKey: "readingWidth")
        if ready && !fromWeb {
            web.callAsyncJavaScript(
                "window.moyeMeasure(n)", arguments: ["n": readingWidth], in: nil, in: .page, completionHandler: nil)
        }
    }
    private static let source =
        Asset.text("render.min.js") + "\n;" + Asset.text("ReadingWidth.js") + "\n;" + Asset.text("Preview.js")
    private static let html = """
        <!doctype html><html lang="zh-CN"><head><meta charset="UTF-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data: https:; base-uri 'none'; form-action 'none'">
        <meta name="referrer" content="no-referrer">
        <style>\(Palette.css)\n\(Asset.text("Preview.css"))</style><style id="custom"></style></head>
        <body><article aria-label="实时预览"></article></body></html>
        """
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let bridge = Bridge()
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "moye")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 530, height: 640), configuration: config)
        super.init()
        bridge.owner = self
        web.navigationDelegate = self
        web.setAccessibilityLabel("Markdown 预览")
        web.allowsMagnification = true
        web.loadHTMLString(Self.html, baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        web.callAsyncJavaScript(
            "window.moyeMeasure(n)", arguments: ["n": readingWidth], in: nil, in: .page, completionHandler: nil)
        onReady?()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        requested += 1
        rendering = false
        measuring = false
        ready = false
        web.loadHTMLString(Self.html, baseURL: nil)
    }
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    func render(
        _ source: String, palette: Palette, size: CGFloat, sync: Bool, css: String, external: Bool,
        reload: Bool = false, outlineOnly: Bool = false, previewOnly: Bool = false, after: (() -> Void)? = nil
    ) {
        guard ready else { return }
        requested += 1
        rendering = true
        self.outlineOnly = outlineOnly
        let ticket = requested
        if outlineOnly {
            Task { [weak self] in
                let headings = await OutlineParser.shared.parse(source)
                guard let self, ticket == self.requested else { return }
                self.rendering = false
                if let headings {
                    self.onHeadings?(headings)
                    after?()
                } else {
                    self.render(
                        source, palette: palette, size: size, sync: sync, css: css,
                        external: external, previewOnly: previewOnly, after: after)
                }
            }
            return
        }
        let fonts = Typography()
        var options: [String: Any] = [
            "bodyFont": fonts.body, "codeFont": fonts.code, "previewOnly": previewOnly,
            "folder": folder?.path ?? "", "theme": palette.style, "size": size, "dark": palette.dark, "sync": sync,
            "css": css, "external": external, "reload": reload, "ticket": ticket,
        ]
        if let openingPin { options["opening"] = [openingPin.line, openingPin.ratio] }
        web.callAsyncJavaScript(
            "return window.moyeUpdate(source,opts)", arguments: ["source": source, "opts": options], in: nil,
            in: .page
        ) { [weak self] result in
            guard let self, ticket == self.requested else { return }
            self.rendering = false
            switch result {
            case .success(let output):
                self.openingPin = nil
                self.onHeadings?(Heading.decode(output))
                after?()
            case .failure(let error): self.onError?(error)
            }
        }
    }
    func scroll(line: CGFloat, ratio: CGFloat, force: Bool = false) {
        guard ready else { return }
        web.callAsyncJavaScript(
            "window.moyeScroll(line,ratio,force)", arguments: ["line": line, "ratio": ratio, "force": force],
            in: nil, in: .page, completionHandler: nil)
    }
    func capturePendingPosition(_ apply: @escaping (ReadingMark.Pin) -> Void) {
        guard ready, !rendering, !outlineOnly else { return }
        let ticket = requested
        web.evaluateJavaScript("window.moyePendingPosition()") { [weak self] value, _ in
            guard self?.requested == ticket, let pair = value as? [NSNumber], pair.count == 2 else { return }
            apply(ReadingMark.Pin(line: pair[0].doubleValue, ratio: pair[1].doubleValue))
        }
    }
    func run(_ code: String, arguments: [String: Any] = [:]) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(code, arguments: arguments, in: nil, in: .page) { result in
                continuation.resume(with: result)
            }
        }
    }
    func export(title: String) async throws -> String {
        let result = try await run("return await window.moyeExport(title)", arguments: ["title": title])
        guard let html = result as? String, !html.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        return html
    }
    func awaitAssets() async throws {
        _ = try await run("return await window.moyeReady()")
    }
    private final class Bridge: NSObject, WKScriptMessageHandlerWithReply {
        weak var owner: Preview?
        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
            replyHandler: @escaping (Any?, String?) -> Void
        ) {
            guard let owner, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
                let kind = body["kind"] as? String
            else {
                replyHandler(nil, "invalid")
                return
            }
            let value = body["value"]
            if ["jump", "task", "table", "picture", "tableHover", "tableFrame", "copyCode"].contains(kind),
                body["ticket"] as? Int != owner.requested
            {
                replyHandler(nil, nil)
                return
            }
            switch kind {
            case "copyCode":
                guard let text = value as? String else {
                    replyHandler(false, nil)
                    return
                }
                replyHandler(CodeClipboard.put(text), nil)
                return
            case "measuring": owner.measuring = value as? Bool ?? false
            case "readingWidth":
                if let n = value as? Int { owner.setReadingWidth(n, fromWeb: true) }
            case "scroll":
                if let pair = value as? [NSNumber], pair.count == 2 {
                    owner.onScroll?(pair[0].doubleValue, pair[1].doubleValue)
                }
            case "jump":
                if let line = value as? Int { owner.onJump?(line) }
            case "tableFrame", "tableHover":
                if let array = value as? [NSNumber], array.count <= 10 {
                    owner.onCellFrame?(kind, array.map { CGFloat($0.doubleValue) })
                }
            case "task":
                if let line = value as? Int { owner.onTask?(line) }
            case "table":
                if let cell = value as? [Int], cell.count == 2, cell[0] >= 0, cell[1] >= 0 {
                    owner.onTable?(cell[0], cell[1])
                }
            case "picture":
                if let args = value as? [Int], args.count == 2, args[0] >= 0,
                    (-1...4096).contains(args[1])
                {
                    owner.onPicture?(args[0], args[1])
                }
            case "link":
                if let raw = value as? String, let url = URL(string: raw),
                    ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
                {
                    NSWorkspace.shared.open(url)
                }
            case "document":
                if let path = value as? String, let folder = owner.folder,
                    let url = LocalFiles.resolve(path, in: folder, extensions: ["md", "mdown", "markdown", "txt"])
                {
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                        if let error { NSApp.presentError(error) }
                    }
                }
            case "image":
                guard let path = value as? String, let folder = owner.folder else {
                    replyHandler("", nil)
                    return
                }
                Task {
                    let result = await Task.detached(priority: .userInitiated) {
                        LocalFiles.image(path, in: folder)
                    }.value
                    replyHandler(result ?? "", nil)
                }
                return
            default: break
            }
            replyHandler(true, nil)
        }
    }
}

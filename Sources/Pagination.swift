import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// Lay out A4 pages or a continuous PNG away from the live preview.
/// WebKit produces vector page fragments. Core Graphics places each fragment on paper.
@MainActor final class Pagination: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private var waiter: CheckedContinuation<Void, Error>?
    private let width: CGFloat = 676
    private let height: CGFloat = 1004
    private let margin: CGFloat = 44
    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        waiter?.resume()
        waiter = nil
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        waiter?.resume(throwing: error)
        waiter = nil
    }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        waiter?.resume(throwing: error)
        waiter = nil
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        waiter?.resume(throwing: CocoaError(.fileReadUnknown))
        waiter = nil
    }
    // Quartz reconstructs PDF text from glyph IDs. Some macOS fonts share IDs between
    // ideographs and unrelated radical code points. Keep the chosen face except for
    // those collisions, which would otherwise break copy and search in the PDF.
    private static let printFaces: String = {
        func faces(_ name: String, _ original: String, _ regular: [String], _ bold: [String]) -> String {
            let font = CTFontCreateWithName(original as CFString, 16, nil)
            let characters = Array(UInt16(0x2E80)...UInt16(0x9FFF))
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            var radicals: Set<CGGlyph> = []
            var ranges: [String] = []
            for (c, glyph) in zip(characters, glyphs) where glyph != 0 {
                if c <= 0x2FDF {
                    radicals.insert(glyph)
                } else if c >= 0x3400, radicals.contains(glyph) {
                    ranges.append("U+" + String(c, radix: 16))
                }
            }
            guard !ranges.isEmpty else { return "" }
            return [(regular, 400), (bold, 600)].map { candidates, weight in
                let sources = candidates.map { "local(\"\($0)\")" }.joined(separator: ",")
                return """
                    @font-face {font-family:\(name);src:\(sources);font-weight:\(weight);
                      unicode-range:\(ranges.joined(separator: ","))}
                    """
            }.joined(separator: "\n")
        }
        // Local alternatives only. Some Macs have just the standard set of CJK fonts.
        let kai = ["SIL-Kai-Reg-Jian", "STFangsong", "SimSong-Regular", "ArialUnicodeMS"]
        return faces(
            "MoyePrintSans", "PingFang SC",
            ["STXihei", "STYuanti-SC-Regular", "ArialUnicodeMS", "HiraginoSansGB-W3"],
            ["STHeiti", "STYuanti-SC-Bold", "ArialUnicodeMS", "HiraginoSansGB-W6"])
            + faces(
                "MoyePrintSong", "Songti SC",
                ["SimSong-Regular", "STFangsong", "ArialUnicodeMS", "STKaitiSC-Regular"],
                ["SimSong-Bold", "STSongti-SC-Black", "ArialUnicodeMS", "STKaitiSC-Bold"])
            + faces("MoyePrintKai", "Kaiti SC", kai, kai)
    }()
    private static let paginate = """
        const style=document.documentElement.style
        if(!continuous) for(const key of ['--body','--head','--mono']){
          const value=style.getPropertyValue(key).trim()
          const first=value.split(',')[0].replace(/"/g,'')
          if(first==='Songti SC') style.setProperty(key,'MoyePrintSong,'+value)
          if(first==='Kaiti SC') style.setProperty(key,'MoyePrintKai,'+value)
          if(['PingFang SC','-apple-system','ui-monospace'].includes(first))
            style.setProperty(key,'MoyePrintSans,'+value)
        }
        void document.body.offsetHeight
        await Promise.all(Array.from(document.images,im=>im.decode().catch(()=>{})))
        await document.fonts.ready
        const art=document.querySelector('article')
        const end=Math.ceil(art.getBoundingClientRect().bottom)
        if(continuous) return [0,Math.max(1,end)]
        const intervals=[]
        const keep=(a,b)=>{if (b-a<height-2 && b>a) intervals.push([Math.floor(a),Math.ceil(b)])}
        for(const el of art.querySelectorAll('p,li,pre,blockquote,tr,img,h1,h2,h3,h4,h5,h6')) {
          const box=el.getBoundingClientRect()
          if(/^H[1-6]$/.test(el.tagName) && el.nextElementSibling) {
            const next=el.nextElementSibling.getBoundingClientRect()
            keep(box.top,Math.min(next.bottom,next.top+38))
          } else keep(box.top,box.bottom)
        }
        const walker=document.createTreeWalker(art,NodeFilter.SHOW_TEXT)
        const range=new Range()
        while(walker.nextNode()){
          range.selectNodeContents(walker.currentNode)
          for(const box of range.getClientRects()) keep(box.top,box.bottom)
        }
        intervals.sort((a,b)=>a[0]-b[0])
        const result=[0]
        let start=0, cursor=0
        while(end-start>height) {
          let cut=start+height
          while (cursor<intervals.length && intervals[cursor][1]<=start) cursor++
          let prev=cut+1
          while(prev>cut) {
            prev=cut
            for(let i=cursor;i<intervals.length && intervals[i][0]<cut;i++){
              const [a,b]=intervals[i]
              if(b>cut && a>start+2) cut=a
            }
          }
          if(cut<=start) throw new Error('invalid page break')
          result.push(cut)
          start=cut
        }
        result.push(Math.max(start+1,end))
        return result
        """
    private static let imageWidth: CGFloat = 640
    private func layout(_ html: String, image: Bool, illustrated: Bool) async throws -> [CGFloat] {
        let pageWidth = image ? Self.imageWidth : width
        web.setFrameSize(CGSize(width: pageWidth, height: height))
        let paperCSS: String
        if image {
            // A continuous sheet has room for the painting below the article.
            let inset = illustrated ? 176 : 44
            paperCSS = """
                :root {--size:20px!important;font-size:20px!important;background:var(--paper)!important}
                article {padding:44px 40px \(inset)px!important}
                table.wide {font-size:15px!important}
                table.dense {font-size:13px!important}
                """
        } else {
            paperCSS = """
                \(Self.printFaces)
                :root {--size:14.66667px!important;font-size:11pt!important;background:white!important}
                /* WebKit simulates heavy Kai by drawing several copies of the same text. */
                * {font-synthesis:style!important}
                article {padding:0!important}
                table.wide {font-size:9pt!important}
                table.dense {font-size:8.3pt!important}
                img {max-height:970px!important;object-fit:contain}
                """
        }
        let css = """
            <style>
            \(paperCSS)
            :root {color-scheme:light!important}
            body,html {padding:0!important;margin:0!important}
            article {max-width:none!important;margin:0!important}
            .table-wrap {overflow:visible!important}
            table.wide {min-width:0!important;line-height:1.45}
            table.wide td,table.wide th {min-width:0!important;padding:5px!important;overflow-wrap:anywhere}
            pre {white-space:pre-wrap!important;overflow-wrap:anywhere!important}
            * {animation:none!important;transition:none!important}
            </style>
            """
        let safe = html.replacingOccurrences(of: "</head>", with: css + "</head>")
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            waiter = c
            web.loadHTMLString(safe, baseURL: nil)
        }
        return try await withCheckedThrowingContinuation { cont in
            web.callAsyncJavaScript(
                Self.paginate, arguments: ["height": height, "continuous": image],
                in: nil, in: .defaultClient
            ) { result in
                do {
                    guard let nums = try result.get() as? [NSNumber], nums.count >= 2 else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    cont.resume(returning: nums.map { CGFloat($0.doubleValue) })
                } catch { cont.resume(throwing: error) }
            }
        }
    }
    private func fragment(_ rect: CGRect) async throws -> Data {
        let config = WKPDFConfiguration()
        config.rect = rect
        return try await withCheckedThrowingContinuation { cont in
            web.createPDF(configuration: config) { cont.resume(with: $0) }
        }
    }

    /// Keep the PDF text as glyphs. A PNG uses the same fragments on
    /// one bitmap, with integer boundaries and no inter-page gutters.
    @discardableResult
    private func place(_ bytes: Data, in ctx: CGContext, at point: CGPoint, width: CGFloat) throws -> CGFloat {
        guard let provider = CGDataProvider(data: bytes as CFData), let fragment = CGPDFDocument(provider),
            let page = fragment.page(at: 1)
        else { throw CocoaError(.fileWriteUnknown) }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { throw CocoaError(.fileWriteUnknown) }
        let scale = width / box.width
        let bottom = point.y - box.height * scale
        ctx.saveGState()
        ctx.translateBy(x: point.x, y: bottom)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.clip(to: box)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
        return bottom
    }

    func make(_ html: String, footer: PageTheme? = nil) async throws -> Data {
        let starts = try await layout(html, image: false, illustrated: false)
        let art = try await FooterArtwork.load(footer)
        let output = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let consumer = CGDataConsumer(data: output),
            let ctx = CGContext(consumer: consumer, mediaBox: &paper, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        for (a, b) in zip(starts, starts.dropFirst()) {
            let bytes = try await fragment(CGRect(x: 0, y: a, width: width, height: b - a))
            ctx.beginPDFPage(nil)
            let bottom = try place(
                bytes, in: ctx, at: CGPoint(x: margin, y: paper.height - margin),
                width: paper.width - 2 * margin)
            art?.draw(in: ctx, width: paper.width, clearance: bottom, last: b == starts.last)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return output as Data
    }

    func image(_ html: String, footer: PageTheme? = nil) async throws -> Data {
        let limits = try await layout(html, image: true, illustrated: footer != nil)
        let total = limits[1]
        let scale = try Self.imageScale(height: total)
        let width = Self.imageWidth
        let art = try await FooterArtwork.load(footer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(width * scale), height: Int(total * scale),
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: total))
        let strip: CGFloat = 2048
        var offset: CGFloat = 0
        while offset < total {
            try Task.checkCancellation()
            let rect = CGRect(x: 0, y: offset, width: width, height: min(strip, total - offset))
            let data = try await fragment(rect)
            try autoreleasepool {
                _ = try place(data, in: context, at: CGPoint(x: 0, y: total - offset), width: width)
            }
            offset = rect.maxY
        }
        art?.draw(in: context, width: width, clearance: 176, last: true)
        guard let picture = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return try await Self.encode(picture)
    }

    /// Bound the bitmap before allocating it, never silently crop the ending.
    static func imageScale(height: CGFloat) throws -> CGFloat {
        guard height.isFinite, height > 0, height <= 32_768 else { throw LongImageError() }
        return height <= 12_288 ? 2 : 1
    }
    private struct LongImageError: LocalizedError {
        var errorDescription: String? { "这篇文稿太长，无法完整放进一张图片。" }
        var recoverySuggestion: String? { "请导出为 PDF，或分篇导出长图。" }
    }
    private nonisolated static func encode(_ image: CGImage) async throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return output as Data
    }
}

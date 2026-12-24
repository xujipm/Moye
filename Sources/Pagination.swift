import PDFKit
import WebKit

/// Use an isolated A4-width layout, independent of the live preview width and zoom.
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
    private static let paginate = """
        await Promise.all(Array.from(document.images,im=>im.decode().catch(()=>{})))
        await document.fonts.ready
        const art=document.querySelector('article')
        const end=Math.ceil(art.getBoundingClientRect().bottom)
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
    func make(_ html: String) async throws -> Data {
        let css = """
            <style>
            :root { --size:14.66667px!important; font-size:11pt!important;background:white!important; color-scheme:light!important }
            :root:not([data-theme="paper"]) { --body:"Helvetica Neue","Hiragino Sans GB",sans-serif }
            body,html {padding:0!important;margin:0!important}
            article { padding:0!important; max-width:none!important; margin:0!important }
            .table-wrap {overflow:visible!important}
            table.wide {min-width:0!important;font-size:9pt!important;line-height:1.45}
            table.dense {font-size:8.3pt!important}
            table.wide td,table.wide th {min-width:0!important;padding:5px!important;overflow-wrap:anywhere}
            img {max-height:970px!important;object-fit:contain}
            pre {white-space:pre-wrap!important;overflow-wrap:anywhere!important}
            * {animation:none!important;transition:none!important}
            </style>
            """
        let safe = html.replacingOccurrences(of: "</head>", with: css + "</head>")
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            waiter = c
            web.loadHTMLString(safe, baseURL: nil)
        }
        let starts: [CGFloat] = try await withCheckedThrowingContinuation { cont in
            web.callAsyncJavaScript(Self.paginate, arguments: ["height": height], in: nil, in: .defaultClient) {
                result in
                do {
                    guard let nums = try result.get() as? [NSNumber], nums.count >= 2 else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    cont.resume(returning: nums.map { CGFloat($0.doubleValue) })
                } catch { cont.resume(throwing: error) }
            }
        }
        let output = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let consumer = CGDataConsumer(data: output),
            let ctx = CGContext(consumer: consumer, mediaBox: &paper, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        for (a, b) in zip(starts, starts.dropFirst()) {
            let config = WKPDFConfiguration()
            config.rect = CGRect(x: 0, y: a, width: width, height: b - a)
            let bytes: Data = try await withCheckedThrowingContinuation { cont in
                web.createPDF(configuration: config) { cont.resume(with: $0) }
            }
            guard let provider = CGDataProvider(data: bytes as CFData), let fragment = CGPDFDocument(provider),
                let page = fragment.page(at: 1)
            else { throw CocoaError(.fileWriteUnknown) }
            let box = page.getBoxRect(.mediaBox)
            let scale = (paper.width - 2 * margin) / box.width
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: margin, y: paper.height - margin - box.height * scale)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.clip(to: box)
            ctx.drawPDFPage(page)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return output as Data
    }
}

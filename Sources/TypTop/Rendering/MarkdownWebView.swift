import SwiftUI
import WebKit

/// Reading view: renders Markdown as HTML in a WKWebView.
/// Relative links/images resolve against the document's folder. Links to other .md files
/// open in TypTop; web links open in the default browser.
struct MarkdownWebView: NSViewRepresentable {
    let markdown: String
    let baseURL: URL?
    /// Height of the toolbar covering the top of the view.
    var topInset: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if #available(macOS 26.0, *) {
            // Tells WebKit the toolbar covers this strip: content starts below it, scrolls under it,
            // and WebKit adds the system's soft scroll-edge (Liquid Glass) blur behind the toolbar.
            if webView.obscuredContentInsets.top != topInset {
                webView.obscuredContentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            }
            context.coordinator.render(markdown: markdown, baseURL: baseURL, extraTopPadding: 0, in: webView)
        } else {
            context.coordinator.render(markdown: markdown, baseURL: baseURL, extraTopPadding: topInset, in: webView)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.cleanUp()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private var lastMarkdown: String?
        private var lastBaseURL: URL?
        private var lastTopPadding: CGFloat = 0
        /// Rendered page is written to a temp file so WebKit may load local images next to the document.
        private let pageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypTop-\(UUID().uuidString).html")

        func render(markdown: String, baseURL: URL?, extraTopPadding: CGFloat, in webView: WKWebView) {
            guard markdown != lastMarkdown || baseURL != lastBaseURL || extraTopPadding != lastTopPadding else { return }
            lastTopPadding = extraTopPadding
            let sameDocument = baseURL == lastBaseURL && lastMarkdown != nil
            lastMarkdown = markdown
            lastBaseURL = baseURL

            let html = MarkdownRenderer.htmlPage(for: markdown, baseURL: baseURL, extraTopPadding: extraTopPadding)
            do {
                try html.write(to: pageURL, atomically: true, encoding: .utf8)
                if sameDocument {
                    // Keep the reading position when the same file is re-rendered (e.g. edited elsewhere).
                    webView.evaluateJavaScript("window.scrollY") { [weak webView, pageURL] y, _ in
                        guard let webView else { return }
                        webView.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                        self.pendingScrollY = y as? Double
                    }
                } else {
                    webView.loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
                }
            } catch {
                webView.loadHTMLString(html, baseURL: baseURL)
            }
        }

        private var pendingScrollY: Double?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let y = pendingScrollY {
                webView.evaluateJavaScript("window.scrollTo(0, \(y))")
                pendingScrollY = nil
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            // In-page anchors (#section). With <base> set they resolve against the document folder.
            if url.isFileURL, let fragment = url.fragment,
               url.path == pageURL.path || url.path == lastBaseURL?.path || url.path + "/" == lastBaseURL?.path {
                let id = fragment.replacingOccurrences(of: "'", with: "\\'")
                webView.evaluateJavaScript("document.getElementById('\(id)')?.scrollIntoView({behavior:'smooth'})")
                return
            }
            if url.isFileURL, ["md", "markdown", "mdown", "mkd", "mkdn"].contains(url.pathExtension.lowercased()) {
                Task { @MainActor in AppState.shared.open(url) }
            } else {
                NSWorkspace.shared.open(url)
            }
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: pageURL)
        }
    }
}

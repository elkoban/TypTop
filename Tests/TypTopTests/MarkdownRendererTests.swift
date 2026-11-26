import Testing
@testable import TypTop

struct MarkdownRendererTests {
    @Test func blocksAreTaggedWithTheirSourceLines() {
        let md = "# Title\n\nFirst paragraph\nstill first\n\n- a\n- b\n\n```\ncode\n```\n"
        let html = MarkdownRenderer.annotatedBody(for: md)
        #expect(html.contains("<h1 data-line=\"0\" data-end=\"1\">"))
        #expect(html.contains("<p data-line=\"2\" data-end=\"4\">"))
        #expect(html.contains("<ul data-line=\"5\" data-end=\"7\">"))
        #expect(html.contains("<pre data-line=\"8\" data-end=\"11\">"))
    }

    @Test func pageIncludesAnchorScript() {
        let page = MarkdownRenderer.htmlPage(for: "Hello", baseURL: nil, extraTopPadding: 52)
        #expect(page.contains("typtopScrollToLine"))
        #expect(page.contains("window.typtopTopInset = 52;"))
    }
}

import AppKit
import WebKit

/// Loads a rendered page in a real WKWebView and checks the page's scroll ↔ source-line mapping.
@MainActor
@Suite struct PreviewAnchorTests {
    private final class LoadWaiter: NSObject, WKNavigationDelegate {
        var continuation: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            continuation?.resume(); continuation = nil
        }
    }

    private func js(_ webView: WKWebView, _ script: String) async throws -> Double {
        let value = try await webView.evaluateJavaScript(script)
        return (value as? NSNumber)?.doubleValue ?? .nan
    }

    @Test func scrollToLineAndReadBack() async throws {
        let md = (0..<150).map { $0 % 10 == 0 ? "## Section \($0)\n" : "Paragraph \($0) with text.\n" }.joined(separator: "\n")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        let webView = WKWebView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(webView)
        let waiter = LoadWaiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { c in
            waiter.continuation = c
            webView.loadHTMLString(MarkdownRenderer.htmlPage(for: md, baseURL: nil), baseURL: nil)
        }
        // Source lines: paragraph N is on line 2N. Aim 30% into paragraph 61 (line 122).
        _ = try? await webView.evaluateJavaScript("typtopScrollToLine(122.3); 0")
        let scrolled = try await js(webView, "scrollY")
        #expect(scrolled > 1000)
        let line = try await js(webView, "typtopAnchorLine()")
        #expect(abs(line - 122.3) < 0.1)

        _ = try? await webView.evaluateJavaScript("scrollTo(0, 0); 0")
        #expect(try await js(webView, "typtopAnchorLine()") == 0)
        withExtendedLifetime(window) {}
    }
}

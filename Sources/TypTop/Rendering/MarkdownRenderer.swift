import Foundation
import Markdown

/// Turns Markdown into a full HTML page. Uses Apple's swift-markdown (CommonMark + GitHub tables,
/// strikethrough, task lists). Styling lives in `ReaderStyle.css` so themes can be added later.
enum MarkdownRenderer {
    /// `extraTopPadding` pushes content below a toolbar on systems without `obscuredContentInsets`.
    static func htmlPage(for markdown: String, baseURL: URL?, extraTopPadding: CGFloat = 0) -> String {
        let body = HTMLFormatter.format(markdown)
        let base = baseURL.map { "<base href=\"\(escape($0.absoluteString))\">" } ?? ""
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        \(base)
        <style>\(ReaderStyle.css)</style>
        \(extraTopPadding > 0 ? "<style>body { padding-top: \(Int(extraTopPadding) + 40)px; }</style>" : "")
        </head>
        <body><article class="markdown-body">
        \(body)
        </article></body>
        </html>
        """
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
    }
}

import Foundation
import Markdown

/// Turns Markdown into a full HTML page. Uses Apple's swift-markdown (CommonMark + GitHub tables,
/// strikethrough, task lists). Styling lives in `ReaderStyle.css` so themes can be added later.
enum MarkdownRenderer {
    /// `extraTopPadding` pushes content below a toolbar on systems without `obscuredContentInsets`.
    static func htmlPage(for markdown: String, baseURL: URL?, extraTopPadding: CGFloat = 0) -> String {
        let body = annotatedBody(for: markdown)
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
        </article>
        <script>window.typtopTopInset = \(Int(extraTopPadding));\(anchorScript)</script>
        </body>
        </html>
        """
    }

    /// The HTML body, with every top-level block tagged with the source lines it came from:
    /// `data-line` (0-based first line) and `data-end` (0-based line after the block). The page
    /// script uses these to map between scroll position and source line (see `ScrollAnchorStore`).
    static func annotatedBody(for markdown: String) -> String {
        let document = Document(parsing: markdown)
        var out = ""
        for block in document.children {
            var html = HTMLFormatter.format(block)
            if let range = block.range, let insertAt = openingTagNameEnd(in: html) {
                let start = range.lowerBound.line - 1
                // A range ending at column 1 stops at the start of the next line, which isn't part of the block.
                let lastLine = range.upperBound.column == 1 ? range.upperBound.line - 1 : range.upperBound.line
                let end = max(start + 1, lastLine)
                html.insert(contentsOf: " data-line=\"\(start)\" data-end=\"\(end)\"", at: insertAt)
            }
            out += html
        }
        return out
    }

    /// Index just after the element name of the HTML's opening tag (`<p|>`), if it starts with one.
    private static func openingTagNameEnd(in html: String) -> String.Index? {
        guard html.first == "<" else { return nil }
        var i = html.index(after: html.startIndex)
        guard i < html.endIndex, html[i].isLetter else { return nil }
        while i < html.endIndex, html[i].isLetter || html[i].isNumber { i = html.index(after: i) }
        return i
    }

    /// Maps between the page's scroll position and a fractional source line.
    /// `typtopTopInset` is how much of the viewport's top a toolbar covers (0 when WebKit already
    /// excludes it via `obscuredContentInsets`). Scroll changes are reported to the app.
    private static let anchorScript = """
    (function () {
      function blocks() {
        var list = [];
        document.querySelectorAll('[data-line]').forEach(function (el) {
          var r = el.getBoundingClientRect();
          list.push({ s: +el.dataset.line, e: +el.dataset.end, top: r.top + scrollY, bottom: r.bottom + scrollY });
        });
        return list;
      }
      function lerp(a, b, t) { return a + (b - a) * Math.min(Math.max(t, 0), 1); }
      window.typtopAnchorLine = function () {
        var y = scrollY + window.typtopTopInset, b = blocks(), prev = null;
        if (y <= 0 || !b.length) return 0;
        for (var i = 0; i < b.length; i++) {
          var k = b[i];
          if (y < k.top) {   // in the gap before this block
            if (!prev) return lerp(0, k.s, y / Math.max(k.top, 1));
            return lerp(prev.e, k.s, (y - prev.bottom) / Math.max(k.top - prev.bottom, 1));
          }
          if (y < k.bottom) return lerp(k.s, k.e, (y - k.top) / Math.max(k.bottom - k.top, 1));
          prev = k;
        }
        return prev.e;
      };
      window.typtopScrollToLine = function (line) {
        var b = blocks(), prev = null, y = null;
        for (var i = 0; i < b.length && y === null; i++) {
          var k = b[i];
          if (line < k.s) {
            y = prev ? lerp(prev.bottom, k.top, (line - prev.e) / Math.max(k.s - prev.e, 1e-9))
                     : lerp(0, k.top, line / Math.max(k.s, 1e-9));
          } else if (line < k.e) {
            y = lerp(k.top, k.bottom, (line - k.s) / (k.e - k.s));
          }
          prev = k;
        }
        if (y === null) y = document.documentElement.scrollHeight;
        window.scrollTo(0, y - window.typtopTopInset);
      };
      var queued = false;
      addEventListener('scroll', function () {
        if (queued) return;
        queued = true;
        requestAnimationFrame(function () {
          queued = false;
          var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.typtopAnchor;
          if (h) h.postMessage(window.typtopAnchorLine());
        });
      }, { passive: true });
    })();
    """

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
    }
}

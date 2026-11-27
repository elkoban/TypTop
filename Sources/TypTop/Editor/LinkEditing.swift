import AppKit
import TypTopCore

/// Links in the formatted view: accent-coloured text that opens when clicked. A small pencil appears next to a link
/// while the pointer is over it; clicking that puts the cursor in the link, which shows its syntax for editing.
extension MarkdownTextView.Coordinator {
    struct LinkHit {
        var span: Int
        var destination: String
        /// The text of the link, as rectangles in the text view (one per line it covers).
        var textRects: [NSRect]
        /// The edit icon, right after the text. `nil` for a link with no syntax to edit (a bare URL).
        var iconRect: NSRect?
        /// Where the cursor goes to edit the link.
        var editLocation: Int
    }

    static let linkIconSize: CGFloat = 16

    /// The links that can be clicked: those whose syntax is hidden (a link being edited is ordinary text).
    func linkHits() -> [LinkHit] {
        guard let textView, styler.style == .formatted, let lm = textView.layoutManager, let tc = textView.textContainer,
              styler.spansLength == textView.textStorage?.length, lm.numberOfGlyphs > 0 else { return [] }
        let origin = textView.textContainerOrigin
        let length = (textView.string as NSString).length
        var hits: [LinkHit] = []
        for (i, span) in styler.spans.enumerated() {
            guard case .link(let destination?) = span.kind, !destination.isEmpty, NSMaxRange(span.range) <= length,
                  !styler.isSpanActive(i) else { continue }
            let hasSyntax = span.markers.count == 2
            let text = hasSyntax ? NSRange(location: NSMaxRange(span.markers[0]), length: span.markers[1].location - NSMaxRange(span.markers[0])) : span.range
            guard text.length > 0 else { continue }
            let glyphs = lm.glyphRange(forCharacterRange: text, actualCharacterRange: nil)
            var rects: [NSRect] = []
            lm.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { rect, _ in
                rects.append(rect.offsetBy(dx: origin.x, dy: origin.y))
            }
            // A linked picture on its own line (a banner): the picture is what's clicked.
            if let storage = textView.textStorage, let manager = lm as? CheckboxLayoutManager,
               storage.attribute(.typtopImageLine, at: text.location, effectiveRange: nil) != nil,
               let picture = manager.blockImageRect(atLine: (storage.string as NSString).lineRange(for: NSRange(location: text.location, length: 0)).location,
                                                    origin: origin) {
                rects = [picture]
            }
            guard let last = rects.last else { continue }
            let icon = hasSyntax && textView.isEditable
                ? NSRect(x: last.maxX + 3, y: last.midY - Self.linkIconSize / 2, width: Self.linkIconSize, height: Self.linkIconSize) : nil
            hits.append(LinkHit(span: i, destination: destination, textRects: rects, iconRect: icon,
                                editLocation: hasSyntax ? span.markers[1].location : NSMaxRange(span.range)))
        }
        return hits
    }

    /// A heading to scroll to once the Markdown file a link opened has loaded (the part of the link after `#`).
    @MainActor static var pendingFragment: String?

    /// Opens a link: `#…` scrolls to that heading of this document; another Markdown file opens in TypTop (at the
    /// heading after its `#`, if there is one); anything else opens in its app.
    func openLink(_ destination: String) {
        if destination.hasPrefix("#") {
            if !scrollToHeading(destination) { NSSound.beep() }
            return
        }
        guard let url = Self.resolve(destination, relativeTo: parent.baseURL) else { return }
        if url.isFileURL, ["md", "markdown", "mdown", "mkd", "mkdn"].contains(url.pathExtension.lowercased()) {
            let fragment = destination.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init)
            if url.standardizedFileURL == AppState.shared.document?.url?.standardizedFileURL {
                if let fragment, !scrollToHeading(fragment) { NSSound.beep() }
                return
            }
            Self.pendingFragment = fragment
            AppState.shared.open(url)
            // Not opened after all (cancelled, or it couldn't be read): don't jump in some later document.
            if AppState.shared.document?.url?.standardizedFileURL != url.standardizedFileURL { Self.pendingFragment = nil }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Scrolls so the heading that `fragment` names (GitHub's anchors, see `HeadingAnchors`) is at the top.
    /// Returns whether there is such a heading.
    @discardableResult
    func scrollToHeading(_ fragment: String) -> Bool {
        guard let textView, let scrollView = textView.enclosingScrollView,
              let location = HeadingAnchors.location(of: fragment, in: textView.string) else { return false }
        let line = Self.lineNumber(at: location, in: textView.string as NSString)
        scroll(toAnchorLine: Double(line), in: scrollView)
        return true
    }

    /// Puts the cursor at the end of the link's text, which shows its syntax.
    func editLink(_ hit: LinkHit) {
        guard let textView, textView.isEditable else { return }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: hit.editLocation, length: 0))
        styler.suppressReveal = false
        revealForSelection(userInitiated: true)
    }
}

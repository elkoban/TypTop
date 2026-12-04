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
    /// The room made after a hovered link for its edit icon (the icon and a little space on either side).
    static var linkIconRoom: CGFloat { linkIconSize + 6 }

    /// Makes room for the edit icon of the link (`span`) under the pointer, so it doesn't cover the next word: the
    /// rest of the link's line is drawn moved right, into the margin if need be; `nil` puts it back. Nothing is laid
    /// out again (no line wraps differently, nothing below moves) and the text doesn't change.
    /// `animated`: the line slides aside (and back) and the icon fades in, instead of jumping.
    func makeRoomForLinkIcon(_ span: Int?, animated: Bool = true) {
        guard let textView, let lm = textView.layoutManager as? CheckboxLayoutManager else { return }
        guard let span, textView.isEditable, span < styler.spans.count, case .link = styler.spans[span].kind,
              styler.spans[span].markers.count == 2, let storage = textView.textStorage,
              styler.spans[span].markers[1].location > NSMaxRange(styler.spans[span].markers[0]),
              styler.spans[span].markers[1].location <= storage.length else {
            // Off the link: slide back, then stop shifting.
            animateLinkRoom(to: 0, animated: animated) { [weak self] in
                self?.linkRoomRange = nil
                (self?.textView?.layoutManager as? CheckboxLayoutManager)?.shiftedGlyphs = nil
            }
            return
        }
        // From the glyph after the link's text to the end of its line (none when the link ends its line).
        let lastText = styler.spans[span].markers[1].location - 1
        var line = NSRange(location: 0, length: 0)
        _ = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: lastText), effectiveRange: &line)
        let from = lm.glyphIndexForCharacter(at: lastText) + 1
        let range = from < NSMaxRange(line) ? NSRange(location: from, length: NSMaxRange(line) - from) : nil
        if range != linkRoomRange {
            // Another link (or the first): its line starts from where it is.
            lm.shiftedGlyphs = nil
            linkRoomRange = range
            setLinkRoomProgress(0)
        }
        animateLinkRoom(to: 1, animated: animated, then: nil)
    }

    /// How far the room is made (0: not at all, 1: fully): the line's shift and the icon's opacity follow it.
    private func setLinkRoomProgress(_ progress: CGFloat) {
        linkRoomProgress = progress
        textView?.linkIconOpacity = progress
        if let range = linkRoomRange, let lm = textView?.layoutManager as? CheckboxLayoutManager {
            lm.shiftedGlyphs = (range, (progress * Self.linkIconRoom).rounded())
        }
    }

    /// Eases the progress to `target` over a moment (at once when not `animated`), then calls `then`.
    private func animateLinkRoom(to target: CGFloat, animated: Bool, then: (() -> Void)?) {
        linkRoomTimer?.invalidate()
        linkRoomTimer = nil
        let start = linkRoomProgress
        guard animated, start != target else {
            setLinkRoomProgress(target)
            then?()
            return
        }
        let began = Date()
        let duration = 0.15 * Double(abs(target - start)) // part of the way: part of the time
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let t = min(Date().timeIntervalSince(began) / max(duration, 0.001), 1)
                let eased = 1 - pow(1 - t, 3) // ease out: quick start, gentle stop
                self.setLinkRoomProgress(start + (target - start) * CGFloat(eased))
                if t >= 1 {
                    timer.invalidate()
                    self.linkRoomTimer = nil
                    then?()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        linkRoomTimer = timer
    }

    /// The links that can be clicked: those whose syntax is hidden (a link being edited is ordinary text).
    func linkHits() -> [LinkHit] {
        guard let textView, styler.style == .formatted, let lm = textView.layoutManager, let tc = textView.textContainer,
              styler.spansLength == textView.textStorage?.length, lm.numberOfGlyphs > 0 else { return [] }
        let origin = textView.textContainerOrigin
        let length = (textView.string as NSString).length
        var hits: [LinkHit] = []
        for (i, span) in styler.spans.enumerated() {
            let footnote = LiveMarkdownStyler.footnoteLink(span.kind)
            guard let destination = footnote ?? { if case .link(let d?) = span.kind { d } else { nil } }(), !destination.isEmpty,
                  NSMaxRange(span.range) <= length, !styler.isSpanActive(i) else { continue }
            let hasSyntax = span.markers.count == 2 && footnote == nil
            let text = hasSyntax || footnote != nil ? NSRange(location: NSMaxRange(span.markers[0]), length: span.markers[1].location - NSMaxRange(span.markers[0])) : span.range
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

    /// Opens a link that isn't TypTop's in its app (the browser…); tests look instead.
    @MainActor static var openInApp: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// A heading to scroll to once the Markdown file a link opened has loaded (the part of the link after `#`).
    @MainActor static var pendingFragment: String?

    /// Opens a link: `#…` scrolls to that heading of this document; another Markdown file opens in TypTop (at the
    /// heading after its `#`, if there is one); anything else opens in its app.
    func openLink(_ destination: String) {
        if destination.hasPrefix("footnote") {
            if !goToFootnote(destination) { NSSound.beep() }
            return
        }
        if destination.hasPrefix("#") {
            if !scrollToHeading(destination) { NSSound.beep() }
            return
        }
        guard var url = Self.resolve(destination, relativeTo: parent.baseURL) else { NSSound.beep(); return }
        // `example.com` with no such file next to the document: the website was meant.
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path),
           let web = LinkMarkup.webAddress(for: destination), let webURL = URL(string: web) {
            url = webURL
        }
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
        } else if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            NSSound.beep() // no such file
        } else {
            Self.openInApp(url)
        }
    }

    /// `footnote:label` goes to the footnote's note, `footnote-back:label` back to where the text first mentions it:
    /// the cursor goes there (in Preview, just the scroll). Returns whether there is such a place.
    @discardableResult
    func goToFootnote(_ link: String) -> Bool {
        guard let textView, let colon = link.firstIndex(of: ":") else { return false }
        let label = String(link[link.index(after: colon)...])
        let back = link.hasPrefix("footnote-back:")
        guard let target = styler.spans.first(where: { span in
            switch span.kind {
            case .footnoteReference(let l): back && l == label
            case .footnoteDefinition(let l): !back && l == label
            default: false
            }
        }) else { return false }
        // The end of the note's line (its syntax stays hidden), or right after the mention.
        var location = NSMaxRange(target.range)
        if !back {
            let text = textView.string as NSString
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            while location > target.range.location, [0x0A, 0x0D].contains(text.character(at: location - 1)) { location -= 1 }
        }
        if textView.isEditable { textView.setSelectedRange(NSRange(location: location, length: 0)) }
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
        return true
    }

    /// Edit > Move Footnotes to End: the notes go to the end of the document (see `Footnotes`), as one undoable step
    /// of separate edits, so the cursor stays with its text.
    func moveFootnotesToEnd() {
        guard let textView, textView.isEditable, let storage = textView.textStorage else { return }
        guard let edits = Footnotes.moveEdits(in: textView.string) else { NSSound.beep(); return }
        textView.undoManager?.beginUndoGrouping()
        for edit in edits where textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) {
            storage.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
        }
        textView.undoManager?.endUndoGrouping()
        textView.undoManager?.setActionName("Move Footnotes to End")
    }

    /// Scrolls so the line at `location` is at the top (a heading picked in the outline).
    func scrollToLocation(_ location: Int) {
        guard let textView, let scrollView = textView.enclosingScrollView else { return }
        let text = textView.string as NSString
        scroll(toAnchorLine: Double(Self.lineNumber(at: min(location, text.length), in: text)), in: scrollView)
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

}

extension LiveTextView {
    @objc func moveFootnotesToEnd(_ sender: Any?) {
        (delegate as? MarkdownTextView.Coordinator)?.moveFootnotesToEnd()
    }
}

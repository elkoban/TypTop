import AppKit
import TypTopCore

/// Block quotes can be picked up by their edge, like tables and code blocks: a click on the bar, the padding or the
/// strip at the right selects the whole quote, and dragging it moves it (see `dropTable`, which does the move).
extension MarkdownTextView.Coordinator {
    /// Whether `text` is exactly one block quote: what dragging a selected quote gives. Returns it without trailing
    /// line breaks.
    static func quoteText(in text: String) -> String? {
        var quote = text
        while quote.hasSuffix("\n") || quote.hasSuffix("\r") { quote.removeLast() }
        guard quote.trimmingCharacters(in: .whitespaces).hasPrefix(">") else { return nil }
        let length = (quote as NSString).length
        let isOne = MarkdownSpanParser.spans(in: quote).contains { $0.kind == .blockQuote && $0.range.location == 0 && NSMaxRange($0.range) == length }
        return isOne ? quote : nil
    }

    /// Strip of the box (right side) that is not text; the left side is the bar and its indent.
    private static let quoteEdgeRight: CGFloat = 8

    /// The outermost block quotes: the lines they take (line break included) and their box in the text view.
    private func quoteBoxes() -> [(lines: NSRange, rect: NSRect, gap: CGFloat)] {
        guard let textView, styler.style == .formatted, let lm = textView.layoutManager, let tc = textView.textContainer,
              styler.spansLength == textView.textStorage?.length, lm.numberOfGlyphs > 0 else { return [] }
        let text = textView.string as NSString
        let origin = textView.textContainerOrigin
        var result: [(lines: NSRange, rect: NSRect, gap: CGFloat)] = []
        var coveredUntil = 0
        for span in styler.spans where span.kind == .blockQuote && span.range.location >= coveredUntil && NSMaxRange(span.range) <= text.length {
            let lines = text.lineRange(for: span.range)
            coveredUntil = NSMaxRange(span.range)
            let glyphs = lm.glyphRange(forCharacterRange: lines, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let first = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let firstUsed = lm.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let lastUsed = lm.lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let pad = CheckboxLayoutManager.quotePaddingY
            let gap = firstUsed.minY - first.minY + pad // (the same box `drawQuoteBars` draws)
            let top = origin.y + first.minY - pad
            let x = origin.x + tc.lineFragmentPadding
            result.append((lines, NSRect(x: x, y: top, width: tc.size.width - 2 * tc.lineFragmentPadding, height: origin.y + lastUsed.maxY + gap - top), gap))
        }
        return result
    }

    /// The four strips of each quote's box that are not text (for the pointer's tracking areas).
    func quoteEdgeRects() -> [NSRect] {
        quoteBoxes().flatMap { box -> [NSRect] in
            let r = box.rect, side = LiveMarkdownStyler.quoteIndent, right = Self.quoteEdgeRight
            return [
                NSRect(x: r.minX, y: r.minY, width: r.width, height: box.gap),
                NSRect(x: r.minX, y: r.maxY - box.gap, width: r.width, height: box.gap),
                NSRect(x: r.minX, y: r.minY + box.gap, width: side, height: r.height - 2 * box.gap),
                NSRect(x: r.maxX - right, y: r.minY + box.gap, width: right, height: r.height - 2 * box.gap),
            ]
        }
    }

    /// The lines of the quote whose edge `point` is on, to be selected.
    func quoteEdge(at point: NSPoint) -> NSRange? {
        guard textView?.isEditable == true else { return nil }
        return quoteBoxes().first { box in box.rect.contains(point) && quoteEdgeRects().contains { $0.contains(point) } }?.lines
    }
}

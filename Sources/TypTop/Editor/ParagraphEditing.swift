import AppKit
import TypTopCore

/// Paragraphs in the formatted view: Return starts a new paragraph (a blank line in the file, shown as a gap), ⌘Return
/// a new line in the same paragraph (a hard break: `\` and a line break). The cursor never rests on a gap.
extension MarkdownTextView.Coordinator {
    /// How the blank line holding `location` shows, if it is one.
    private func blankLine(at location: Int) -> LiveMarkdownStyler.BlankLine? {
        guard let storage = textView?.textStorage, location < storage.length,
              let raw = storage.attribute(.typtopBlankLine, at: location, effectiveRange: nil) as? Int else { return nil }
        return LiveMarkdownStyler.BlankLine(rawValue: raw)
    }

    /// Where the cursor goes instead of `location` when that is on a gap (or sliver) between blocks: on to the next
    /// line that isn't one, or back to the end of the line before.
    func blankLineCursorTarget(for location: Int, movingBackward backward: Bool, textLength: Int) -> Int? {
        guard styler.style == .formatted, !isPlacingCursorOnGap, let text = textView?.string as NSString?,
              let kind = blankLine(at: location), kind != .empty else { return nil }
        var target = location
        if backward {
            while target > 0, let k = blankLine(at: text.lineRange(for: NSRange(location: target, length: 0)).location), k != .empty {
                target = text.lineRange(for: NSRange(location: target, length: 0)).location - 1
            }
            return max(target, 0)
        }
        while target < textLength, let k = blankLine(at: target), k != .empty {
            target = NSMaxRange(text.lineRange(for: NSRange(location: target, length: 0)))
        }
        return min(target, textLength)
    }

    /// Return in a paragraph or heading starts a new paragraph: a blank line, and the cursor on the line after it. On an
    /// empty line it does nothing (Markdown has no empty paragraphs: the blank lines would only pile up). Code, HTML and
    /// tables keep their ordinary Return.
    func returnStartsParagraph(in textView: NSTextView) -> Bool {
        guard styler.style == .formatted, textView.isEditable else { return false }
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        guard !styler.spans.contains(where: { span in
            switch span.kind {
            case .codeBlock, .htmlBlock, .table: NSLocationInRange(selection.location, span.range) || NSMaxRange(span.range) == selection.location
            default: false
            }
        }) else { return false }
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let content = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
        if content.isEmpty, selection.length == 0 { return true }
        textView.insertText("\n\n", replacementRange: selection)
        return true
    }

    /// ⌘Return: a new line in the same paragraph, written as a hard break (`\` then a line break; the backslash is
    /// hidden). In code, just a line break.
    func insertLineBreakInParagraph() {
        guard let textView, textView.isEditable else { return }
        let location = textView.selectedRange().location
        let inCode = styler.spans.contains { span in
            if case .codeBlock = span.kind { return NSLocationInRange(location, span.range) }
            return false
        }
        textView.insertText(styler.style == .formatted && !inCode ? "\\\n" : "\n", replacementRange: textView.selectedRange())
    }

    /// The gap lines (gaps and slivers) right above the line that starts at `lineStart`: from the first of them to
    /// `lineStart`.
    private func gap(above lineStart: Int) -> NSRange? {
        guard let text = textView?.string as NSString?, lineStart > 0 else { return nil }
        var start = lineStart
        while start > 0 {
            let line = text.lineRange(for: NSRange(location: start - 1, length: 0))
            guard let kind = blankLine(at: line.location), kind != .empty else { break }
            start = line.location
        }
        return start < lineStart ? NSRange(location: start, length: lineStart - start) : nil
    }

    /// Whether `location` is in a block that is moved and deleted as a whole (code, a table, a rule, a toggle, HTML).
    private func isBlock(at location: Int) -> Bool {
        styler.spans.contains { span in
            switch span.kind {
            case .codeBlock, .table, .thematicBreak, .details, .htmlBlock: NSLocationInRange(location, span.range) || NSMaxRange(span.range) == location
            default: false
            }
        }
    }

    /// Backspace at the start of a paragraph (or heading, list item…) that has a gap above it: joined to the text above,
    /// like paragraphs in a word processor. Below a block (code, a table…), the block's own Backspace (it selects the
    /// block) works as if the cursor were right under it.
    func backspaceAcrossGap(in textView: NSTextView) -> Bool {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        guard selection.length == 0, selection.location > 0, text.character(at: selection.location - 1) == 0x0A,
              let gap = gap(above: selection.location), gap.location > 0 else { return false }
        if isBlock(at: gap.location - 1) {
            isPlacingCursorOnGap = true
            textView.setSelectedRange(NSRange(location: gap.location, length: 0))
            isPlacingCursorOnGap = false
            if self.textView(textView, doCommandBy: #selector(NSResponder.deleteBackward(_:))) { return true }
            textView.setSelectedRange(selection)
            return true // (nothing to do: the block stays, and so does the gap)
        }
        textView.insertText("", replacementRange: NSRange(location: gap.location - 1, length: selection.location - gap.location + 1))
        return true
    }

    /// Delete at the end of a paragraph with a gap below it: the paragraph below is joined to it. Above a block, nothing
    /// (it would join the block to the text).
    func forwardDeleteAcrossGap(in textView: NSTextView) -> Bool {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        guard selection.length == 0, selection.location < text.length, text.character(at: selection.location) == 0x0A,
              let kind = blankLine(at: selection.location + 1), kind != .empty else { return false }
        var end = selection.location + 1
        while end < text.length, let k = blankLine(at: end), k != .empty { end = NSMaxRange(text.lineRange(for: NSRange(location: end, length: 0))) }
        guard end < text.length, !isBlock(at: end) else { return true }
        textView.insertText("", replacementRange: NSRange(location: selection.location, length: end - selection.location))
        return true
    }

    /// Backspace on the empty line of a new paragraph (between two gaps) takes the paragraph away: the cursor goes back to
    /// the end of the text above.
    func backspaceOnEmptyParagraph(in textView: NSTextView) -> Bool {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        guard selection.length == 0, selection.location >= 2, blankLine(at: selection.location) == .empty,
              text.character(at: selection.location - 1) == 0x0A, text.character(at: selection.location - 2) == 0x0A else { return false }
        textView.insertText("", replacementRange: NSRange(location: selection.location - 2, length: 2))
        return true
    }
}

/// The Format menu's "New Line in Paragraph" (⌘Return).
extension LiveTextView {
    @objc func insertLineBreakInParagraph(_ sender: Any?) {
        (delegate as? MarkdownTextView.Coordinator)?.insertLineBreakInParagraph()
    }
}

import AppKit
import TypTopCore

/// Definition lists in the formatted view (`Term` then `: Definition`). The `: ` is hidden and the cursor skips it, like a
/// list's bullet. Return continues the list of definitions; Return on an empty one ends it.
extension MarkdownTextView.Coordinator {
    func returnInDefinition(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let text = textView.string as NSString
        guard styler.spansLength == text.length else { return false }
        let cursor = textView.selectedRange().location
        guard let span = styler.spans.first(where: { $0.kind == .definition && cursor >= $0.range.location && cursor <= NSMaxRange($0.range) }),
              let prefix = span.markers.first, cursor >= NSMaxRange(prefix) else { return false }
        let line = text.lineRange(for: NSRange(location: span.range.location, length: 0))
        var contentEnd = NSMaxRange(line)
        while contentEnd > line.location, [0x0A, 0x0D].contains(text.character(at: contentEnd - 1)) { contentEnd -= 1 }
        let rest = text.substring(with: NSRange(location: NSMaxRange(prefix), length: max(0, contentEnd - NSMaxRange(prefix))))
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            textView.insertText("", replacementRange: NSRange(location: line.location, length: contentEnd - line.location)) // an empty one ends the list
        } else {
            textView.insertText("\n" + text.substring(with: prefix), replacementRange: textView.selectedRange())
        }
        return true
    }
}

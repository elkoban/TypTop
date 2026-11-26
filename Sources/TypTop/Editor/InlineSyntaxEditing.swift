import AppKit
import TypTopCore

/// Bold, italic, strikethrough and inline code keep their syntax (`**`, `*`, `~~`, backticks) collapsed wherever the
/// cursor is. So the syntax is never visited and never half-deleted:
///
/// - the cursor skips it: a position strictly inside a run of syntax moves to one end of the run;
/// - a selection never starts or ends inside it;
/// - Backspace and Delete next to it delete the visible character on the other side of it;
/// - deleting an element's last character (or selecting all its text and deleting) removes the whole element,
///   syntax included, instead of leaving a stray `****`.
extension MarkdownTextView.Coordinator {
    // MARK: Where the cursor may be

    /// Where the cursor goes instead of `location` when that lies in collapsed inline syntax; `nil` when it doesn't.
    ///
    /// The cursor rests only to the left of syntax. Left of an opening `**` is outside the element (typing there is
    /// not bold); left of a closing `**` is inside it, at the end (typing there continues the bold text). The spot
    /// right after syntax looks the same as the one before it, so it isn't used: a key press always moves the cursor
    /// past a visible character. At the very end of the text the spot after closing syntax is the only way out of an
    /// element that ends the text, so there it stays.
    func inlineSyntaxTarget(for location: Int, from old: Int, in text: NSString) -> Int? {
        guard styler.style == .formatted, styler.spansLength == text.length else { return nil }
        let runs = styler.inlineSyntaxRuns
        func covering(_ position: Int) -> NSRange? {
            runs.first { position > $0.location && position <= NSMaxRange($0) && !(position == text.length && NSMaxRange($0) == text.length) }
        }
        guard var run = covering(location) else { return nil }
        // A key press one character forward goes on past the next visible character; anything else (a click, the
        // cursor arriving from far away or going back) goes to the left edge of the syntax.
        let stepForward = location > old && location - old <= 2
        var target = location
        for _ in 0..<4 {
            if stepForward {
                let end = NSMaxRange(run)
                target = end >= text.length ? end : end + text.rangeOfComposedCharacterSequence(at: end).length
            } else {
                target = run.location
            }
            guard let next = covering(target) else { break }
            run = next
        }
        return target
    }

    /// A selection that starts or ends inside collapsed inline syntax is pulled to the edge of the text next to it.
    func snapSelectionToInlineSyntax(_ proposed: NSRange, textLength: Int) -> NSRange {
        guard proposed.length > 0, styler.style == .formatted, styler.spansLength == textLength else { return proposed }
        var start = proposed.location, end = NSMaxRange(proposed)
        for run in styler.inlineSyntaxRuns {
            if start > run.location && start < NSMaxRange(run) { start = NSMaxRange(run) }
            if end > run.location && end < NSMaxRange(run) { end = run.location }
        }
        return end > start ? NSRange(location: start, length: end - start) : NSRange(location: start, length: 0)
    }

    // MARK: Line breaks

    /// A line break with the cursor left of closing syntax (at the end of bold, italic or code text) goes after the
    /// syntax, so it doesn't leave the closing `**` at the start of the next line and break the element. The cursor
    /// is moved past the syntax for it; the line break itself is made by the usual Return handling.
    func movePastClosingSyntaxForLineBreak(in textView: NSTextView) {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return }
        let text = textView.string as NSString
        guard styler.spansLength == text.length else { return }
        let p = textView.selectedRange().location
        let closings = styler.inlineElements.map(\.closing.location)
        guard let run = styler.inlineSyntaxRuns.first(where: { $0.location == p }), closings.contains(p) else { return }
        isMovingPastSyntax = true
        defer { isMovingPastSyntax = false }
        textView.setSelectedRange(NSRange(location: NSMaxRange(run), length: 0))
    }

    // MARK: Horizontal rules

    /// Backspace or Delete next to a horizontal rule (whose `---` is collapsed). On the rule's line it removes the
    /// `---`, leaving an empty line; at the start of the line below it removes the rule and its line break, so the line
    /// below isn't glued onto the collapsed `---`. Returns whether it handled the key.
    func deleteAroundThematicBreak(in textView: NSTextView, forward: Bool) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let text = textView.string as NSString
        guard styler.spansLength == text.length else { return false }
        let p = textView.selectedRange().location
        for rule in styler.thematicBreakRanges {
            if p == rule.location || (p == NSMaxRange(rule) && p == text.length) {
                // On the rule's line: remove the rule itself.
                textView.insertText("", replacementRange: rule)
                textView.setSelectedRange(NSRange(location: rule.location, length: 0))
                return true
            }
            if !forward, p == NSMaxRange(rule) + 1, NSMaxRange(rule) < text.length, text.character(at: NSMaxRange(rule)) == 0x0A {
                let removed = NSRange(location: rule.location, length: p - rule.location)
                textView.insertText("", replacementRange: removed)
                textView.setSelectedRange(NSRange(location: rule.location, length: 0))
                return true
            }
        }
        return false
    }

    // MARK: Deleting

    /// Backspace (`forward: false`) or Delete (`forward: true`) around collapsed inline syntax. Returns whether it
    /// handled the key (`false`: an ordinary delete is right).
    func deleteAroundInlineSyntax(in textView: NSTextView, forward: Bool) -> Bool {
        guard textView.isEditable, styler.style == .formatted else { return false }
        let text = textView.string as NSString
        guard styler.spansLength == text.length else { return false }
        let elements = styler.inlineElements
        guard !elements.isEmpty else { return false }
        let selection = textView.selectedRange()

        /// Removes an element whole, and any element that then holds nothing else.
        func removeWhole(_ start: LiveMarkdownStyler.InlineElement) {
            var element = start
            while let parent = elements.first(where: { $0.content == element.range }) { element = parent }
            textView.insertText("", replacementRange: element.range)
            textView.setSelectedRange(NSRange(location: element.range.location, length: 0))
        }

        // Everything between an element's syntax selected: deleting it deletes the element.
        if selection.length > 0 {
            guard let element = elements.filter({ $0.content == selection }).min(by: { $0.range.length < $1.range.length }) else { return false }
            removeWhole(element)
            return true
        }

        // The character to delete: the visible one on the far side of any syntax the cursor is next to.
        let p = selection.location
        let runs = styler.inlineSyntaxRuns
        let run = forward ? runs.first { $0.location == p } : runs.first { NSMaxRange($0) == p }
        let index: Int
        if forward { index = run.map(NSMaxRange) ?? p } else { index = (run?.location ?? p) - 1 }
        guard index >= 0, index < text.length else { return false }
        let character = text.rangeOfComposedCharacterSequence(at: index)

        // The last character of an element: the element goes, syntax included.
        if let element = elements.filter({ $0.content == character }).min(by: { $0.range.length < $1.range.length }) {
            removeWhole(element)
            return true
        }
        guard run != nil else { return false } // not next to any syntax: the ordinary delete does it
        textView.insertText("", replacementRange: character)
        // The cursor keeps its place next to the syntax.
        textView.setSelectedRange(NSRange(location: forward ? p : p - character.length, length: 0))
        return true
    }
}

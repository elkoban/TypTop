import AppKit
import TypTopCore

/// Editing a fenced code block in the formatted view. The fence lines (``` and the language) are collapsed, so
/// the cursor must never rest on them, and the keys that would otherwise reach into them do something sensible:
///
/// - the arrow keys and clicks skip the fences;
/// - typing the closing fence leaves the block (the cursor goes to the line after it);
/// - Return on an empty last line ends the block;
/// - Backspace at the start of the code removes the fences, turning the block back into plain lines;
/// - Backspace or Delete across a fence's line break does nothing, since it would glue the fence to other text.
extension MarkdownTextView.Coordinator {
    typealias CodeBlock = LiveMarkdownStyler.CodeBlock

    // MARK: Dropping or pasting a block

    /// Whether `text` is exactly one fenced code block (fences included): what dragging a selected block or copying
    /// one gives. Returns the block without trailing line breaks.
    static func codeBlockText(in text: String) -> String? {
        var block = text
        while block.hasSuffix("\n") || block.hasSuffix("\r") { block.removeLast() }
        guard !block.isEmpty else { return nil }
        let trimmed = block as NSString
        // An SVG is a block too: pasted or dropped, it goes on lines of its own.
        if MarkdownSpanParser.spans(in: block).contains(where: { $0.kind == .svg && $0.range.location == 0 && NSMaxRange($0.range) == trimmed.length }) { return block }
        // A horizontal rule is dragged and dropped like a block too.
        if !block.contains("\n") {
            return MarkdownSpanParser.spans(in: block).contains { $0.kind == .thematicBreak && $0.range.location == 0 && NSMaxRange($0.range) == trimmed.length } ? block : nil
        }
        let isOneBlock = MarkdownSpanParser.spans(in: block).contains { span in
            // Closed, with both fences: a block that was never closed would swallow the rest of the text it lands in.
            if case .codeBlock = span.kind { return span.range.location == 0 && NSMaxRange(span.range) == trimmed.length && span.markers.count >= 2 }
            return false
        }
        return isOneBlock ? block : nil
    }

    /// Where a code block goes, and exactly what to insert, to land on lines of its own: a line it lands in the middle
    /// of is split in two, with the block between the halves. A block that would land inside another block goes after
    /// that block instead.
    private func codeBlockInsertion(_ block: String, replacing proposed: NSRange, in content: NSString) -> (range: NSRange, text: String) {
        var range = proposed
        if styler.spansLength == content.length,
           let host = styler.codeBlocks.first(where: { $0.fullRange.location < range.location && range.location < NSMaxRange($0.fullRange) }) {
            range = NSRange(location: NSMaxRange(host.fullRange), length: 0)
        }
        func contentEnd(ofLineAt location: Int) -> Int {
            let line = content.lineRange(for: NSRange(location: min(location, content.length), length: 0))
            var end = NSMaxRange(line)
            while end > line.location, [0x0A, 0x0D].contains(content.character(at: end - 1)) { end -= 1 }
            return end
        }
        let lineStart = content.lineRange(for: NSRange(location: min(range.location, content.length), length: 0)).location
        let beforeIsEmpty = range.location == lineStart
        let afterIsEmpty = NSMaxRange(range) >= contentEnd(ofLineAt: NSMaxRange(range))
        return (range, (beforeIsEmpty ? "" : "\n") + block + (afterIsEmpty ? "" : "\n"))
    }

    /// Inserts a code block where the text cursor is (a paste), on lines of its own.
    /// Returns whether `text` was a code block (and so was handled).
    func insertCodeBlock(_ text: String, in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, let block = Self.codeBlockText(in: text) else { return false }
        let target = codeBlockInsertion(block, replacing: textView.selectedRange(), in: textView.string as NSString)
        isInsertingInEmptyBlock = true // (this text has line breaks, so the empty-block typing hook wouldn't take it anyway)
        defer { isInsertingInEmptyBlock = false }
        // An SVG is drawn once the cursor is out of it: end it with a line break, so the cursor lands below it.
        let isSVG = block.lowercased().hasPrefix("<svg")
        textView.insertText(target.text + (isSVG && !target.text.hasSuffix("\n") ? "\n" : ""), replacementRange: target.range)
        return true
    }

    /// The code block a dragged code block would be dropped inside (its code or fences), by where it starts, or `nil`
    /// when it would land on text. Dropping a block onto itself counts as nowhere.
    func codeBlockDropHost(_ text: String, at location: Int, moveFromSelection: Bool) -> Int? {
        // A table: over an element it can't go into, the line goes under that element (see `tableDropHost`).
        if let textView, textView.isEditable, styler.style == .formatted, Self.tableText(in: text) != nil || Self.quoteText(in: text) != nil {
            tableDropHostShown = tableDropHost(at: location, in: textView.string as NSString)
            return tableDropHostShown?.location
        }
        guard let textView, textView.isEditable, styler.style == .formatted, let block = Self.codeBlockText(in: text) else { return nil }
        let content = textView.string as NSString
        guard styler.spansLength == content.length,
              let host = styler.codeBlocks.first(where: { $0.fullRange.location < location && location < NSMaxRange($0.fullRange) }) else { return nil }
        let selection = textView.selectedRange()
        if moveFromSelection, selection.length > 0, NSMaxRange(selection) <= content.length,
           Self.codeBlockText(in: content.substring(with: selection)) == block, NSIntersectionRange(selection, host.fullRange).length > 0 {
            return nil // the block being dragged is the one under the pointer
        }
        return host.range.location
    }

    /// A code block dropped at `location`. When it is dragged out of this very text (`moveFromSelection`), the
    /// selected block moves; otherwise (another app, or Option held) it is copied in. Either way it lands on lines of
    /// its own. Returns whether `text` was a code block (and so was handled).
    func dropCodeBlock(_ text: String, at location: Int, moveFromSelection: Bool) -> Bool {
        if Self.tableText(in: text) != nil || Self.quoteText(in: text) != nil { return dropTable(text, at: location, moveFromSelection: moveFromSelection) }
        guard let textView, textView.isEditable, styler.style == .formatted, let block = Self.codeBlockText(in: text),
              let storage = textView.textStorage else { return false }
        let content = storage.string as NSString
        // The block being dragged: the selection, if it is that block.
        var source: NSRange?
        let selection = textView.selectedRange()
        if moveFromSelection, selection.length > 0, NSMaxRange(selection) <= content.length,
           Self.codeBlockText(in: content.substring(with: selection)) == block {
            source = selection
        }
        // Dropped onto itself: nothing to do.
        if let source, location >= source.location, location <= NSMaxRange(source) { return true }
        let target = codeBlockInsertion(block, replacing: NSRange(location: min(location, content.length), length: 0), in: content)
        var edits: [(range: NSRange, text: String)] = [(target.range, target.text)]
        if let source { edits.append((source, "")) }
        edits.sort { $0.range.location > $1.range.location } // later text first: earlier ranges stay valid
        // One undo step for the whole move. Each edit goes through the text view's own insertText, later text first.
        isInsertingInEmptyBlock = true
        defer { isInsertingInEmptyBlock = false }
        textView.undoManager?.beginUndoGrouping()
        for edit in edits { textView.insertText(edit.text, replacementRange: edit.range) }
        textView.undoManager?.endUndoGrouping()
        // The cursor goes to the end of the inserted block, allowing for the block that was taken out before it.
        var end = target.range.location + (target.text as NSString).length
        if let source, source.location < target.range.location { end -= source.length }
        textView.setSelectedRange(NSRange(location: min(end, (textView.string as NSString).length), length: 0))
        return true
    }

    // MARK: Selecting a block

    /// Selects the whole block (fences included), as a click on its edge does.
    func selectCodeBlock(location: Int) {
        guard let textView, let block = styler.codeBlocks.first(where: { $0.range.location == location }) else { return }
        textView.setSelectedRange(block.fullRange)
    }

    // MARK: The language

    /// Sets the language of the code block that starts at `blockLocation`: rewrites what follows the opening
    /// fence (```swift), keeping the fence itself. `nil` removes the language.
    func setCodeLanguage(blockLocation: Int, to language: String?) {
        guard let textView, textView.isEditable, let storage = textView.textStorage,
              let block = styler.codeBlocks.first(where: { $0.range.location == blockLocation }), let opening = block.opening else { return }
        let text = storage.string as NSString
        // The opening fence line without its line break: indentation, then a run of ` or ~, then the language.
        let line = NSRange(location: opening.location, length: max(0, opening.length - (opening.length > 0 && text.character(at: NSMaxRange(opening) - 1) == 0x0A ? 1 : 0)))
        var i = line.location
        while i < NSMaxRange(line), text.character(at: i) == 0x20 { i += 1 }
        guard i < NSMaxRange(line) else { return }
        let fenceChar = text.character(at: i)
        guard fenceChar != 0x2D else { return } // frontmatter's `---`: always YAML
        while i < NSMaxRange(line), text.character(at: i) == fenceChar { i += 1 }
        let tail = NSRange(location: i, length: NSMaxRange(line) - i) // the old language
        let replacement = language ?? ""
        guard text.substring(with: tail) != replacement,
              textView.shouldChangeText(in: tail, replacementString: replacement) else { return }
        let selection = textView.selectedRange()
        storage.replaceCharacters(in: tail, with: replacement)
        textView.didChangeText()
        // The cursor keeps its place in the text after the fence line.
        let delta = replacement.utf16.count - tail.length
        if selection.location >= NSMaxRange(tail) { textView.setSelectedRange(NSRange(location: selection.location + delta, length: selection.length)) }
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: Where the cursor may be

    /// Where the cursor should go instead of `location`, if that lies inside a collapsed fence line.
    func fenceCursorTarget(for location: Int, movingBackward backward: Bool, textLength: Int) -> Int? {
        guard let fence = styler.codeFence(containing: location, textLength: textLength) else { return nil }
        let block = fence.block
        if fence.isOpening, let opening = block.opening {
            if backward, opening.location > 0 { return opening.location - 1 }   // the end of the line above the block
            return NSMaxRange(opening)                                          // the first line of code
        }
        guard let closing = block.closing else { return nil }
        let hasCode = block.content.length > 0
        if backward {
            if hasCode { return closing.location - 1 }                          // the end of the last line of code
            return closing.location                                             // an empty block: the line its code goes on
        }
        if NSMaxRange(closing) < textLength || block.closingHasLineBreak { return NSMaxRange(closing) } // the line after the block
        return hasCode ? closing.location - 1 : NSMaxRange(block.opening ?? closing)                     // the block ends the text
    }

    /// After the text changed (or loaded), moves a cursor that ended up on a collapsed fence line: typing the
    /// closing fence puts it there. When the block ends the text there is no line after it, so one is added.
    func moveCursorOutOfCodeFence(allowAddingLine: Bool) {
        guard let textView, !parent.readOnly, styler.style == .formatted, textView.selectedRange().length == 0 else { return }
        let text = textView.string as NSString
        let cursor = textView.selectedRange().location
        guard let fence = styler.codeFence(containing: cursor, textLength: text.length) else { return }
        if allowAddingLine, !fence.isOpening, let closing = fence.block.closing,
           !fence.block.closingHasLineBreak, NSMaxRange(closing) == text.length {
            // The closing fence ends the text: give the cursor a line to go to.
            textView.insertText("\n", replacementRange: NSRange(location: text.length, length: 0))
            return
        }
        if let target = fenceCursorTarget(for: cursor, movingBackward: false, textLength: text.length), target != cursor {
            textView.setSelectedRange(NSRange(location: target, length: 0))
        }
    }

    // MARK: Selections

    /// Keeps a selection from containing only part of a block's syntax. A selection that stays inside the lines of
    /// code is ordinary text selection. One that reaches into a fence line, or crosses the block's edge, takes the
    /// whole block with it: a block is selected as a unit, like a picture.
    func snapSelectionToCodeBlocks(_ proposed: NSRange, textLength: Int) -> NSRange {
        guard proposed.length > 0, styler.style == .formatted, styler.spansLength == textLength else { return proposed }
        var range = proposed
        var changed = true
        while changed {
            changed = false
            for block in styler.codeBlocks {
                let full = block.fullRange
                guard NSIntersectionRange(range, full).length > 0 else { continue }
                // Only lines of code: a normal selection inside the block (a whole last line, line break included, is fine).
                let content = block.content
                let contentEnd = block.closing?.location ?? NSMaxRange(full)
                if range.location >= content.location, NSMaxRange(range) <= contentEnd, !block.isEmpty { continue }
                let union = NSUnionRange(range, full)
                if union != range { range = union; changed = true }
            }
        }
        return range
    }

    // MARK: Keys

    /// The code block the (empty) selection is in the code of, if any.
    private func codeBlock(at cursor: Int) -> CodeBlock? {
        styler.codeBlocks.first { block in
            let content = block.content
            // A block that was never closed runs to the end of the text, whatever the parser says about its range.
            let end = block.closing != nil ? content.location + max(content.length - 1, 0) : Int.max
            return cursor >= content.location && cursor <= end
        }
    }

    /// Return on an empty last line of code ends the block (closing it if it wasn't), leaving the cursor on the line after it.
    func exitCodeBlockOnReturn(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let text = textView.string as NSString
        let cursor = textView.selectedRange().location
        guard let block = codeBlock(at: cursor), cursor > block.content.location,
              text.character(at: cursor - 1) == 0x0A else { return false }
        if let closing = block.closing {
            // The empty line is the last one: its line break is the one just before the closing fence.
            guard cursor == closing.location - 1, text.character(at: cursor) == 0x0A else { return false }
            textView.insertText("", replacementRange: NSRange(location: cursor, length: 1))
            moveCursorOutOfCodeFence(allowAddingLine: true)
            // After removing the empty line the cursor sits where the closing fence now starts.
            if let moved = styler.codeBlocks.first(where: { $0.range.location == block.range.location }), let c = moved.closing {
                let length = (textView.string as NSString).length
                if NSMaxRange(c) == length, !moved.closingHasLineBreak {
                    textView.insertText("\n", replacementRange: NSRange(location: length, length: 0))
                } else {
                    textView.setSelectedRange(NSRange(location: NSMaxRange(c), length: 0))
                }
            }
            return true
        }
        // A block that was never closed runs to the end of the text: close it there.
        guard cursor == text.length else { return false }
        textView.insertText("```\n", replacementRange: NSRange(location: cursor, length: 0))
        return true
    }

    // MARK: The line of an empty block

    /// The empty block whose (not yet existing) line of code the cursor is on. Its closing fence line stands in
    /// for that line, so typing there must first make a real line.
    private func emptyBlock(atCursor cursor: Int) -> CodeBlock? {
        styler.codeBlocks.first { $0.isEmpty && $0.closing?.location == cursor }
    }

    /// Typing in an empty block starts its first line: the text goes on a line of its own, above the closing fence.
    /// Returns whether it handled the input.
    func typeInEmptyBlock(_ string: Any, in textView: NSTextView) -> Bool {
        guard !isInsertingInEmptyBlock, textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0,
              let text = (string as? String) ?? (string as? NSAttributedString)?.string, !text.isEmpty, !text.contains("\n"),
              let block = emptyBlock(atCursor: textView.selectedRange().location), let slot = block.closing?.location else { return false }
        isInsertingInEmptyBlock = true
        defer { isInsertingInEmptyBlock = false }
        textView.insertText(text + "\n", replacementRange: NSRange(location: slot, length: 0))
        textView.setSelectedRange(NSRange(location: slot + (text as NSString).length, length: 0)) // before the line break
        return true
    }

    /// Return in an empty block makes its first (empty) line, and stays on it.
    func returnInEmptyBlock(in textView: NSTextView) -> Bool {
        guard !isInsertingInEmptyBlock, textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0,
              let block = emptyBlock(atCursor: textView.selectedRange().location), let slot = block.closing?.location else { return false }
        isInsertingInEmptyBlock = true
        defer { isInsertingInEmptyBlock = false }
        textView.insertText("\n", replacementRange: NSRange(location: slot, length: 0))
        textView.setSelectedRange(NSRange(location: slot, length: 0))
        return true
    }

    /// Backspace at the start of the first line of code removes the fences. At the start of the line after a block
    /// it selects the whole block (the next Backspace deletes it), like a picture or any other block.
    func backspaceAroundCodeBlock(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        for block in styler.codeBlocks {
            if let opening = block.opening, cursor == NSMaxRange(opening) {
                // Unwrap: the closing fence first (later in the text), then the opening one.
                if let closing = block.closing { textView.insertText("", replacementRange: closing) }
                textView.insertText("", replacementRange: opening)
                textView.setSelectedRange(NSRange(location: opening.location, length: 0))
                return true
            }
            if let closing = block.closing, cursor == NSMaxRange(closing) {
                textView.setSelectedRange(NSRange(location: block.range.location, length: cursor - block.range.location))
                return true
            }
        }
        return false
    }

    /// Delete at the end of the last line of code, or at the end of the line above a block, would join text to a
    /// fence. Do nothing instead.
    func forwardDeleteAroundCodeBlock(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        for block in styler.codeBlocks {
            if let closing = block.closing, cursor == closing.location - 1, block.content.length > 0 { return true }
            if block.isEmpty, block.closing?.location == cursor { return true }
            if let opening = block.opening, cursor == opening.location - 1 { return true }
        }
        return false
    }
}

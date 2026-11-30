import AppKit
import TypTopCore

/// Toggles (`<details>` / `<summary>`) in the formatted view. The tags are hidden; the summary shows a chevron and
/// its text in bold; a closed toggle hides its body completely, so the cursor never goes there.
///
/// Where the cursor may be:
/// - in the summary's text, and (open) in the body lines; never on the `<details>` and `</details>` lines or in the
///   `<summary>` tags;
/// - (closed) not in the body at all: moving past the summary goes to the line after the toggle.
extension MarkdownTextView.Coordinator {
    // MARK: The click

    /// Opens or closes a toggle, animated: a body that opens grows from nothing, one that closes shrinks to nothing.
    /// (Without the animation when "Reduce motion" is on.)
    func toggleDetails(at index: Int, animated: Bool = true) {
        guard toggleAnimationTimer == nil, let textView, textView.isEditable, index < styler.toggles.count else { return }
        let d = styler.toggles[index]
        let key = d.openingLine.location
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, d.body.length > 0 else {
            rewriteToggle(atOpeningLocation: key)
            return
        }
        if d.isOpen {
            // Closing: shrink the body that is still there, then rewrite the tag.
            runToggleAnimation(key: key, closing: true) { [weak self] in self?.rewriteToggle(atOpeningLocation: key) }
        } else {
            // Opening: rewrite the tag (the body starts at no height), then grow it.
            styler.toggleAnimation = LiveMarkdownStyler.ToggleAnimation(key: key, progress: 0, closing: false)
            rewriteToggle(atOpeningLocation: key)
            runToggleAnimation(key: key, closing: false) {}
        }
    }

    private func runToggleAnimation(key: Int, closing: Bool, completion: @escaping () -> Void) {
        let start = Date()
        let duration = 0.2
        toggleAnimationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 45, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let raw = min(1, Date().timeIntervalSince(start) / duration)
                if raw >= 1 {
                    timer.invalidate()
                    self.toggleAnimationTimer = nil
                    self.styler.toggleAnimation = nil
                    completion()
                    self.restyle(normalizeCursor: false, rebuildTables: false)
                    return
                }
                let eased = raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2
                self.styler.toggleAnimation = LiveMarkdownStyler.ToggleAnimation(key: key, progress: CGFloat(closing ? 1 - eased : eased), closing: closing)
                self.restyle(normalizeCursor: false, rebuildTables: false)
            }
        }
    }

    /// Flips a toggle by rewriting `<details>` as `<details open>` and back, so it stays the way it was left.
    private func rewriteToggle(atOpeningLocation key: Int) {
        guard let textView, textView.isEditable, let storage = textView.textStorage,
              let d = styler.toggles.first(where: { $0.openingLine.location == key }) else { return }
        guard NSMaxRange(d.openingLine) <= storage.length else { return }
        let opening = d.openingLine
        let indent = String((storage.string as NSString).substring(with: opening).prefix(while: { $0 == " " }))
        let replacement = indent + (d.isOpen ? "<details>" : "<details open>")
        let selection = textView.selectedRange()
        guard textView.shouldChangeText(in: opening, replacementString: replacement) else { return }
        storage.replaceCharacters(in: opening, with: replacement)
        let delta = replacement.utf16.count - opening.length
        // The cursor keeps its place in the text; a closed body takes it to the summary (see `moveCursorOutOfDetails`).
        var target = selection
        if selection.location >= NSMaxRange(opening) { target.location += delta }
        textView.setSelectedRange(NSRange(location: min(target.location, storage.length), length: 0))
        textView.didChangeText()
        if d.isOpen, textView.window?.firstResponder === textView {
            // Closing: a cursor that was in the body goes to the end of the summary text.
            if let again = styler.toggles.first(where: { $0.openingLine.location == opening.location }), selection.location >= d.bodyStart {
                textView.setSelectedRange(NSRange(location: NSMaxRange(again.summaryText), length: 0))
            }
        }
    }

    /// The summaries' lines, as rectangles in the text view (the whole width), for clicks and the pointing hand.
    func summaryRects() -> [(index: Int, rect: NSRect)] {
        guard let textView, let lm = textView.layoutManager, let tc = textView.textContainer, styler.spansLength == textView.textStorage?.length else { return [] }
        let origin = textView.textContainerOrigin
        return styler.toggles.enumerated().compactMap { i, d in
            guard lm.numberOfGlyphs > 0, d.summaryLine.location < (textView.string as NSString).length else { return nil }
            let glyph = lm.glyphIndexForCharacter(at: d.summaryLine.location)
            guard glyph < lm.numberOfGlyphs else { return nil }
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return (i, NSRect(x: origin.x, y: origin.y + line.minY, width: tc.size.width, height: line.height))
        }
    }

    /// The summary the point is over (its line and its text), for the hover effect.
    func summaryHover(at point: NSPoint) -> (line: Int, text: NSRange)? {
        guard styler.style == .formatted, let hit = summaryRects().first(where: { $0.rect.contains(point) }) else { return nil }
        let d = styler.toggles[hit.index]
        let line = (textView?.string as NSString?)?.lineRange(for: NSRange(location: d.summaryLine.location, length: 0)).location ?? d.summaryLine.location
        return (line, d.summaryText)
    }

    /// A click on a summary line flips the toggle. Returns whether it was one.
    func toggleDetails(atPoint point: NSPoint, animated: Bool = true) -> Bool {
        guard styler.style == .formatted, let hit = summaryRects().first(where: { $0.rect.contains(point) }) else { return false }
        toggleDetails(at: hit.index, animated: animated)
        return true
    }

    // MARK: Where the cursor may be

    /// Where the cursor should go from `location` when that is on hidden syntax or in a closed body.
    private func detailsZoneTarget(_ location: Int, backward: Bool, flaggedBackward: Bool, textLength: Int) -> Int? {
        func after(_ d: DetailsInfo) -> Int? { NSMaxRange(d.closingLine) < textLength ? NSMaxRange(d.closingLine) + 1 : nil }
        for d in styler.toggles {
            let textEnd = NSMaxRange(d.summaryText)
            let above = d.openingLine.location > 0 ? d.openingLine.location - 1 : nil
            if location >= d.openingLine.location, location <= NSMaxRange(d.openingLine) {
                return backward ? (above ?? d.summaryText.location) : d.summaryText.location
            }
            if location >= d.openTag.location, location < d.summaryText.location {
                return flaggedBackward ? (above ?? d.summaryText.location) : d.summaryText.location
            }
            if location > textEnd, location <= NSMaxRange(d.summaryLine) {
                if backward { return textEnd }
                return d.isOpen ? d.bodyStart : (after(d) ?? textEnd)
            }
            if !d.isOpen, location >= d.bodyStart, location <= NSMaxRange(d.closingLine) {
                return backward ? textEnd : (after(d) ?? textEnd)
            }
            if d.isOpen, location >= d.closingLine.location, location <= NSMaxRange(d.closingLine) {
                return backward ? d.closingLine.location - 1 : (after(d) ?? max(d.closingLine.location - 1, 0))
            }
        }
        return nil
    }

    func detailsCursorTarget(for location: Int, movingBackward backward: Bool, flaggedBackward: Bool, textLength: Int) -> Int? {
        guard styler.style == .formatted, styler.spansLength == textLength, !styler.toggles.isEmpty else { return nil }
        var current = location
        var moved = false
        for _ in 0..<4 { // (a target can land on more hidden syntax: an empty body, say)
            guard let target = detailsZoneTarget(current, backward: backward, flaggedBackward: flaggedBackward, textLength: textLength),
                  target != current else { break }
            current = target
            moved = true
        }
        return moved ? current : nil
    }

    /// After the text changed or loaded, takes a cursor out of hidden syntax. A toggle that ends the text gets a line after it.
    func moveCursorOutOfDetails(allowAddingLine: Bool) {
        guard let textView, !parent.readOnly, styler.style == .formatted, textView.selectedRange().length == 0,
              !styler.toggles.isEmpty else { return }
        let text = textView.string as NSString
        guard styler.spansLength == text.length else { return }
        let cursor = textView.selectedRange().location
        if let target = detailsCursorTarget(for: cursor, movingBackward: false, flaggedBackward: false, textLength: text.length), target != cursor {
            textView.setSelectedRange(NSRange(location: target, length: 0))
            return
        }
        // At the very end of a toggle that ends the text: there is no line after it, so add one.
        if allowAddingLine, textView.window?.firstResponder === textView,
           let d = styler.toggles.first(where: { NSMaxRange($0.closingLine) == text.length && cursor >= $0.closingLine.location }) ,
           !d.isOpen || cursor >= d.closingLine.location {
            textView.insertText("\n", replacementRange: NSRange(location: text.length, length: 0))
        }
    }

    /// A selection never has an end on a toggle's hidden syntax (or in a closed body). The end that moved goes where the
    /// cursor would have gone, so selecting with Shift and the arrow keys grows by what you can see, not by a whole toggle.
    func snapSelectionToToggles(_ proposed: NSRange, from old: NSRange, textLength: Int) -> NSRange {
        guard proposed.length > 0, styler.style == .formatted, styler.spansLength == textLength, !styler.toggles.isEmpty else { return proposed }
        // A whole toggle selected on purpose (Backspace below it) stays selected.
        if styler.toggles.contains(where: { NSRange(location: $0.openingLine.location, length: min(NSMaxRange($0.closingLine) + 1, textLength) - $0.openingLine.location) == proposed }) { return proposed }
        func target(_ location: Int, backward: Bool) -> Int {
            detailsCursorTarget(for: location, movingBackward: backward, flaggedBackward: backward, textLength: textLength) ?? location
        }
        let oldEnd = NSMaxRange(old)
        let startMoved = proposed.location != old.location
        let endMoved = NSMaxRange(proposed) != oldEnd
        var start = proposed.location
        var end = NSMaxRange(proposed)
        if startMoved && !endMoved {
            start = target(start, backward: start < old.location)
        } else if endMoved && !startMoved {
            end = target(end, backward: end < oldEnd)
        } else {
            // (A drag, or a new selection: both ends move in to the visible text.)
            start = target(start, backward: false)
            end = target(end, backward: true)
        }
        guard end > start else { return NSRange(location: min(start, end), length: 0) }
        return NSRange(location: start, length: end - start)
    }

    // MARK: Keys

    /// Return in a summary opens the toggle and starts its body (a line of its own if it has none).
    func returnInSummary(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0, let storage = textView.textStorage else { return false }
        let cursor = textView.selectedRange().location
        guard let d = styler.toggles.first(where: { cursor >= $0.summaryText.location && cursor <= NSMaxRange($0.summaryText) }) else { return false }
        var delta = 0
        if d.body.length == 0 {
            // Nothing between the summary and `</details>`: a blank line for the body.
            textView.insertText("\n", replacementRange: NSRange(location: d.bodyStart, length: 0))
        }
        if !d.isOpen, let current = styler.toggles.first(where: { $0.openingLine.location == d.openingLine.location }) {
            let opening = current.openingLine
            let indent = String((storage.string as NSString).substring(with: opening).prefix(while: { $0 == " " }))
            let replacement = indent + "<details open>"
            if textView.shouldChangeText(in: opening, replacementString: replacement) {
                storage.replaceCharacters(in: opening, with: replacement)
                delta = replacement.utf16.count - opening.length
                textView.didChangeText()
            }
        }
        textView.setSelectedRange(NSRange(location: min(d.bodyStart + delta, storage.length), length: 0))
        return true
    }

    /// Backspace at the start of a summary, or at the start of the line below a toggle, selects the toggle (the next
    /// Backspace deletes it). Backspace at the start of the body does nothing: it would reach into the summary's tags.
    func backspaceAroundDetails(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        let length = (textView.string as NSString).length
        for d in styler.toggles {
            let whole = NSRange(location: d.openingLine.location, length: min(NSMaxRange(d.closingLine) + 1, length) - d.openingLine.location)
            if cursor == d.summaryText.location && d.summaryText.location > d.openTag.location || (cursor == NSMaxRange(d.closingLine) + 1 && cursor <= length) {
                textView.setSelectedRange(whole)
                return true
            }
            if d.isOpen, cursor == d.bodyStart, d.body.length > 0 { return true }
        }
        return false
    }

    /// Delete at the end of a summary's text, at the end of the last line of the body, or at the end of the line above a
    /// toggle would join text to hidden syntax. Do nothing instead.
    func forwardDeleteAroundDetails(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        return styler.toggles.contains { d in
            cursor == NSMaxRange(d.summaryText) || (d.openingLine.location > 0 && cursor == d.openingLine.location - 1)
                || (d.isOpen && cursor == d.closingLine.location - 1)
        }
    }
}

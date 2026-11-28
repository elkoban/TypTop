import AppKit
import TypTopCore

/// Tables in the formatted view. A table's Markdown lines are collapsed to slivers (the first one stretched to the
/// height of the table), a `TableBlockView` is laid over the room, and the cursor of the text never rests in the
/// lines. Like a code block, a table is selected as a whole: a click on its edge, or Backspace right below it.
extension MarkdownTextView.Coordinator {
    typealias TableBlock = LiveMarkdownStyler.TableBlock

    /// The width of a table's grid: the text column.
    func tableGridWidth(in container: NSTextContainer) -> CGFloat {
        max(container.size.width - 2 * container.lineFragmentPadding, 120)
    }

    // MARK: The views

    /// Makes the table views match `styler.tables` and puts each over its room in the text.
    func syncTableViews(force: Bool, layoutIsDone: Bool = false) {
        guard !isSyncingTables, let textView, let lm = textView.layoutManager, let tc = textView.textContainer,
              let storage = textView.textStorage else { return }
        // In the middle of an edit (the layout manager lays out as the text changes, before the restyle) the styler's
        // tables are out of date. Leave the views alone then: treating that as "no tables" removed them all, the
        // cell being typed in with them, which lost its cursor. The restyle after the edit places them.
        guard styler.style != .formatted || styler.spansLength == storage.length else { return }
        isSyncingTables = true
        defer { isSyncingTables = false }
        tablesAwaitingPlacement = false
        let tables = styler.style == .formatted ? styler.tables : []
        while tableViews.count > tables.count { tableViews.removeLast().removeFromSuperview() }
        while tableViews.count < tables.count {
            let view = TableBlockView(model: tables[tableViews.count].model)
            view.host = textView
            view.onChange = { [weak self, weak view] model, focus in
                guard let self, let view else { return }
                self.applyTableEdit(from: view, model: model, focus: focus)
            }
            view.onSelectBlock = { [weak self, weak view] in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view) else { return }
                self.selectTable(at: i)
            }
            view.onDelete = { [weak self, weak view] in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view) else { return }
                self.deleteTable(at: i)
            }
            view.onColumnDrag = { [weak self, weak view] phase in
                guard let self, let view else { return }
                self.handleColumnDrag(phase, from: view)
            }
            view.onLeave = { [weak self, weak view] forward in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view) else { return }
                self.leaveTable(at: i, forward: forward)
            }
            textView.addSubview(view)
            tableViews.append(view)
        }
        let origin = textView.textContainerOrigin
        // Tables below the visible part of the text aren't placed now: that would lay out all the text down to them
        // on every key press. They wait, hidden, until the text around them is drawn (see `onDraw`).
        var visibleEnd = storage.length
        if !layoutIsDone, storage.length > 0 {
            let glyphs = lm.glyphRange(forBoundingRect: textView.visibleRect, in: tc)
            visibleEnd = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).upperBound
        }
        for (i, table) in tables.enumerated() {
            let view = tableViews[i]
            view.isEditable = textView.isEditable
            let width = tableGridWidth(in: tc)
            view.update(model: table.model, gridWidth: width, bodySize: styler.bodySize, force: force)
            let first = (storage.string as NSString).lineRange(for: NSRange(location: table.range.location, length: 0))
            if !layoutIsDone, first.location > visibleEnd {
                tablesAwaitingPlacement = true
                if !view.isPlaced { view.isHidden = true } // a new view would show at the top until it's placed
                continue
            }
            // The layout manager lays out only what it needs to, and puts a line whose text above isn't laid out yet at
            // an estimated height. So the text is laid out up to the table first, which puts its line where it really is.
            // After a layout pass (`layoutIsDone`), only lines already laid out are read, so this doesn't cause more.
            if !layoutIsDone { lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(first))) }
            guard storage.length > 0 else { continue }
            let glyph = lm.glyphIndexForCharacter(at: first.location)
            let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: layoutIsDone)
            guard fragment.height > 0 else { tablesAwaitingPlacement = true; continue } // not laid out yet: placed when it is
            // The view starts at the grips' room left of and above the grid; the grid itself starts topInset below the line.
            let frame = NSRect(x: origin.x + tc.lineFragmentPadding - TableBlockView.leftGutter,
                               y: origin.y + fragment.minY + TableMetrics.topInset - TableBlockView.topExtent,
                               width: view.frame.width, height: view.frame.height)
            if view.frame != frame { view.frame = frame }
            view.isPlaced = true
            view.isHidden = false
        }
        syncTableSelection()
        if let focus = pendingTableFocus, focus.table < tableViews.count {
            pendingTableFocus = nil
            tableViews[focus.table].focusCell(row: focus.row, column: focus.column)
        }
    }

    /// A table whose whole range is selected is outlined.
    func syncTableSelection() {
        guard let textView, styler.tables.count == tableViews.count else { return }
        let selection = textView.selectedRange()
        for (i, table) in styler.tables.enumerated() {
            tableViews[i].isSelectedBlock = selection.length > 0 && NSLocationInRange(table.range.location, selection)
                && NSMaxRange(selection) >= NSMaxRange(table.range)
        }
    }

    /// Focuses a cell of the table that starts at `location` (a just-inserted table, say).
    func focusTable(startingAt location: Int, row: Int = 0, column: Int = 0) {
        guard let i = styler.tables.firstIndex(where: { $0.range.location == location }), i < tableViews.count else { return }
        tableViews[i].focusCell(row: row, column: column)
    }

    // MARK: Writing back

    /// The cells were edited (or a row or column added…): the table's Markdown is rewritten to match.
    func applyTableEdit(from view: TableBlockView, model: TableModel, focus: (row: Int, column: Int)?) {
        guard let textView, textView.isEditable, let storage = textView.textStorage,
              let i = tableViews.firstIndex(of: view), i < styler.tables.count else { return }
        let table = styler.tables[i]
        let markdown = model.markdown()
        if let focus { pendingTableFocus = (i, focus.row, focus.column) }
        guard storage.string != "", NSMaxRange(table.range) <= storage.length,
              (storage.string as NSString).substring(with: table.range) != markdown else {
            if focus != nil { syncTableViews(force: true) }
            return
        }
        guard textView.shouldChangeText(in: table.range, replacementString: markdown) else { return }
        storage.replaceCharacters(in: table.range, with: markdown)
        textView.didChangeText()
    }

    /// While a column border is dragged the table's text follows the pointer without undo steps. Letting go puts the
    /// text back as it was before the drag, then writes the final widths as one edit: one Undo takes the drag back.
    func handleColumnDrag(_ phase: TableBlockView.ColumnDragPhase, from view: TableBlockView) {
        guard let textView, let storage = textView.textStorage, let i = tableViews.firstIndex(of: view), i < styler.tables.count else { return }
        switch phase {
        case .began:
            let range = styler.tables[i].range
            columnDragOriginal = (storage.string as NSString).substring(with: range)
        case .changed(let model):
            textView.undoManager?.disableUndoRegistration()
            applyTableEdit(from: view, model: model, focus: nil)
            textView.undoManager?.enableUndoRegistration()
        case .ended(let model):
            defer { columnDragOriginal = nil }
            guard let original = columnDragOriginal else { return }
            let range = styler.tables[i].range
            textView.undoManager?.disableUndoRegistration()
            if (storage.string as NSString).substring(with: range) != original, textView.shouldChangeText(in: range, replacementString: original) {
                storage.replaceCharacters(in: range, with: original)
                textView.didChangeText()
            }
            textView.undoManager?.enableUndoRegistration()
            if let model, let view = tableViews.indices.contains(i) ? tableViews[i] : nil {
                applyTableEdit(from: view, model: model, focus: nil)
            }
        }
    }

    func selectTable(at index: Int) {
        guard let textView, index < styler.tables.count else { return }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(styler.tables[index].fullRange)
    }

    func deleteTable(at index: Int) {
        guard let textView, textView.isEditable, index < styler.tables.count else { return }
        let range = styler.tables[index].fullRange
        textView.window?.makeFirstResponder(textView)
        textView.insertText("", replacementRange: range)
        textView.setSelectedRange(NSRange(location: min(range.location, (textView.string as NSString).length), length: 0))
    }

    /// The cursor goes from the table back into the text: below it, or above it.
    func leaveTable(at index: Int, forward: Bool) {
        guard let textView, index < styler.tables.count else { return }
        let table = styler.tables[index]
        textView.window?.makeFirstResponder(textView)
        var target: Int
        if forward || table.range.location == 0 {
            if table.fullRange.length == table.range.length, textView.isEditable {
                textView.insertText("\n", replacementRange: NSRange(location: NSMaxRange(table.range), length: 0))
            }
            target = min(NSMaxRange(styler.tables[min(index, styler.tables.count - 1)].fullRange), (textView.string as NSString).length)
        } else {
            target = table.range.location - 1
        }
        textView.setSelectedRange(NSRange(location: target, length: 0))
    }

    // MARK: Where the cursor may be

    /// Where the cursor should go instead of `location`, if that lies on a table's collapsed lines.
    func tableCursorTarget(for location: Int, movingBackward backward: Bool, textLength: Int) -> Int? {
        guard styler.style == .formatted, styler.spansLength == textLength else { return nil }
        for table in styler.atomicBlocks where location >= table.range.location && location <= NSMaxRange(table.range) {
            let hasLineAfter = table.fullRange.length > table.range.length
            if backward, table.range.location > 0 { return table.range.location - 1 }
            if hasLineAfter { return NSMaxRange(table.fullRange) }
            if table.range.location > 0 { return table.range.location - 1 }
            return nil
        }
        return nil
    }

    /// After the text changed (or loaded), moves a cursor that ended up on a table's lines. A table that ends the text
    /// gets a line after it for the cursor.
    func moveCursorOutOfTable(allowAddingLine: Bool) {
        guard let textView, !parent.readOnly, styler.style == .formatted, textView.selectedRange().length == 0 else { return }
        let text = textView.string as NSString
        let cursor = textView.selectedRange().location
        guard let table = styler.atomicBlocks.first(where: { cursor >= $0.range.location && cursor <= NSMaxRange($0.range) }),
              styler.spansLength == text.length else { return }
        if table.fullRange.length == table.range.length {
            if allowAddingLine, textView.window?.firstResponder === textView {
                textView.insertText("\n", replacementRange: NSRange(location: text.length, length: 0))
            }
            return
        }
        if let target = tableCursorTarget(for: cursor, movingBackward: false, textLength: text.length), target != cursor {
            textView.setSelectedRange(NSRange(location: target, length: 0))
        }
    }

    /// A selection that reaches into a table takes all of it.
    func snapSelectionToTables(_ proposed: NSRange, textLength: Int) -> NSRange {
        guard proposed.length > 0, styler.style == .formatted, styler.spansLength == textLength else { return proposed }
        var range = proposed
        for table in styler.atomicBlocks where NSIntersectionRange(range, table.fullRange).length > 0 {
            range = NSUnionRange(range, table.fullRange)
        }
        return range
    }

    // MARK: Keys

    /// Backspace at the start of the line below a table selects the table; the next Backspace deletes it.
    func backspaceAroundTable(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        for table in styler.atomicBlocks where table.fullRange.length > table.range.length && cursor == NSMaxRange(table.fullRange) {
            textView.setSelectedRange(table.fullRange)
            return true
        }
        return false
    }

    /// Delete at the end of the line above a table would join the table to that line. Do nothing instead.
    func forwardDeleteAroundTable(in textView: NSTextView) -> Bool {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return false }
        let cursor = textView.selectedRange().location
        return styler.atomicBlocks.contains { $0.range.location > 0 && cursor == $0.range.location - 1 }
    }
}

extension MarkdownTextView.Coordinator {
    /// The click areas of the horizontal rules, in the text view.
    func ruleRects() -> [(location: Int, rect: NSRect)] {
        guard let textView, styler.style == .formatted, let lm = textView.layoutManager, let tc = textView.textContainer,
              styler.spansLength == textView.textStorage?.length, lm.numberOfGlyphs > 0 else { return [] }
        let origin = textView.textContainerOrigin
        return styler.ruleLines.compactMap { rule in
            guard rule.range.location < (textView.string as NSString).length else { return nil }
            let glyph = lm.glyphIndexForCharacter(at: rule.range.location)
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let used = lm.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            return (rule.range.location, NSRect(x: origin.x, y: origin.y + used.midY - 8, width: tc.size.width, height: 16))
        }
    }

    /// Selects a rule (its line and line break), as a click on it does.
    func selectRule(at location: Int) {
        guard let textView, let rule = styler.ruleLines.first(where: { $0.range.location == location }) else { return }
        textView.setSelectedRange(rule.fullRange)
    }
}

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

    /// The room left free on either side of a full-width table (the grips and the "add a column" control sit in it).
    static let fullWidthMargin: CGFloat = 32

    /// The width of a table's grid: the text column, or (full width) the window's width but for a margin. Never
    /// narrower than the text column.
    func tableGridWidth(for model: TableModel, in container: NSTextContainer) -> CGFloat {
        let column = tableGridWidth(in: container)
        guard model.isFullWidth, let textView else { return column }
        return max(column, textView.bounds.width - 2 * Self.fullWidthMargin)
    }

    /// Where a table's grid starts, across: where the text starts, or (full width) centred in the window.
    func tableGridX(for model: TableModel, in container: NSTextContainer) -> CGFloat {
        guard let textView else { return 0 }
        let width = tableGridWidth(for: model, in: container)
        if model.isFullWidth, width > tableGridWidth(in: container) { return ((textView.bounds.width - width) / 2).rounded() }
        return textView.textContainerOrigin.x + container.lineFragmentPadding
    }

    /// The window's width changed: full-width tables change width with it even when the text column doesn't, so
    /// their lines (as tall as the table, which depends on its width) are laid out again; then the views follow.
    func tablesFollowWidth() {
        if let lm = textView?.layoutManager, let storage = textView?.textStorage {
            for table in styler.tables where table.model.isFullWidth && NSMaxRange(table.range) <= storage.length {
                lm.invalidateLayout(forCharacterRange: table.range, actualCharacterRange: nil)
            }
        }
        syncTableViews(force: false)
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
            view.onType = { [weak self, weak view] model, cell, before, after in
                guard let self, let view else { return }
                self.applyTableEdit(from: view, model: model, focus: nil, typingIn: (cell.row, cell.column, before, after))
            }
            view.onEditingChange = { [weak self, weak view] in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view), i < self.styler.tables.count,
                      let lm = self.textView?.layoutManager, let text = self.textView?.string as NSString? else { return }
                lm.invalidateLayout(forCharacterRange: text.lineRange(for: NSRange(location: self.styler.tables[i].range.location, length: 0)), actualCharacterRange: nil)
                self.syncTableViews(force: true)
            }
            view.onSelectBlock = { [weak self, weak view] in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view) else { return }
                self.selectTable(at: i)
            }
            view.dragText = { [weak self, weak view] in
                guard let self, let view, let i = self.tableViews.firstIndex(of: view), i < self.styler.tables.count,
                      let storage = self.textView?.textStorage, NSMaxRange(self.styler.tables[i].range) <= storage.length else { return nil }
                return (storage.string as NSString).substring(with: self.styler.tables[i].range)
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
            let width = tableGridWidth(for: table.model, in: tc)
            view.update(model: table.model, gridWidth: width, bodySize: styler.bodySize, force: force)
            let first = (storage.string as NSString).lineRange(for: NSRange(location: table.range.location, length: 0))
            // A table that can't be placed now is hidden until it is: left where it was, it would show over the text
            // above once that has grown. (Never the table being typed in: hiding it would take its cell's cursor away.)
            func awaitPlacement() {
                tablesAwaitingPlacement = true
                if let responder = textView.window?.firstResponder as? NSView, responder.isDescendant(of: view) { return }
                view.isPlaced = false
                view.isHidden = true
            }
            if !layoutIsDone, first.location > visibleEnd { awaitPlacement(); continue }
            // The layout manager lays out only what it needs to, and puts a line whose text above isn't laid out yet at
            // an estimated height. So the text is laid out up to the table first, which puts its line where it really is.
            // After a layout pass (`layoutIsDone`), only lines already laid out are read, so this doesn't cause more;
            // a table whose text above isn't all laid out is left for drawing to place (see `tablesNeedPlacing`).
            if !layoutIsDone { lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(first))) }
            guard storage.length > 0 else { continue }
            if layoutIsDone, lm.firstUnlaidCharacterIndex() < first.location { tablesAwaitingPlacement = true; continue }
            let glyph = lm.glyphIndexForCharacter(at: first.location)
            let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: layoutIsDone)
            guard fragment.height > 0 else { tablesAwaitingPlacement = true; continue } // not laid out yet: placed when it is
            // The view starts at the grips' room left of and above the grid; the grid itself starts topInset below the line.
            let frame = NSRect(x: tableGridX(for: table.model, in: tc) - TableBlockView.leftGutter,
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

    /// Whether a shown table isn't where its line is any more. The text above it can be laid out again (taller or
    /// shorter) without anything telling the tables, so this is asked whenever the text is drawn. Only reads layout
    /// that is already there.
    func tablesNeedPlacing() -> Bool {
        guard !isSyncingTables, let textView, let lm = textView.layoutManager, let tc = textView.textContainer,
              let storage = textView.textStorage, styler.style == .formatted, styler.spansLength == storage.length,
              styler.tables.count == tableViews.count, storage.length > 0 else { return false }
        let origin = textView.textContainerOrigin
        let text = storage.string as NSString
        for (i, table) in styler.tables.enumerated() {
            let view = tableViews[i]
            guard view.isPlaced, !view.isHidden, NSMaxRange(table.range) <= storage.length else { continue }
            let first = text.lineRange(for: NSRange(location: table.range.location, length: 0))
            if lm.firstUnlaidCharacterIndex() < first.location { return true } // the text above was laid out anew
            let glyph = lm.glyphIndexForCharacter(at: first.location)
            let fragment = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
            guard fragment.height > 0 else { return true }
            let y = origin.y + fragment.minY + TableMetrics.topInset - TableBlockView.topExtent
            if abs(view.frame.minY - y) > 0.5 || abs(view.frame.minX - (tableGridX(for: table.model, in: tc) - TableBlockView.leftGutter)) > 0.5 {
                return true
            }
        }
        return false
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
    ///
    /// Typing in a cell (`typingIn`) is one undo step for as long as it goes on in that cell with nothing else edited in
    /// between, like typing in the text: the first keystroke records how the table was, the next ones add no steps.
    func applyTableEdit(from view: TableBlockView, model: TableModel, focus: (row: Int, column: Int)?,
                        typingIn cell: (row: Int, column: Int, before: NSRange, after: NSRange)? = nil) {
        guard let textView, textView.isEditable, let storage = textView.textStorage,
              let i = tableViews.firstIndex(of: view), i < styler.tables.count else { return }
        let table = styler.tables[i]
        let markdown = model.isFrontMatter && NSMaxRange(table.range) <= storage.length
            ? FrontMatter.updated((storage.string as NSString).substring(with: table.range), rows: model.rows) : model.markdown()
        if let focus { pendingTableFocus = (i, focus.row, focus.column) }
        guard storage.string != "", NSMaxRange(table.range) <= storage.length,
              (storage.string as NSString).substring(with: table.range) != markdown else {
            if focus != nil { syncTableViews(force: true) }
            return
        }
        guard let cell, let undo = textView.undoManager, undo.isUndoRegistrationEnabled else {
            cellTyping = nil
            guard textView.shouldChangeText(in: table.range, replacementString: markdown) else { return }
            storage.replaceCharacters(in: table.range, with: markdown)
            textView.didChangeText()
            revealCellCursor()
            return
        }
        let ongoing = cellTyping.flatMap { session in
            session.location == table.range.location && session.length == table.range.length
                && session.row == cell.row && session.column == cell.column && session.textChanges == textChanges ? session : nil
        }
        let session = ongoing ?? CellTypingSession(location: table.range.location, row: cell.row, column: cell.column,
                                                   before: (storage.string as NSString).substring(with: table.range),
                                                   selectionBefore: cell.before)
        session.selectionAfter = cell.after
        if ongoing == nil {
            undo.registerUndo(withTarget: self) { coordinator in
                // Undo puts the table's text back as it was before the typing, and the cursor where it was then
                // (Redo: where it was after the typing).
                coordinator.replaceRecordingUndo(location: session.location, length: session.length, with: session.before,
                                                 cell: (session.row, session.column),
                                                 selection: session.selectionBefore, inverseSelection: session.selectionAfter)
            }
            undo.setActionName("Typing")
        }
        undo.disableUndoRegistration()
        defer { undo.enableUndoRegistration() }
        guard textView.shouldChangeText(in: table.range, replacementString: markdown) else { return }
        storage.replaceCharacters(in: table.range, with: markdown)
        session.length = (markdown as NSString).length
        textView.didChangeText()
        session.textChanges = textChanges
        cellTyping = session
        revealCellCursor()
    }

    /// Keeps the cursor of the cell being typed in where it can be seen. The table grows (a new row, a cell's text
    /// wrapping) after the cell has scrolled itself into view, so at the bottom of the document the line being typed
    /// ended up below the window until the next key press. Once the table has its new size: scrolled just enough.
    func revealCellCursor() {
        guard let textView, let cell = textView.window?.firstResponder as? TableCellTextView,
              cell.isDescendant(of: textView) else { return }
        RunLoop.main.perform(inModes: [.common]) { [weak self, weak cell] in
            MainActor.assumeIsolated {
                guard let self, let textView = self.textView, let cell, textView.window?.firstResponder === cell,
                      let lm = cell.layoutManager, let tc = cell.textContainer else { return }
                let length = (cell.string as NSString).length
                var caret: NSRect
                if length == 0 || lm.numberOfGlyphs == 0 {
                    caret = NSRect(x: 0, y: 0, width: 1, height: cell.bounds.height)
                } else {
                    let index = min(cell.selectedRange().location, length)
                    let glyph = lm.glyphIndexForCharacter(at: index > 0 ? index - 1 : 0)
                    caret = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                    if index == length, lm.extraLineFragmentTextContainer === tc { caret = lm.extraLineFragmentRect }
                    caret.origin.y += cell.textContainerOrigin.y
                }
                // A little room below the line, as typing in the text keeps.
                let rect = textView.convert(caret, from: cell).insetBy(dx: 0, dy: -12)
                textView.scrollToVisible(rect)
            }
        }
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

// MARK: Moving a table: drag it by its edge

extension MarkdownTextView.Coordinator {
    /// Whether `text` is exactly one table (with its widths comment, if any): what dragging a table gives. Returns it
    /// without trailing line breaks.
    static func tableText(in text: String) -> String? {
        var table = text
        while table.hasSuffix("\n") || table.hasSuffix("\r") { table.removeLast() }
        guard table.contains("|"), table.contains("\n") else { return nil }
        let found = TableModel.detect(in: table)
        guard found.count == 1, found[0].range == NSRange(location: 0, length: (table as NSString).length) else { return nil }
        return table
    }

    /// The element a table dropped at `location` would land inside where a table can't go (a heading, list, quote,
    /// definition, code block, another table, HTML block or rule): the table goes after it instead. `nil` when it
    /// lands in a paragraph (which is split around it) or between elements.
    func tableDropHost(at location: Int, in content: NSString) -> NSRange? {
        guard styler.spansLength == content.length else { return nil }
        var host: NSRange?
        for span in styler.spans {
            switch span.kind {
            case .heading, .listItem, .blockQuote, .definition, .codeBlock, .table, .htmlBlock, .thematicBreak: break
            default: continue
            }
            guard NSMaxRange(span.range) <= content.length else { continue }
            let lines = content.lineRange(for: span.range)
            var end = NSMaxRange(lines)
            while end > lines.location, [0x0A, 0x0D].contains(content.character(at: end - 1)) { end -= 1 }
            // Inside it: after the start of its first line and before the end of its last. (At either end the table
            // can go before or after it without splitting anything.)
            guard location > lines.location, location < end else { continue }
            if host == nil || lines.length > host!.length { host = lines } // the outermost
        }
        // A list item: the table goes after the whole list, not between its items.
        if var list = host, styler.spans.contains(where: { if case .listItem = $0.kind { return content.lineRange(for: $0.range) == list }; return false }) {
            var grew = true
            while grew {
                grew = false
                for span in styler.spans {
                    guard case .listItem = span.kind, NSMaxRange(span.range) <= content.length else { continue }
                    let lines = content.lineRange(for: span.range)
                    if lines.location == NSMaxRange(list) { list = NSUnionRange(list, lines); grew = true }
                }
            }
            host = list
        }
        return host
    }

    /// Where a table dropped at `location` goes and what exactly to insert: on lines of its own. A paragraph it lands
    /// in the middle of is split, the table between the halves; a blank line follows it when text does (a line of text
    /// right under a table would read as one of its rows). In an element where a table can't go, it goes after that.
    func tableInsertion(_ table: String, at proposed: Int, in content: NSString) -> (range: NSRange, text: String) {
        var location = min(proposed, content.length)
        var afterElement = false
        if let host = tableDropHost(at: location, in: content) { location = NSMaxRange(host); afterElement = true }
        // Right under a list item, quote or the like, a line can count as part of it: a blank line keeps them apart.
        if afterElement, location > 0, location <= content.length,
           !content.substring(with: content.lineRange(for: NSRange(location: location - 1, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fix = tableInsertion(table, at: location, in: content, blankLineBefore: true)
            return fix
        }
        return tableInsertion(table, at: location, in: content, blankLineBefore: false)
    }

    private func tableInsertion(_ table: String, at proposed: Int, in content: NSString, blankLineBefore: Bool) -> (range: NSRange, text: String) {
        var location = proposed
        let line = content.lineRange(for: NSRange(location: location, length: 0))
        var contentEnd = NSMaxRange(line)
        while contentEnd > line.location, [0x0A, 0x0D].contains(content.character(at: contentEnd - 1)) { contentEnd -= 1 }
        // Split between words: the spaces at the split go, so neither half starts or ends with one.
        var start = location, end = location
        while start > line.location, [0x20, 0x09].contains(content.character(at: start - 1)) { start -= 1 }
        while end < contentEnd, [0x20, 0x09].contains(content.character(at: end)) { end += 1 }
        let textBefore = start > line.location
        let textAfter = end < contentEnd
        if !textBefore { start = line.location } // (only spaces before it: the table starts the line)
        let replaced = NSRange(location: start, length: end - start)
        location = start
        var text = (textBefore ? "\n" : "") + (blankLineBefore ? "\n" : "") + table
        if textAfter {
            text += "\n\n" // the rest of the line goes below, after a blank line
            return (replaced, text)
        } else if location < content.length {
            // At the end of a line: the line break that follows ends the table's last line. A blank line is added
            // when the next line has text.
            let next = content.lineRange(for: NSRange(location: min(NSMaxRange(line), content.length), length: 0))
            let nextIsBlank = NSMaxRange(line) >= content.length
                || content.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !nextIsBlank || location == line.location { text += "\n" }
        }
        return (replaced, text)
    }

    /// A table dropped at `location`. Dragged from this text (`moveFromSelection`: the table is selected), it moves:
    /// taken out of its old place (without leaving a double blank line) and put where it was dropped, in one undo
    /// step. Returns whether `text` was a table (and so was handled).
    func dropTable(_ text: String, at location: Int, moveFromSelection: Bool) -> Bool {
        // (A block quote moves the same way: on lines of its own, a blank line around it.)
        func blockText(_ text: String) -> String? { Self.tableText(in: text) ?? Self.quoteText(in: text) }
        guard let textView, textView.isEditable, styler.style == .formatted, let table = blockText(text),
              let storage = textView.textStorage else { return false }
        let content = storage.string as NSString
        var source: NSRange?
        let selection = textView.selectedRange()
        if moveFromSelection, selection.length > 0, NSMaxRange(selection) <= content.length,
           blockText(content.substring(with: selection)) == table {
            source = selection
            // Taking it out leaves the blank line after it behind; with a blank line before it too (or the start of
            // the text), that one goes as well.
            let after = NSMaxRange(selection)
            if after < content.length {
                func blank(_ r: NSRange) -> Bool { content.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let next = content.lineRange(for: NSRange(location: after, length: 0))
                let startsText = selection.location == 0
                if blank(next), startsText || blank(content.lineRange(for: NSRange(location: selection.location - 1, length: 0))) {
                    source = NSUnionRange(selection, next)
                }
            }
        }
        // Dropped onto itself: nothing to do.
        if let source, location >= source.location, location <= NSMaxRange(source) { return true }
        let target = tableInsertion(table, at: location, in: content)
        if let source, NSLocationInRange(target.range.location, source) { return true } // (it would land in its own place)
        var edits: [(range: NSRange, text: String)] = [(target.range, target.text)]
        if let source { edits.append((source, "")) }
        edits.sort { $0.range.location > $1.range.location } // later text first: earlier ranges stay valid
        textView.undoManager?.beginUndoGrouping()
        for edit in edits { textView.insertText(edit.text, replacementRange: edit.range) }
        textView.undoManager?.endUndoGrouping()
        textView.undoManager?.setActionName(Self.tableText(in: text) != nil ? "Move Table" : "Move Quote")
        // The moved table ends up selected, as it was while it was dragged.
        var start = target.range.location + ((target.text as NSString).hasPrefix("\n") ? 1 : 0)
        if let source, source.location < target.range.location { start -= source.length }
        if let moved = styler.tables.first(where: { $0.range.location == start }) {
            textView.setSelectedRange(moved.fullRange)
        } else if Self.tableText(in: text) == nil {
            textView.setSelectedRange(NSRange(location: min(start, (textView.string as NSString).length), length: (table as NSString).length))
        }
        return true
    }

    /// The line that shows where a dragged table will land when it goes after the element starting at `location`:
    /// under that element, across the text column (text view coordinates).
    func dropLine(afterElementAt location: Int) -> NSRect? {
        guard let textView, let lm = textView.layoutManager, let tc = textView.textContainer,
              let host = tableDropHostShown, host.location == location, host.length > 0 else { return nil }
        let glyphs = lm.glyphRange(forCharacterRange: host, actualCharacterRange: nil)
        let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        let origin = textView.textContainerOrigin
        return NSRect(x: origin.x + tc.lineFragmentPadding, y: origin.y + rect.maxY + 2, width: tc.size.width - 2 * tc.lineFragmentPadding, height: 3)
    }
}

extension MarkdownTextView.Coordinator {
    /// Replaces text and records the opposite replacement as the undo (or, while undoing, the redo) step, so Undo and
    /// Redo of table typing work on exact ranges rather than on the text view's own records.
    ///
    /// The text replaced is a table's; afterwards the cursor goes to `cell` of that table with `selection`, and the
    /// opposite step puts it back with `inverseSelection`.
    func replaceRecordingUndo(location: Int, length: Int, with text: String,
                              cell: (row: Int, column: Int), selection: NSRange, inverseSelection: NSRange) {
        guard let textView, let storage = textView.textStorage, let undo = textView.undoManager else { return }
        let range = NSRange(location: location, length: length)
        guard NSMaxRange(range) <= storage.length else { return }
        let old = (storage.string as NSString).substring(with: range)
        let newLength = (text as NSString).length
        undo.registerUndo(withTarget: self) { coordinator in
            coordinator.replaceRecordingUndo(location: location, length: newLength, with: old,
                                             cell: cell, selection: inverseSelection, inverseSelection: selection)
        }
        cellTyping = nil
        undo.disableUndoRegistration()
        defer { undo.enableUndoRegistration() }
        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        storage.replaceCharacters(in: range, with: text)
        textView.didChangeText()
        syncTableViews(force: false) // (the cells show the text put back)
        if let i = styler.tables.firstIndex(where: { $0.range.location == location }), i < tableViews.count {
            tableViews[i].focusCell(row: cell.row, column: cell.column, selection: selection)
        }
    }
}

/// Typing in one table cell, while it is one undo step (see `applyTableEdit`).
final class CellTypingSession {
    let location: Int
    let row: Int, column: Int
    /// The table's text before the typing.
    let before: String
    /// The length of the table's text now.
    var length = 0
    /// The coordinator's count of text changes after the last keystroke: any other change ends the session.
    var textChanges = 0
    /// The cell's selection before the typing, and after the last keystroke.
    let selectionBefore: NSRange
    var selectionAfter: NSRange

    init(location: Int, row: Int, column: Int, before: String, selectionBefore: NSRange) {
        self.location = location; self.row = row; self.column = column; self.before = before
        self.selectionBefore = selectionBefore
        self.selectionAfter = selectionBefore
    }
}

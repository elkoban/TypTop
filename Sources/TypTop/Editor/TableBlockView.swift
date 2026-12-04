import AppKit
import TypTopCore

/// One cell of a table: a small text view that wraps its text and grows with it (the row follows).
final class TableCellTextView: NSTextView {
    /// The text view of the document. Undo and Redo in a cell work on its history.
    weak var host: NSTextView?
    var contextMenuProvider: (() -> NSMenu?)?
    /// Called when the cell lets go of the keyboard (its syntax is hidden again).
    var onResign: (() -> Void)?

    /// The cell's own text is a copy, rebuilt from the Markdown, so the cell records nothing: the table's rewrite in the
    /// document is the undo step. (Its text system records typing even with `allowsUndo` off, so it gets a history
    /// that keeps nothing.)
    private let discardingUndo: UndoManager = {
        let manager = UndoManager()
        manager.disableUndoRegistration()
        return manager
    }()
    override var undoManager: UndoManager? { discardingUndo }

    @objc func undo(_ sender: Any?) { host?.undoManager?.undo() }
    @objc func redo(_ sender: Any?) { host?.undoManager?.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case Selector(("undo:")): return host?.undoManager?.canUndo ?? false
        case Selector(("redo:")): return host?.undoManager?.canRedo ?? false
        default: return super.validateUserInterfaceItem(item)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenuProvider?() ?? super.menu(for: event) }

    /// Leaving the cell (for another cell, or the text) leaves no selection behind: there is only ever one, where the
    /// cursor is.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        let selection = selectedRange()
        if selection.length > 0 { setSelectedRange(NSRange(location: NSMaxRange(selection), length: 0)) }
        onResign?()
        return true
    }
}

/// A pipe table drawn as a grid. Its Markdown lines are collapsed in the text; this view sits over the room the layout
/// manager made for it. Each cell is edited in place; any change is handed back as a new `TableModel`, which the
/// coordinator writes to the text, so the Markdown stays the one source of truth.
@MainActor
final class TableBlockView: NSView, NSTextViewDelegate, NSDraggingSource {
    /// Room right of the grid for the "add a column" control.
    static let rightGutter: CGFloat = 30
    static let controlThickness: CGFloat = 20
    /// Room left of and above the grid for the row and column grips. The view's bounds start this far before the grid,
    /// so the grid's own coordinates still start at 0.
    static let leftGutter: CGFloat = 14
    static let topGutter: CGFloat = TableMetrics.topInset
    /// Room above the grips for the alignment buttons of a selected column.
    static let alignmentBarSpace: CGFloat = 32
    /// How far the view reaches above the grid.
    static var topExtent: CGFloat { topGutter + alignmentBarSpace }

    private(set) var model: TableModel
    private(set) var gridWidth: CGFloat = 400
    private var bodySize: CGFloat = 16
    private(set) var cells: [[TableCellTextView]] = []
    private var rowHeights: [CGFloat] = []
    weak var host: NSTextView? { didSet { cells.joined().forEach { $0.host = host } } }

    /// The edited table, and which cell should have the cursor afterwards (nil: leave it where it is).
    var onChange: ((TableModel, (row: Int, column: Int)?) -> Void)?
    /// Typing in a cell changed the table (consecutive typing in one cell is one undo step): the cell, and its
    /// selection before and after the change (where Undo and Redo put the cursor back).
    var onType: ((TableModel, (row: Int, column: Int), _ before: NSRange, _ after: NSRange) -> Void)?
    /// The selection of the cell being changed, as it was just before the change.
    private var selectionBeforeChange: NSRange?
    /// A click on the edge of the table: select the table as a block.
    var onSelectBlock: (() -> Void)?
    /// The table's Markdown, for dragging it somewhere else by its edge.
    var dragText: (() -> String?)?
    var onDelete: (() -> Void)?
    /// The cursor leaves the table (forward: below it, otherwise above it).
    var onLeave: ((Bool) -> Void)?
    /// Dragging a column border: the table is rewritten as the pointer moves, but only letting go is an undo step.
    enum ColumnDragPhase { case began, changed(TableModel), ended(TableModel?) }
    var onColumnDrag: ((ColumnDragPhase) -> Void)?

    var isEditable = true
    /// Whether the view has been put over its table's line yet (until then it is hidden).
    var isPlaced = false
    var isSelectedBlock = false { didSet { if oldValue != isSelectedBlock { needsDisplay = true } } }

    private enum Control { case addRow, addColumn, fullWidth }
    /// Whether the pointer is over the table (the full-width button shows then).
    private var isPointerInside = false { didSet { if oldValue != isPointerInside { needsDisplay = true } } }

    /// A whole column or a whole (body) row of the table.
    enum Line: Equatable {
        case column(Int), row(Int)
    }
    /// The column or row that is selected (it is outlined; Delete removes it, the arrow keys move the selection).
    private(set) var selectedLine: Line? { didSet { if oldValue != selectedLine { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }
    /// The column and row under the pointer (or beside their grips): their grips are shown.
    private var hoveredColumn: Int? { didSet { if oldValue != hoveredColumn { needsDisplay = true } } }
    private var hoveredRow: Int? { didSet { if oldValue != hoveredRow { needsDisplay = true } } }
    /// The grip right under the pointer: it is a little darker.
    private var hoveredGrip: Line? { didSet { if oldValue != hoveredGrip { needsDisplay = true } } }
    fileprivate var gripsToDraw: (column: Int?, row: Int?, hovered: Line?) { (hoveredColumn, hoveredRow, hoveredGrip) }
    /// The alignment button under the pointer (it lights up).
    private var hoveredAlignment: TableModel.Alignment? { didSet { if oldValue != hoveredAlignment { needsDisplay = true } } }
    fileprivate var hoveredFullWidth: Bool { hovered == .fullWidth }
    private var hovered: Control? { didSet { if oldValue != hovered { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }

    override var isFlipped: Bool { true }

    init(model: TableModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Geometry

    private var gridHeight: CGFloat { rowHeights.reduce(0, +) }
    private var gridRect: NSRect { NSRect(x: 0, y: 0, width: gridWidth, height: gridHeight) }
    private var addRowRect: NSRect { NSRect(x: 0, y: gridHeight + 4, width: gridWidth, height: Self.controlThickness) }
    private var addColumnRect: NSRect { NSRect(x: gridWidth + 4, y: 0, width: Self.controlThickness, height: gridHeight) }
    /// The button that spreads the table over the window's width (or back): above the "add a column" control.
    var fullWidthRect: NSRect { NSRect(x: gridWidth + 4, y: -Self.controlThickness - 4, width: Self.controlThickness, height: Self.controlThickness) }

    func columnEdges() -> [CGFloat] { TableMetrics.columnEdges(model, width: gridWidth) }

    /// Each cell's text view stops this far short of the column border, so the pointer over a border reaches the
    /// table view (to resize the columns) instead of the cell's text. Its text inset is smaller by the same amount.
    static let borderGap: CGFloat = 4

    func cellFrame(row: Int, column: Int) -> NSRect {
        let edges = columnEdges()
        let y = rowHeights.prefix(row).reduce(0, +)
        return NSRect(x: edges[column], y: y, width: edges[column + 1] - edges[column], height: rowHeights[row])
    }

    /// Where the cell at `point` is.
    func cell(at point: NSPoint) -> (row: Int, column: Int)? {
        guard gridRect.contains(point) else { return nil }
        for r in 0..<model.rowCount {
            for c in 0..<model.columnCount where cellFrame(row: r, column: c).contains(point) { return (r, c) }
        }
        return nil
    }

    // MARK: Content

    /// Shows `newModel` for a grid `width` wide. Cells whose text already matches are left alone, so a cell being
    /// typed in keeps its cursor.
    func update(model newModel: TableModel, gridWidth width: CGFloat, bodySize size: CGFloat, force: Bool = false) {
        if !force, newModel == model, width == gridWidth, size == bodySize, !cells.isEmpty { return }
        let shapeChanged = newModel.rowCount != cells.count || newModel.columnCount != (cells.first?.count ?? 0)
        model = newModel
        gridWidth = width
        bodySize = size
        if shapeChanged { rebuildCells() }
        rowHeights = TableMetrics.rowHeights(model, width: gridWidth, bodySize: bodySize, editing: currentEditing)
        for r in 0..<model.rowCount {
            for c in 0..<model.columnCount {
                let cell = cells[r][c]
                let wanted = model.rows[r][c]
                if cell.string.trimmingCharacters(in: .whitespaces) != wanted {
                    let selection = cell.selectedRange()
                    cell.string = wanted
                    cell.setSelectedRange(NSRange(location: min(selection.location, (wanted as NSString).length), length: 0))
                }
                cell.isEditable = isEditable
                style(cell, row: r, column: c)
                cell.frame = cellFrame(row: r, column: c).insetBy(dx: Self.borderGap, dy: 0)
            }
        }
        setFrameSize(NSSize(width: Self.leftGutter + gridWidth + Self.rightGutter, height: Self.topExtent + gridHeight + TableMetrics.bottomInset(model)))
        setBoundsOrigin(NSPoint(x: -Self.leftGutter, y: -Self.topExtent))
        switch selectedLine {
        case .column(let c) where c >= model.columnCount: selectedLine = nil
        case .row(let r) where r >= model.rowCount: selectedLine = nil
        default: break
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        removeAllToolTips()
        fullWidthTip = (model.isFullWidth ? "Fit Table to Text Width" : "Use Full Window Width") as NSString
        if isEditable, !model.isFrontMatter { addToolTip(fullWidthRect, owner: fullWidthTip, userData: nil) }
    }

    /// The full-width button's tooltip (kept: a tooltip's owner isn't retained).
    private var fullWidthTip: NSString = ""

    /// Styles a cell's text (bold, code…): the syntax shows around the cursor only.
    private func restyle(_ cell: TableCellTextView, font: NSFont, alignment: NSTextAlignment) {
        guard let storage = cell.textStorage else { return }
        TableCellText.style(storage, font: font, alignment: alignment, selection: cell.window?.firstResponder === cell ? cell.selectedRange() : nil)
    }

    private func restyle(_ cell: TableCellTextView) {
        // (The model may already be the new, smaller one while the old cells are still being taken away.)
        guard let (row, column) = position(of: cell), model.alignments.indices.contains(column), row < model.rowCount else { return }
        let alignment: NSTextAlignment = switch model.alignments[column] { case .left: .left; case .center: .center; case .right: .right }
        restyle(cell, font: TableMetrics.font(bodySize: bodySize, header: TableMetrics.isHeader(model, row: row, column: column)), alignment: alignment)
    }

    /// The cell being edited, and where its cursor is.
    var currentEditing: TableMetrics.Editing? {
        for (r, row) in cells.enumerated() {
            for (c, cell) in row.enumerated() where window?.firstResponder === cell {
                return TableMetrics.Editing(row: r, column: c, selection: cell.selectedRange())
            }
        }
        return nil
    }

    /// Asked to lay the table out again when what the cell being edited shows (its syntax) changes the height of a row.
    var onEditingChange: (() -> Void)?

    private func relayoutIfHeightsChanged() {
        guard !rowHeights.isEmpty,
              TableMetrics.rowHeights(model, width: gridWidth, bodySize: bodySize, editing: currentEditing) != rowHeights else { return }
        onEditingChange?()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let cell = notification.object as? TableCellTextView else { return }
        restyle(cell)
        relayoutIfHeightsChanged()
    }

    private func rebuildCells() {
        cells.joined().forEach { $0.removeFromSuperview() }
        cells = (0..<model.rowCount).map { r in
            (0..<model.columnCount).map { c in
                let cell = TableCellText.makeTextView()
                cell.onResign = { [weak self, weak cell] in
                    // (Once the keyboard has moved on: its syntax is hidden again, and the row may be shorter.)
                    DispatchQueue.main.async {
                        guard let self, let cell else { return }
                        self.restyle(cell)
                        self.relayoutIfHeightsChanged()
                    }
                }
                cell.host = host
                cell.delegate = self
                cell.isRichText = false
                cell.allowsUndo = false
                cell.drawsBackground = false
                cell.isVerticallyResizable = false
                cell.isHorizontallyResizable = false
                cell.textContainer?.lineFragmentPadding = 0
                cell.textContainer?.widthTracksTextView = true
                cell.textContainerInset = NSSize(width: TableMetrics.cellPaddingX - Self.borderGap, height: TableMetrics.cellPaddingY)
                cell.isAutomaticQuoteSubstitutionEnabled = false
                cell.isAutomaticDashSubstitutionEnabled = false
                cell.isAutomaticTextReplacementEnabled = false
                cell.contextMenuProvider = { [weak self, weak cell] in
                    guard let self, let cell, let position = self.position(of: cell) else { return nil }
                    return self.makeMenu(row: position.row, column: position.column)
                }
                addSubview(cell)
                return cell
            }
        }
    }

    private func style(_ cell: TableCellTextView, row: Int, column: Int) {
        let font = TableMetrics.font(bodySize: bodySize, header: TableMetrics.isHeader(model, row: row, column: column))
        let alignment: NSTextAlignment = switch model.alignments[column] { case .left: .left; case .center: .center; case .right: .right }
        cell.insertionPointColor = Palette.rareAccentNS
        cell.selectedTextAttributes = [.backgroundColor: Palette.textSelectionNS]
        cell.typingAttributes = [.font: font, .foregroundColor: Palette.bodyNS, .paragraphStyle: TableCellText.paragraphStyle(alignment)]
        restyle(cell, font: font, alignment: alignment)
    }

    private func position(of cell: NSTextView) -> (row: Int, column: Int)? {
        for (r, row) in cells.enumerated() { if let c = row.firstIndex(where: { $0 === cell }) { return (r, c) } }
        return nil
    }

    /// Puts the cursor in a cell with `selection` (kept within its text).
    func focusCell(row: Int, column: Int, selection: NSRange) {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return }
        let cell = cells[row][column]
        window?.makeFirstResponder(cell)
        let length = (cell.string as NSString).length
        let start = min(selection.location, length)
        cell.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
    }

    func focusCell(row: Int, column: Int, atEnd: Bool = true) {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return }
        let cell = cells[row][column]
        window?.makeFirstResponder(cell)
        let length = (cell.string as NSString).length
        cell.setSelectedRange(NSRange(location: atEnd ? length : 0, length: 0))
    }

    // MARK: Editing

    private func currentModel() -> TableModel {
        var next = model
        for r in 0..<model.rowCount {
            for c in 0..<model.columnCount {
                next.rows[r][c] = cells[r][c].string.trimmingCharacters(in: .whitespaces)
            }
        }
        return next
    }

    func textDidChange(_ notification: Notification) {
        guard let cell = notification.object as? TableCellTextView, let position = position(of: cell) else { return }
        restyle(cell)
        let after = cell.selectedRange()
        if let onType { onType(currentModel(), position, selectionBeforeChange ?? after, after) } else { onChange?(currentModel(), nil) }
        selectionBeforeChange = nil
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        selectionBeforeChange = textView.selectedRange()
        // A cell is one line of the Markdown: line breaks pasted into it become spaces.
        guard let text = replacementString, text.contains(where: \.isNewline) else { return true }
        let clean = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        textView.textStorage?.replaceCharacters(in: range, with: clean)
        textView.setSelectedRange(NSRange(location: range.location + (clean as NSString).length, length: 0))
        textView.didChangeText()
        return false
    }

    private func isOnFirstLine(_ cell: NSTextView) -> Bool { lineIndex(of: cell, last: false) }
    private func isOnLastLine(_ cell: NSTextView) -> Bool { lineIndex(of: cell, last: true) }

    private func lineIndex(of cell: NSTextView, last: Bool) -> Bool {
        guard let lm = cell.layoutManager, let tc = cell.textContainer else { return true }
        let length = (cell.string as NSString).length
        guard length > 0 else { return true }
        lm.ensureLayout(for: tc)
        let caret = min(cell.selectedRange().location, length - 1)
        let glyph = lm.glyphIndexForCharacter(at: caret)
        let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let edge = lm.lineFragmentRect(forGlyphAt: last ? max(lm.numberOfGlyphs - 1, 0) : 0, effectiveRange: nil)
        return line == edge
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let position = position(of: textView) else { return false }
        let (r, c) = position
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            moveFocus(from: (r, c), by: 1)
        case #selector(NSResponder.insertBacktab(_:)):
            moveFocus(from: (r, c), by: -1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            if r + 1 < model.rowCount { focusCell(row: r + 1, column: c) } else { addRow(at: model.rowCount, focus: (model.rowCount, c)) }
        case #selector(NSResponder.moveDown(_:)):
            guard isOnLastLine(textView) else { return false }
            if r + 1 < model.rowCount { focusCell(row: r + 1, column: c) } else { onLeave?(true) }
        case #selector(NSResponder.moveUp(_:)):
            guard isOnFirstLine(textView) else { return false }
            if r > 0 { focusCell(row: r - 1, column: c) } else { onLeave?(false) }
        case #selector(NSResponder.moveLeft(_:)):
            guard textView.selectedRange() == NSRange(location: 0, length: 0) else { return false }
            moveFocus(from: (r, c), by: -1)
        case #selector(NSResponder.moveRight(_:)):
            let sel = textView.selectedRange()
            guard sel.length == 0, sel.location == (textView.string as NSString).length else { return false }
            if r == model.rowCount - 1, c == model.columnCount - 1 { onLeave?(true) } else { moveFocus(from: (r, c), by: 1, atEnd: false) }
        case #selector(NSResponder.cancelOperation(_:)):
            onLeave?(true)
        default:
            return false
        }
        return true
    }

    /// The next (or previous) cell in reading order. Tab in the last cell adds a row.
    private func moveFocus(from position: (row: Int, column: Int), by step: Int, atEnd: Bool = true) {
        let index = position.row * model.columnCount + position.column + step
        let total = model.rowCount * model.columnCount
        if index < 0 { onLeave?(false); return }
        if index >= total {
            if step > 0, atEnd { addRow(at: model.rowCount, focus: (model.rowCount, 0)) } else { onLeave?(true) }
            return
        }
        focusCell(row: index / model.columnCount, column: index % model.columnCount, atEnd: atEnd)
    }

    // MARK: Structure

    func addRow(at index: Int, focus: (row: Int, column: Int)? = nil) {
        var next = currentModel()
        next.insertRow(at: index)
        onChange?(next, focus)
    }

    func addColumn(at index: Int, focus: (row: Int, column: Int)? = nil) {
        var next = currentModel()
        next.insertColumn(at: index)
        onChange?(next, focus)
    }

    /// Spreads the table over the window's width, past the text's margins (for tables with many columns), or puts it
    /// back in the text column. Kept in the table's comment, like the column widths.
    func toggleFullWidth() {
        var next = currentModel()
        next.isFullWidth.toggle()
        onChange?(next, nil)
    }

    func makeColumnsEqual() {
        var next = currentModel()
        next.widths = nil
        onChange?(next, nil)
    }

    private func setAlignment(_ alignment: TableModel.Alignment, column: Int) {
        var next = currentModel()
        next.alignments[column] = alignment
        onChange?(next, nil)
    }

    func makeMenu(row: Int, column: Int) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, action: action)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        if model.isFrontMatter {
            add("Insert Field Above") { [weak self] in self?.addRow(at: row, focus: (row, 0)) }
            add("Insert Field Below") { [weak self] in self?.addRow(at: row + 1, focus: (row + 1, 0)) }
            menu.addItem(.separator())
            add("Delete Field", enabled: model.rowCount > 1) { [weak self] in
                guard let self else { return }
                var next = self.currentModel(); next.removeRow(at: row); self.onChange?(next, nil)
            }
            return menu
        }
        add("Insert Row Above", enabled: row > 0) { [weak self] in self?.addRow(at: row, focus: (row, column)) }
        add("Insert Row Below") { [weak self] in self?.addRow(at: row + 1, focus: (row + 1, column)) }
        add("Insert Column Left") { [weak self] in self?.addColumn(at: column, focus: (row, column)) }
        add("Insert Column Right") { [weak self] in self?.addColumn(at: column + 1, focus: (row, column + 1)) }
        menu.addItem(.separator())
        let alignment = NSMenu()
        for (title, value) in [("Left", TableModel.Alignment.left), ("Center", .center), ("Right", .right)] {
            let item = ClosureMenuItem(title: title) { [weak self] in self?.setAlignment(value, column: column) }
            item.state = model.alignments[column] == value ? .on : .off
            alignment.addItem(item)
        }
        let parent = NSMenuItem(title: "Align Column", action: nil, keyEquivalent: "")
        parent.submenu = alignment
        menu.addItem(parent)
        add("Make Columns Equal Width", enabled: model.widths != nil) { [weak self] in self?.makeColumnsEqual() }
        add(model.isFullWidth ? "Fit Table to Text Width" : "Use Full Window Width") { [weak self] in self?.toggleFullWidth() }
        menu.addItem(.separator())
        add("Move Column Left", enabled: column > 0) { [weak self] in self?.selectedLine = .column(column); self?.moveSelectedLine(by: -1) }
        add("Move Column Right", enabled: column < model.columnCount - 1) { [weak self] in self?.selectedLine = .column(column); self?.moveSelectedLine(by: 1) }
        add("Move Row Up", enabled: row > 1) { [weak self] in self?.selectedLine = .row(row); self?.moveSelectedLine(by: -1) }
        add("Move Row Down", enabled: row > 0 && row < model.rowCount - 1) { [weak self] in self?.selectedLine = .row(row); self?.moveSelectedLine(by: 1) }
        menu.addItem(.separator())
        add("Delete Row", enabled: model.rowCount > 1) { [weak self] in
            guard let self else { return }
            var next = self.currentModel(); next.removeRow(at: row); self.onChange?(next, nil)
        }
        add("Delete Column", enabled: model.columnCount > 1) { [weak self] in
            guard let self else { return }
            var next = self.currentModel(); next.removeColumn(at: column); self.onChange?(next, nil)
        }
        add("Delete Table") { [weak self] in self?.onDelete?() }
        return menu
    }

    // MARK: Mouse

    /// How far in from the grid's outline a click still counts as on the edge of the table.
    private static let edgeWidth: CGFloat = 6

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if resizeBorder(at: local) != nil || grip(at: local) != nil || alignmentButton(at: local) != nil { return self }
        if control(at: local) == .fullWidth { return self }
        // Left of and above the grid is the text's margin and the line above: only a grip there belongs to the table.
        if local.x < 0 || local.y < 0 { return nil }
        if gridRect.insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(local) { return super.hitTest(point) }
        return self
    }

    private func control(at point: NSPoint) -> Control? {
        guard !model.isFrontMatter else { return nil }
        if isEditable, fullWidthRect.insetBy(dx: -2, dy: -2).contains(point) { return .fullWidth }
        if addRowRect.insetBy(dx: 0, dy: -4).contains(point) { return .addRow }
        if addColumnRect.insetBy(dx: -4, dy: 0).contains(point) { return .addColumn }
        return nil
    }

    // MARK: Selecting and moving columns and rows

    /// The grip of a column sits just above the table, the grip of a body row just left of it.
    /// Clicking a grip selects the column or row, dragging it moves it.
    func gripRect(_ line: Line) -> NSRect {
        switch line {
        case .column(let c):
            let edges = columnEdges()
            return NSRect(x: (edges[c] + edges[c + 1]) / 2 - 11, y: -Self.topGutter / 2 - 2.5, width: 22, height: 5)
        case .row(let r):
            let y = rowHeights.prefix(r).reduce(0, +)
            return NSRect(x: -Self.leftGutter / 2 - 2.5, y: y + rowHeights[r] / 2 - 11, width: 5, height: 22)
        }
    }

    /// The grip at `point`, if any. The area that counts is a little larger than the drawn grip.
    func grip(at point: NSPoint) -> Line? {
        guard isEditable, !model.isFrontMatter, !rowHeights.isEmpty else { return nil }
        for c in 0..<model.columnCount where gripRect(.column(c)).insetBy(dx: -4, dy: -2).contains(point) { return .column(c) }
        for r in 1..<max(model.rowCount, 1) where gripRect(.row(r)).insetBy(dx: -2, dy: -4).contains(point) { return .row(r) }
        return nil
    }

    private func column(atX x: CGFloat) -> Int {
        let edges = columnEdges()
        return (0..<model.columnCount).first { x < edges[$0 + 1] } ?? model.columnCount - 1
    }

    private func row(atY y: CGFloat) -> Int {
        var bottom: CGFloat = 0
        for (r, h) in rowHeights.enumerated() { bottom += h; if y < bottom { return r } }
        return model.rowCount - 1
    }

    /// Selects a column or row (nil: nothing). The table takes the keyboard, so Delete and the arrow keys act on it.
    func select(_ line: Line?) {
        selectedLine = line
        if line != nil { window?.makeFirstResponder(self) }
    }

    override var acceptsFirstResponder: Bool { selectedLine != nil }

    override func resignFirstResponder() -> Bool {
        selectedLine = nil
        return true
    }

    private struct LineDrag {
        var line: Line
        var original: TableModel
        var last: TableModel
        var startPoint: NSPoint
    }
    private var lineDrag: LineDrag?

    /// Starts dragging the grip at `point`: selects its column or row. Returns whether there was a grip.
    @discardableResult
    func beginLineDrag(at point: NSPoint) -> Bool {
        guard let line = grip(at: point) else { return false }
        select(line)
        let current = currentModel()
        lineDrag = LineDrag(line: line, original: current, last: current, startPoint: point)
        onColumnDrag?(.began)
        return true
    }

    /// The table follows the pointer: the column or row moves to where the pointer is.
    func dragLine(to point: NSPoint) {
        guard var drag = lineDrag else { return }
        var next = drag.last
        let line: Line
        switch drag.line {
        case .column(let c):
            let edges = columnEdges()
            let target = Self.dragTarget(from: c, pointer: point.x, sizes: (0..<model.columnCount).map { edges[$0 + 1] - edges[$0] }, lowest: 0)
            guard target != c else { return }
            next.moveColumn(from: c, to: target)
            line = .column(target)
        case .row(let r):
            let target = Self.dragTarget(from: r, pointer: point.y, sizes: rowHeights, lowest: 1)
            guard target != r else { return }
            next.moveRow(from: r, to: target)
            line = .row(target)
        }
        drag.line = line
        drag.last = next
        lineDrag = drag
        selectedLine = line
        onColumnDrag?(.changed(next))
    }

    /// Where a dragged column or row (at `current`, among lines `sizes` wide or tall) belongs with the pointer at
    /// `pointer`: it passes a neighbour once the pointer crosses that neighbour's middle. After passing, the neighbour's
    /// middle is behind the pointer, so a tall row (or wide column) can't make it flip back and forth.
    static func dragTarget(from current: Int, pointer: CGFloat, sizes: [CGFloat], lowest: Int) -> Int {
        var sizes = sizes
        var i = current
        while true {
            let start = sizes[..<i].reduce(0, +)
            if i + 1 < sizes.count, pointer > start + sizes[i] + sizes[i + 1] / 2 {
                sizes.swapAt(i, i + 1); i += 1
            } else if i - 1 >= lowest, pointer < start - sizes[i - 1] / 2 {
                sizes.swapAt(i, i - 1); i -= 1
            } else {
                return i
            }
        }
    }

    func endLineDrag() {
        guard let drag = lineDrag else { return }
        lineDrag = nil
        onColumnDrag?(.ended(drag.last != drag.original ? drag.last : nil))
        window?.makeFirstResponder(self) // the rewrite may have moved the keyboard; the selection keeps it
        selectedLine = drag.line
        // The alignment buttons come back now that the mouse is up (the selection itself didn't change, so nothing else redraws).
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// Moves the selected column or row one place (direction -1: left/up, +1: right/down).
    func moveSelectedLine(by direction: Int) {
        guard let line = selectedLine else { return }
        var next = currentModel()
        switch line {
        case .column(let c):
            let to = c + direction
            guard next.alignments.indices.contains(to) else { return }
            next.moveColumn(from: c, to: to)
            selectedLine = .column(to)
        case .row(let r):
            let to = r + direction
            guard to >= 1, to < next.rowCount else { return }
            next.moveRow(from: r, to: to)
            selectedLine = .row(to)
        }
        onChange?(next, nil)
        window?.makeFirstResponder(self)
    }

    func deleteSelectedLine() {
        guard let line = selectedLine else { return }
        var next = currentModel()
        switch line {
        case .column(let c):
            guard next.columnCount > 1 else { return }
            next.removeColumn(at: c)
            selectedLine = next.columnCount > 0 ? .column(min(c, next.columnCount - 1)) : nil
        case .row(let r):
            guard next.rowCount > 1 else { return }
            next.removeRow(at: r)
            selectedLine = next.rowCount > 1 ? .row(min(r, next.rowCount - 1)) : nil
        }
        onChange?(next, nil)
        window?.makeFirstResponder(selectedLine == nil ? host : self)
    }

    override func keyDown(with event: NSEvent) {
        guard let line = selectedLine else { return super.keyDown(with: event) }
        let option = event.modifierFlags.contains(.option)
        switch (event.keyCode, line) {
        case (51, _), (117, _): deleteSelectedLine()                      // Delete, Forward Delete
        case (53, _): select(nil); window?.makeFirstResponder(host)        // Escape
        case (123, .column(let c)): option ? moveSelectedLine(by: -1) : select(.column(max(c - 1, 0)))
        case (124, .column(let c)): option ? moveSelectedLine(by: 1) : select(.column(min(c + 1, model.columnCount - 1)))
        case (126, .row(let r)): option ? moveSelectedLine(by: -1) : select(.row(max(r - 1, 1)))
        case (125, .row(let r)): option ? moveSelectedLine(by: 1) : select(.row(min(r + 1, model.rowCount - 1)))
        default: super.keyDown(with: event)
        }
    }

    // MARK: Resizing columns

    /// How close to a column border (either side) the pointer must be to drag it.
    static let resizeGrab: CGFloat = 4

    /// The border at `point` that can be dragged: `c` is the one between column `c` and `c + 1`. The table's
    /// outer edges can't be dragged; its width is the text column's.
    func resizeBorder(at point: NSPoint) -> Int? {
        guard isEditable, !model.isFrontMatter, model.columnCount > 1, point.y >= 0, point.y <= gridHeight else { return nil }
        let edges = columnEdges()
        return (1..<edges.count - 1).first { abs(point.x - edges[$0]) <= Self.resizeGrab }.map { $0 - 1 }
    }

    private struct ColumnDrag {
        var border: Int
        var startX: CGFloat
        var startWidths: [CGFloat]
        var original: TableModel
        var last: TableModel
    }
    private var columnDrag: ColumnDrag?

    static var resizeCursor: NSCursor {
        if #available(macOS 15.0, *) { return .columnResize } else { return .resizeLeftRight }
    }

    /// The table with the border dragged `dx` points: only the two columns beside it change, and neither gets
    /// narrower than the minimum.
    func model(resizing border: Int, by dx: CGFloat, from widths: [CGFloat], base: TableModel) -> TableModel {
        let minimum = TableMetrics.minimumColumnWidth
        let left = widths[border], right = widths[border + 1]
        let shift = min(max(dx, minimum - left), right - minimum)
        var next = widths
        next[border] = left + shift
        next[border + 1] = right - shift
        var result = base
        let total = next.reduce(0, +)
        result.widths = next.map { Double($0 / total) }
        return result
    }

    /// Starts dragging the column border at `point`, if there is one. Returns whether a drag started.
    @discardableResult
    func beginColumnDrag(at point: NSPoint) -> Bool {
        guard let border = resizeBorder(at: point) else { return false }
        let current = currentModel()
        columnDrag = ColumnDrag(border: border, startX: point.x, startWidths: TableMetrics.columnWidths(current, width: gridWidth),
                                original: current, last: current)
        onColumnDrag?(.began)
        return true
    }

    func dragColumn(to x: CGFloat) {
        guard var drag = columnDrag else { return }
        let next = model(resizing: drag.border, by: x - drag.startX, from: drag.startWidths, base: drag.original)
        guard next.comment != drag.last.comment else { return } // nothing that would be written changed
        drag.last = next
        columnDrag = drag
        onColumnDrag?(.changed(next))
    }

    func endColumnDrag() {
        guard let drag = columnDrag else { return }
        columnDrag = nil
        onColumnDrag?(.ended(drag.last != drag.original ? drag.last : nil))
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if lineDrag != nil { NSCursor.closedHand.set(); dragLine(to: point); return }
        guard columnDrag != nil else { return super.mouseDragged(with: event) }
        dragColumn(to: point.x)
    }

    override func mouseUp(with event: NSEvent) {
        if lineDrag != nil { endLineDrag(); window?.invalidateCursorRects(for: self); return }
        guard columnDrag != nil else { return super.mouseUp(with: event) }
        endColumnDrag()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard isEditable, !model.isFrontMatter, !rowHeights.isEmpty else { return }
        for c in 0..<model.columnCount { addCursorRect(gripRect(.column(c)).insetBy(dx: -4, dy: -2), cursor: .openHand) }
        for r in 1..<max(model.rowCount, 1) { addCursorRect(gripRect(.row(r)).insetBy(dx: -2, dy: -4), cursor: .openHand) }
        for (_, rect) in alignmentButtons() { addCursorRect(rect, cursor: .pointingHand) }
        guard model.columnCount > 1 else { return }
        for x in columnEdges().dropFirst().dropLast() {
            addCursorRect(NSRect(x: x - Self.resizeGrab, y: 0, width: 2 * Self.resizeGrab, height: gridHeight), cursor: Self.resizeCursor)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let button = alignmentButton(at: point), case .column(let c)? = selectedLine { setAlignment(button, column: c); return }
        if beginLineDrag(at: point) { return }
        if beginColumnDrag(at: point) { return }
        select(nil)
        switch control(at: point) {
        case .addRow: addRow(at: model.rowCount, focus: (model.rowCount, 0))
        case .addColumn: addColumn(at: model.columnCount, focus: (0, model.columnCount))
        case .fullWidth: toggleFullWidth()
        case nil:
            // The edge of the table: a click selects the table, a drag moves it (like a code block's edge).
            if gridRect.contains(point) {
                onSelectBlock?()
                if isEditable, !model.isFrontMatter { trackEdgePress(from: event) } // (frontmatter stays at the top)
            }
        }
    }

    /// Whether `point` is on the table's edge: the band along its outline, where it can be grabbed.
    func isOnEdge(_ point: NSPoint) -> Bool {
        gridRect.contains(point) && !gridRect.insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(point)
    }

    /// After a press on the edge: once the pointer moves a little, the table is dragged (its Markdown, with a picture
    /// of the table to show under the pointer). Where it's dropped, the text view takes it from there.
    private func trackEdgePress(from event: NSEvent) {
        let start = event.locationInWindow
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { return }
            guard hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 else { continue }
            beginTableDrag(with: event)
            return
        }
    }

    func beginTableDrag(with event: NSEvent) {
        guard let text = dragText?() else { return }
        let item = NSDraggingItem(pasteboardWriter: text as NSString)
        let frame = NSRect(x: 0, y: 0, width: gridWidth, height: gridHeight)
        let image = NSImage(size: frame.size)
        if let rep = bitmapImageRepForCachingDisplay(in: frame) {
            cacheDisplay(in: frame, to: rep)
            image.addRepresentation(rep)
        }
        let faded = NSImage(size: frame.size, flipped: false) { rect in
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.75)
            return true
        }
        item.setDraggingFrame(frame, contents: faded)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy] : .copy
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let position = cell(at: point) ?? (row: model.rowCount - 1, column: model.columnCount - 1)
        return makeMenu(row: position.row, column: position.column)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        isPointerInside = true
        hovered = control(at: point)
        updateHoveredLines(at: point)
        hoveredAlignment = alignmentButton(at: point)
        if isOverAlignmentBar(point) { NSCursor.arrow.set() }
        else if grip(at: point) != nil { NSCursor.openHand.set() }
        else if isEditable, resizeBorder(at: point) == nil, isOnEdge(point) { LiveTextView.moveCursor.set() }
        else if resizeBorder(at: point) != nil { Self.resizeCursor.set() }
    }
    override func mouseEntered(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        isPointerInside = true
        hoveredAlignment = alignmentButton(at: point)
        hovered = control(at: point)
        updateHoveredLines(at: point)
    }
    override func mouseExited(with event: NSEvent) { isPointerInside = false; hoveredAlignment = nil; hovered = nil; hoveredColumn = nil; hoveredRow = nil; hoveredGrip = nil }

    /// Over a cell both its column's and its row's grips show; over a grip (outside the grid) just that one.
    private func updateHoveredLines(at point: NSPoint) {
        hoveredGrip = grip(at: point)
        let inColumns = point.x >= 0 && point.x < gridWidth
        let inRows = point.y >= 0 && point.y < gridHeight
        hoveredColumn = inColumns && (inRows || point.y >= -Self.topGutter && point.y < 0) ? column(atX: point.x) : nil
        let r = inRows && (inColumns || point.x >= -Self.leftGutter && point.x < 0) ? row(atY: point.y) : nil
        hoveredRow = r == 0 ? nil : r
    }

    override func cursorUpdate(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if lineDrag != nil { NSCursor.closedHand.set() }
        else if grip(at: point) != nil { NSCursor.openHand.set() }
        else if resizeBorder(at: point) != nil || columnDrag != nil { Self.resizeCursor.set() }
        else if control(at: point) != nil { NSCursor.pointingHand.set() }
        else if isOverAlignmentBar(point) { NSCursor.arrow.set() }
        else if isEditable, isOnEdge(point) { LiveTextView.moveCursor.set() } // grab it here to move it
        else if point.x < 0 || point.y < 0 { NSCursor.iBeam.set() } // the text's margin or the line above
        else if gridRect.insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(point) { super.cursorUpdate(with: event) }
        else { NSCursor.arrow.set() }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !rowHeights.isEmpty else { return }
        let outline = NSBezierPath(roundedRect: gridRect.insetBy(dx: 0.5, dy: 0.5), xRadius: TableMetrics.cornerRadius, yRadius: TableMetrics.cornerRadius)
        NSGraphicsContext.current?.saveGraphicsState()
        outline.addClip()
        // The header row has a tint (in frontmatter: the column of keys).
        Palette.subtleBackgroundNS.setFill()
        if model.isFrontMatter, let keys = columnEdges().dropFirst().first {
            NSRect(x: 0, y: 0, width: keys, height: gridHeight).fill()
        } else {
            NSRect(x: 0, y: 0, width: gridWidth, height: rowHeights[0]).fill()
        }
        // Lines between the rows and columns.
        Palette.borderNS.setFill()
        var y: CGFloat = 0
        for h in rowHeights.dropLast() { y += h; NSRect(x: 0, y: y - 0.5, width: gridWidth, height: 1).fill() }
        for x in columnEdges().dropFirst().dropLast() { NSRect(x: x - 0.5, y: 0, width: 1, height: gridHeight).fill() }
        // A selected column or row: tinted and outlined in the accent colour.
        if let line = selectedLine {
            let rect = lineRect(line)
            Palette.selectionWashNS.setFill()
            rect.fill()
            Palette.selectionBorderNS.setStroke()
            let outlineOfLine = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
            outlineOfLine.lineWidth = 2
            outlineOfLine.stroke()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
        Palette.borderNS.setStroke() // (the same colour as the dividers)
        outline.lineWidth = 1
        outline.stroke()
        if isSelectedBlock {
            let selected = NSBezierPath(roundedRect: gridRect.insetBy(dx: 1, dy: 1), xRadius: TableMetrics.cornerRadius, yRadius: TableMetrics.cornerRadius)
            selected.lineWidth = 2
            Palette.selectionBorderNS.setStroke()
            selected.stroke()
        }
        guard !model.isFrontMatter else { return } // (no grips or controls: its shape is the YAML's)
        drawGrips()
        drawAlignmentButtons()
        if isEditable, isPointerInside || hovered == .fullWidth { drawFullWidthButton() }
        if let hovered, hovered != .fullWidth {
            let rect = hovered == .addRow ? addRowRect : addColumnRect
            Palette.hoverSubtleNS.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let plus = NSBezierPath()
            plus.move(to: NSPoint(x: c.x - 5, y: c.y)); plus.line(to: NSPoint(x: c.x + 5, y: c.y))
            plus.move(to: NSPoint(x: c.x, y: c.y - 5)); plus.line(to: NSPoint(x: c.x, y: c.y + 5))
            plus.lineWidth = 1.5
            plus.lineCapStyle = .round
            Palette.primaryNS.setStroke() // (shown only under the pointer)
            plus.stroke()
        }
    }
}

extension TableBlockView {
    /// Arrows pointing out (spread the table) or in (back to the text's width); a tint under the pointer.
    fileprivate func drawFullWidthButton() {
        let rect = fullWidthRect
        if hoveredFullWidth {
            Palette.hoverSubtleNS.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        }
        let name = model.isFullWidth ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.right"
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: hoveredFullWidth ? Palette.primaryNS : Palette.secondaryNS))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = image.size
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// The whole area of a column or row.
    func lineRect(_ line: Line) -> NSRect {
        switch line {
        case .column(let c):
            let edges = columnEdges()
            return NSRect(x: edges[c], y: 0, width: edges[c + 1] - edges[c], height: rowHeights.reduce(0, +))
        case .row(let r):
            return NSRect(x: 0, y: rowHeights.prefix(r).reduce(0, +), width: gridWidth, height: rowHeights[r])
        }
    }

    /// The grips of the column and row under the pointer, and of the selected one.
    fileprivate func drawGrips() {
        guard isEditable, !rowHeights.isEmpty else { return }
        let hover = gripsToDraw
        var lines: [Line] = []
        if let c = hover.column { lines.append(.column(c)) }
        if let r = hover.row { lines.append(.row(r)) }
        if let selectedLine, !lines.contains(selectedLine) { lines.append(selectedLine) }
        for line in lines where lineExists(line) {
            // Outlined like the grid; tinted under the pointer; filled with the selection colour when selected.
            let grip = NSBezierPath(roundedRect: gripRect(line).insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
            if line == selectedLine {
                Palette.selectionBorderNS.setFill()
                grip.fill()
                continue
            }
            if line == hover.hovered {
                Palette.hoverSubtleNS.setFill()
                grip.fill()
            }
            Palette.borderNS.setStroke()
            grip.lineWidth = 1
            grip.stroke()
        }
    }

    // MARK: Alignment buttons

    /// The three buttons (left, centre, right) above a selected column. They are not there while the column is being
    /// dragged, and appear when it is let go (or selected with the keyboard).
    private static let alignmentSymbols: [(TableModel.Alignment, String)] = [(.left, "text.alignleft"), (.center, "text.aligncenter"), (.right, "text.alignright")]
    private static let buttonSide: CGFloat = 26

    func alignmentButtons() -> [(TableModel.Alignment, NSRect)] {
        guard isEditable, lineDrag == nil, case .column(let c)? = selectedLine, c < model.columnCount, !rowHeights.isEmpty else { return [] }
        let edges = columnEdges()
        let side = Self.buttonSide
        let width = side * 3 + 8
        let x = min(max((edges[c] + edges[c + 1]) / 2 - width / 2, -Self.leftGutter), gridWidth + Self.rightGutter - width)
        let y = -Self.topGutter - Self.alignmentBarSpace + 3
        return Self.alignmentSymbols.enumerated().map { i, entry in
            (entry.0, NSRect(x: x + 4 + CGFloat(i) * side, y: y + 2, width: side, height: Self.alignmentBarSpace - 10))
        }
    }

    /// Whether `point` is on the bar of alignment buttons (padding included).
    func isOverAlignmentBar(_ point: NSPoint) -> Bool {
        let buttons = alignmentButtons()
        guard let first = buttons.first, let last = buttons.last else { return false }
        return NSRect(x: first.1.minX - 4, y: first.1.minY - 4, width: last.1.maxX - first.1.minX + 8, height: first.1.height + 8).contains(point)
    }

    func alignmentButton(at point: NSPoint) -> TableModel.Alignment? {
        alignmentButtons().first { $0.1.insetBy(dx: -1, dy: -3).contains(point) }?.0
    }

    private func drawAlignmentButtons() {
        let buttons = alignmentButtons()
        guard case .column(let c)? = selectedLine, let first = buttons.first, let last = buttons.last else { return }
        let padding: CGFloat = 4 // the same all round
        let bar = NSRect(x: first.1.minX - padding, y: first.1.minY - padding, width: last.1.maxX - first.1.minX + 2 * padding, height: first.1.height + 2 * padding)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        Palette.canvasNS.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 8, yRadius: 8).fill()
        NSGraphicsContext.restoreGraphicsState()
        Palette.borderNS.setStroke()
        let outline = NSBezierPath(roundedRect: bar.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        outline.lineWidth = 1
        outline.stroke()
        for (alignment, rect) in buttons {
            let current = model.alignments[c] == alignment
            let lit = hoveredAlignment == alignment
            if current || lit {
                (current ? Palette.selectionWashNS : Palette.hoverSubtleNS).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 0), xRadius: 6, yRadius: 6).fill()
            }
            let tint = current || lit ? Palette.primaryNS : Palette.secondaryNS
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium).applying(.init(paletteColors: [tint]))
            guard let name = Self.alignmentSymbols.first(where: { $0.0 == alignment })?.1,
                  let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { continue }
            let size = image.size
            image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private func lineExists(_ line: Line) -> Bool {
        switch line {
        case .column(let c): c < model.columnCount
        case .row(let r): r > 0 && r < model.rowCount
        }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

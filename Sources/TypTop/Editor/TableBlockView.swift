import AppKit
import TypTopCore

/// One cell of a table: a small text view that wraps its text and grows with it (the row follows).
final class TableCellTextView: NSTextView {
    /// The text view of the document, whose undo history the cell shares.
    weak var host: NSTextView?
    var contextMenuProvider: (() -> NSMenu?)?

    override var undoManager: UndoManager? { host?.undoManager ?? super.undoManager }
    override func menu(for event: NSEvent) -> NSMenu? { contextMenuProvider?() ?? super.menu(for: event) }
}

/// A pipe table drawn as a grid. Its Markdown lines are collapsed in the text; this view sits over the room the layout
/// manager made for it. Each cell is edited in place; any change is handed back as a new `TableModel`, which the
/// coordinator writes to the text, so the Markdown stays the one source of truth.
@MainActor
final class TableBlockView: NSView, NSTextViewDelegate {
    /// Room right of the grid for the "add a column" control.
    static let rightGutter: CGFloat = 30
    static let controlThickness: CGFloat = 20

    private(set) var model: TableModel
    private(set) var gridWidth: CGFloat = 400
    private var bodySize: CGFloat = 16
    private(set) var cells: [[TableCellTextView]] = []
    private var rowHeights: [CGFloat] = []
    weak var host: NSTextView? { didSet { cells.joined().forEach { $0.host = host } } }

    /// The edited table, and which cell should have the cursor afterwards (nil: leave it where it is).
    var onChange: ((TableModel, (row: Int, column: Int)?) -> Void)?
    /// A click on the edge of the table: select the table as a block.
    var onSelectBlock: (() -> Void)?
    var onDelete: (() -> Void)?
    /// The cursor leaves the table (forward: below it, otherwise above it).
    var onLeave: ((Bool) -> Void)?

    var isEditable = true
    var isSelectedBlock = false { didSet { if oldValue != isSelectedBlock { needsDisplay = true } } }

    private enum Control { case addRow, addColumn }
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

    private func columnEdges() -> [CGFloat] {
        let n = model.columnCount
        return (0...n).map { (CGFloat($0) * gridWidth / CGFloat(n)).rounded() }
    }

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
        rowHeights = TableMetrics.rowHeights(model, width: gridWidth, bodySize: bodySize)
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
                cell.frame = cellFrame(row: r, column: c)
            }
        }
        setFrameSize(NSSize(width: gridWidth + Self.rightGutter, height: gridHeight + TableMetrics.bottomInset))
        needsDisplay = true
    }

    private func rebuildCells() {
        cells.joined().forEach { $0.removeFromSuperview() }
        cells = (0..<model.rowCount).map { r in
            (0..<model.columnCount).map { c in
                let cell = TableCellTextView(frame: .zero)
                cell.host = host
                cell.delegate = self
                cell.isRichText = false
                cell.allowsUndo = true
                cell.drawsBackground = false
                cell.isVerticallyResizable = false
                cell.isHorizontallyResizable = false
                cell.textContainer?.lineFragmentPadding = 0
                cell.textContainer?.widthTracksTextView = true
                cell.textContainerInset = NSSize(width: TableMetrics.cellPaddingX, height: TableMetrics.cellPaddingY)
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
        cell.font = TableMetrics.font(bodySize: bodySize, header: row == 0)
        cell.textColor = Palette.primaryNS
        cell.insertionPointColor = Palette.accentNS
        cell.selectedTextAttributes = [.backgroundColor: Palette.selectionNS]
        cell.alignment = switch model.alignments[column] { case .left: .left; case .center: .center; case .right: .right }
        cell.typingAttributes[.foregroundColor] = Palette.primaryNS
    }

    private func position(of cell: NSTextView) -> (row: Int, column: Int)? {
        for (r, row) in cells.enumerated() { if let c = row.firstIndex(where: { $0 === cell }) { return (r, c) } }
        return nil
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
        guard let cell = notification.object as? TableCellTextView, position(of: cell) != nil else { return }
        onChange?(currentModel(), nil)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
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
    private static let edgeWidth: CGFloat = 5

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if gridRect.insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(local) { return super.hitTest(point) }
        return self
    }

    private func control(at point: NSPoint) -> Control? {
        if addRowRect.insetBy(dx: 0, dy: -4).contains(point) { return .addRow }
        if addColumnRect.insetBy(dx: -4, dy: 0).contains(point) { return .addColumn }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch control(at: point) {
        case .addRow: addRow(at: model.rowCount, focus: (model.rowCount, 0))
        case .addColumn: addColumn(at: model.columnCount, focus: (0, model.columnCount))
        case nil:
            if gridRect.contains(point) { onSelectBlock?() }
        }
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

    override func mouseMoved(with event: NSEvent) { hovered = control(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { hovered = control(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func cursorUpdate(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if control(at: point) != nil { NSCursor.pointingHand.set() }
        else if gridRect.insetBy(dx: Self.edgeWidth, dy: Self.edgeWidth).contains(point) { super.cursorUpdate(with: event) }
        else { NSCursor.arrow.set() }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !rowHeights.isEmpty else { return }
        let outline = NSBezierPath(roundedRect: gridRect.insetBy(dx: 0.5, dy: 0.5), xRadius: TableMetrics.cornerRadius, yRadius: TableMetrics.cornerRadius)
        NSGraphicsContext.current?.saveGraphicsState()
        outline.addClip()
        // The header row has a tint.
        Palette.codeBackgroundNS.setFill()
        NSRect(x: 0, y: 0, width: gridWidth, height: rowHeights[0]).fill()
        // Lines between the rows and columns.
        Palette.ruleNS.withAlphaComponent(0.6).setFill()
        var y: CGFloat = 0
        for h in rowHeights.dropLast() { y += h; NSRect(x: 0, y: y - 0.5, width: gridWidth, height: 1).fill() }
        for x in columnEdges().dropFirst().dropLast() { NSRect(x: x - 0.5, y: 0, width: 1, height: gridHeight).fill() }
        NSGraphicsContext.current?.restoreGraphicsState()
        Palette.ruleNS.setStroke()
        outline.lineWidth = 1
        outline.stroke()
        if isSelectedBlock {
            let selected = NSBezierPath(roundedRect: gridRect.insetBy(dx: 1, dy: 1), xRadius: TableMetrics.cornerRadius, yRadius: TableMetrics.cornerRadius)
            selected.lineWidth = 2
            Palette.accentNS.setStroke()
            selected.stroke()
        }
        if let hovered {
            let rect = hovered == .addRow ? addRowRect : addColumnRect
            Palette.codeBackgroundNS.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let plus = NSBezierPath()
            plus.move(to: NSPoint(x: c.x - 5, y: c.y)); plus.line(to: NSPoint(x: c.x + 5, y: c.y))
            plus.move(to: NSPoint(x: c.x, y: c.y - 5)); plus.line(to: NSPoint(x: c.x, y: c.y + 5))
            plus.lineWidth = 1.5
            plus.lineCapStyle = .round
            Palette.secondaryNS.setStroke()
            plus.stroke()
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

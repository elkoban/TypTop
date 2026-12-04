import AppKit
import TypTopCore

/// The measurements of a table: how tall its rows are for a given width. The layout manager uses them to make room
/// for the table in the text, and the table view uses the same numbers to place its cells.
@MainActor
enum TableMetrics {
    static let cellPaddingX: CGFloat = 12
    static let cellPaddingY: CGFloat = 8
    /// Space above the grid: also where the column grips appear.
    static let topInset: CGFloat = 12
    /// Space below the grid: also where the "add a row" control appears.
    static let bottomInset: CGFloat = 26
    static let cornerRadius: CGFloat = 10
    static let minimumColumnWidth: CGFloat = 40

    static func font(bodySize: CGFloat, header: Bool) -> NSFont {
        Typography.font(ofSize: bodySize, weight: header ? .semibold : .regular)
    }

    /// Whether a cell is a header: the first row, or in frontmatter the first column (its keys).
    static func isHeader(_ model: TableModel, row: Int, column: Int) -> Bool {
        model.isFrontMatter ? column == 0 : row == 0
    }

    /// Space below the grid: room for the "add a row" control (frontmatter has none).
    static func bottomInset(_ model: TableModel) -> CGFloat { model.isFrontMatter ? topInset : bottomInset }

    /// How wide each column of a grid `width` wide is: its share of the width (equal shares without a widths
    /// comment), but never narrower than `minimumColumnWidth`. The columns that have room give it up to the narrow ones.
    static func columnWidths(_ model: TableModel, width: CGFloat) -> [CGFloat] {
        let n = max(model.columnCount, 1)
        let shares = model.widths ?? Array(repeating: 1 / Double(n), count: n)
        var result = shares.map { CGFloat($0) * width }
        // Too narrow for every column to get the minimum: equal columns, so the grid still fits.
        guard CGFloat(n) * minimumColumnWidth < width else { return Array(repeating: width / CGFloat(n), count: n) }
        // Raise the narrow columns to the minimum and take the difference from the others, in proportion.
        var fixed = Set<Int>()
        while let i = result.indices.first(where: { !fixed.contains($0) && result[$0] < minimumColumnWidth }) {
            fixed.insert(i)
            result[i] = minimumColumnWidth
            let free = result.indices.filter { !fixed.contains($0) }
            let freeTotal = free.map { result[$0] }.reduce(0, +)
            let available = width - CGFloat(fixed.count) * minimumColumnWidth
            for j in free { result[j] = result[j] / freeTotal * available }
        }
        return result
    }

    /// Where each column starts, plus the right edge of the last one: `columnCount + 1` values, rounded to whole points.
    static func columnEdges(_ model: TableModel, width: CGFloat) -> [CGFloat] {
        var edges: [CGFloat] = [0]
        var x: CGFloat = 0
        for w in columnWidths(model, width: width) { x += w; edges.append(x.rounded()) }
        return edges
    }

    /// Height of one cell's text when wrapped to the column.
    /// The cell being edited and where its cursor is: the syntax around the cursor is shown, so it takes room.
    struct Editing: Equatable {
        var row: Int
        var column: Int
        var selection: NSRange
    }

    static func textHeight(_ text: String, width: CGFloat, font: NSFont, alignment: NSTextAlignment, selection: NSRange? = nil) -> CGFloat {
        let inner = max(width - 2 * cellPaddingX, 10)
        let layoutManager = NSLayoutManager()
        layoutManager.delegate = HiddenSyntaxLayoutDelegate.shared
        let storage = NSTextStorage(attributedString: TableCellText.measuring(text, font: font, alignment: alignment, selection: selection))
        let container = NSTextContainer(size: NSSize(width: inner, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)
        return ceil(layoutManager.usedRect(for: container).height)
    }

    /// The height of each row for a grid `width` wide.
    static func rowHeights(_ model: TableModel, width: CGFloat, bodySize: CGFloat, editing: Editing? = nil) -> [CGFloat] {
        let columns = columnWidths(model, width: width)
        return model.rows.enumerated().map { r, row in
            let tallest = row.enumerated().map { c, text in
                textHeight(text, width: columns[min(c, columns.count - 1)], font: font(bodySize: bodySize, header: isHeader(model, row: r, column: c)), alignment: .left,
                           selection: editing.flatMap { $0.row == r && $0.column == c ? $0.selection : nil })
            }.max() ?? 0
            return tallest + 2 * cellPaddingY
        }
    }

    /// The room the table takes in the text: space above, the grid, and space below.
    static func totalHeight(_ model: TableModel, width: CGFloat, bodySize: CGFloat, editing: Editing? = nil) -> CGFloat {
        topInset + rowHeights(model, width: width, bodySize: bodySize, editing: editing).reduce(0, +) + bottomInset(model)
    }
}

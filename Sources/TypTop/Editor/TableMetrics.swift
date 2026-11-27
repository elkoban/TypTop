import AppKit
import TypTopCore

/// The measurements of a table: how tall its rows are for a given width. The layout manager uses them to make room
/// for the table in the text, and the table view uses the same numbers to place its cells.
enum TableMetrics {
    static let cellPaddingX: CGFloat = 12
    static let cellPaddingY: CGFloat = 8
    /// Space above the grid.
    static let topInset: CGFloat = 6
    /// Space below the grid: also where the "add a row" control appears.
    static let bottomInset: CGFloat = 26
    static let cornerRadius: CGFloat = 10
    static let minimumColumnWidth: CGFloat = 40

    static func font(bodySize: CGFloat, header: Bool) -> NSFont {
        Typography.font(ofSize: bodySize, weight: header ? .semibold : .regular)
    }

    static func columnWidth(columns: Int, width: CGFloat) -> CGFloat {
        max(minimumColumnWidth, width / CGFloat(max(columns, 1)))
    }

    /// Height of one cell's text when wrapped to the column.
    static func textHeight(_ text: String, width: CGFloat, font: NSFont, alignment: NSTextAlignment) -> CGFloat {
        let inner = max(width - 2 * cellPaddingX, 10)
        let layoutManager = NSLayoutManager()
        let storage = NSTextStorage(string: text.isEmpty ? " " : text, attributes: [.font: font])
        let container = NSTextContainer(size: NSSize(width: inner, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)
        return ceil(layoutManager.usedRect(for: container).height)
    }

    /// The height of each row for a grid `width` wide.
    static func rowHeights(_ model: TableModel, width: CGFloat, bodySize: CGFloat) -> [CGFloat] {
        let column = columnWidth(columns: model.columnCount, width: width)
        return model.rows.enumerated().map { r, row in
            let font = Self.font(bodySize: bodySize, header: r == 0)
            let tallest = row.map { textHeight($0, width: column, font: font, alignment: .left) }.max() ?? 0
            return tallest + 2 * cellPaddingY
        }
    }

    /// The room the table takes in the text: space above, the grid, and space below.
    static func totalHeight(_ model: TableModel, width: CGFloat, bodySize: CGFloat) -> CGFloat {
        topInset + rowHeights(model, width: width, bodySize: bodySize).reduce(0, +) + bottomInset
    }
}

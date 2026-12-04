import Foundation

/// A GFM pipe table: a header row, a delimiter row that gives each column's alignment, and body rows.
/// The model is what the table view edits; `markdown()` writes it back as text.
public struct TableModel: Equatable, Sendable {
    public enum Alignment: String, Sendable, CaseIterable {
        case left, center, right
    }

    public var alignments: [Alignment]
    /// `rows[0]` is the header. Every row has `alignments.count` cells.
    public var rows: [[String]]
    /// Each column's share of the table's width (they add up to 1), or `nil` for equal columns. Markdown has no
    /// column widths, so they are kept in a comment on the line right above the table (see `comment`).
    public var widths: [Double]? {
        didSet { if widths != oldValue { normalizeWidths() } }
    }
    /// Whether the table spreads over the whole width of the window, past the text's margins (for wide tables). Kept
    /// in the same comment as the widths.
    public var isFullWidth = false
    /// Whether this is YAML frontmatter shown as a table: one row per field, keys in the first column (no header
    /// row), written back as YAML (see `FrontMatter.updated`).
    public var isFrontMatter = false

    public var columnCount: Int { alignments.count }
    public var rowCount: Int { rows.count }

    public init(alignments: [Alignment], rows: [[String]], widths: [Double]? = nil, isFullWidth: Bool = false) {
        self.alignments = alignments.isEmpty ? [.left] : alignments
        self.rows = rows.isEmpty ? [[]] : rows
        self.widths = widths
        self.isFullWidth = isFullWidth
        normalize()
        normalizeWidths()
    }

    /// An empty table: `columns` columns and `rows` rows, the first of them the header.
    public static func blank(columns: Int, rows: Int, alignment: Alignment = .left) -> TableModel {
        let c = max(1, columns), r = max(1, rows)
        return TableModel(alignments: Array(repeating: alignment, count: c),
                          rows: Array(repeating: Array(repeating: "", count: c), count: r))
    }

    private mutating func normalize() {
        let n = alignments.count
        for i in rows.indices {
            if rows[i].count > n { rows[i] = Array(rows[i][..<n]) }
            while rows[i].count < n { rows[i].append("") }
        }
    }

    // MARK: Editing

    public mutating func insertRow(at index: Int) {
        rows.insert(Array(repeating: "", count: columnCount), at: min(max(index, 0), rows.count))
    }

    /// Removes a row. The header can't be removed (the table would stop being a table): it is emptied instead.
    public mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        if index == 0 || rows.count == 1 {
            if rows.count > 1 { rows.removeFirst() } else { rows[0] = Array(repeating: "", count: columnCount) }
        } else {
            rows.remove(at: index)
        }
    }

    /// A new column gets the width an equal column would have; the others shrink in proportion to make room.
    public mutating func insertColumn(at index: Int, alignment: Alignment? = nil) {
        let i = min(max(index, 0), columnCount)
        let newWidths = widths.map { old -> [Double] in
            let share = 1 / Double(old.count + 1)
            var scaled = old.map { $0 * (1 - share) }
            scaled.insert(share, at: i)
            return scaled
        }
        alignments.insert(alignment ?? alignments[min(i, columnCount - 1)], at: i)
        for r in rows.indices { rows[r].insert("", at: i) }
        widths = newWidths
    }

    /// The other columns share the removed column's width, in proportion to how wide they are.
    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, alignments.indices.contains(index) else { return }
        var newWidths = widths
        newWidths?.remove(at: index)
        alignments.remove(at: index)
        for r in rows.indices { rows[r].remove(at: index) }
        widths = newWidths
    }

    /// Moves a body row so that it ends up at index `to`. The header (row 0) stays where it is, and nothing moves above it.
    public mutating func moveRow(from: Int, to: Int) {
        guard from > 0, rows.indices.contains(from) else { return }
        let to = min(max(to, 1), rowCount - 1)
        guard to != from else { return }
        rows.insert(rows.remove(at: from), at: to)
    }

    /// Moves a column, with its cells, alignment and width, so that it ends up at index `to`.
    public mutating func moveColumn(from: Int, to: Int) {
        guard alignments.indices.contains(from) else { return }
        let to = min(max(to, 0), columnCount - 1)
        guard to != from else { return }
        alignments.insert(alignments.remove(at: from), at: to)
        for r in rows.indices { rows[r].insert(rows[r].remove(at: from), at: to) }
        if var w = widths {
            w.insert(w.remove(at: from), at: to)
            widths = w
        }
    }

    // MARK: Column widths

    /// The smallest share a column can have, so no column disappears.
    public static let minimumWidthShare = 0.02

    /// Makes `widths` fit the columns: one share per column (missing ones get the average of the others, extra ones
    /// are dropped), each at least `minimumWidthShare`, adding up to 1. Equal columns need no widths: `nil`.
    private mutating func normalizeWidths() {
        guard var w = widths else { return }
        let n = columnCount
        w = w.map { $0.isFinite && $0 > 0 ? $0 : .nan }
        let known = w.filter { !$0.isNaN }
        guard !known.isEmpty else { widths = nil; return }
        let average = known.reduce(0, +) / Double(known.count)
        w = w.map { $0.isNaN ? average : $0 }
        if w.count > n { w = Array(w.prefix(n)) }
        while w.count < n { w.append(average) }
        let total = w.reduce(0, +)
        w = w.map { max($0 / total, Self.minimumWidthShare) }
        let clampedTotal = w.reduce(0, +)
        w = w.map { $0 / clampedTotal }
        let equal = 1 / Double(n)
        let result: [Double]? = w.allSatisfy({ abs($0 - equal) < 0.0005 }) ? nil : w
        if result != widths { widths = result } // didSet runs this again; the second time nothing changes
    }

    /// The widths as percentages with at most one decimal, adding up to exactly 100.
    static func percentages(_ widths: [Double]) -> [Double] {
        let tenths = widths.map { $0 * 1000 }
        var rounded = tenths.map { $0.rounded(.down) }
        var missing = Int((1000 - rounded.reduce(0, +)).rounded())
        // Largest remainders first get the leftover tenths.
        for i in tenths.indices.sorted(by: { tenths[$0] - rounded[$0] > tenths[$1] - rounded[$1] }) where missing > 0 {
            rounded[i] += 1
            missing -= 1
        }
        return rounded.map { $0 / 10 }
    }

    /// The comment above the table that keeps what Markdown can't say: `<!-- typtop: widths 25% 50% 25% -->`,
    /// `<!-- typtop: full-width -->`, or both (`<!-- typtop: full-width widths 25% 75% -->`). `nil` when there is
    /// nothing to keep (equal columns, the text's width).
    public var comment: String? {
        var parts: [String] = []
        if isFullWidth { parts.append("full-width") }
        if let widths {
            let values = Self.percentages(widths).map { p in
                p == p.rounded() ? "\(Int(p))%" : String(format: "%.1f%%", p)
            }
            parts.append("widths " + values.joined(separator: " "))
        }
        return parts.isEmpty ? nil : "<!-- typtop: \(parts.joined(separator: " ")) -->"
    }

    /// What a table comment says, as written (the widths not yet fitted to any table). Any numbers after `widths` are
    /// read as proportions, with or without `%`, so `1 2 1` means 25% 50% 25%. `nil` when the line isn't a table
    /// comment.
    public static func options(inComment line: String) -> (widths: [Double]?, isFullWidth: Bool)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("<!--"), trimmed.hasSuffix("-->") else { return nil }
        let body = trimmed.dropFirst(4).dropLast(3).trimmingCharacters(in: .whitespaces).lowercased()
        guard body.hasPrefix("typtop:") else { return nil }
        let words = body.dropFirst("typtop:".count)
            .split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" || $0 == "\t" }).map(String.init)
        var widths: [Double]?
        var isFullWidth = false
        var i = 0
        var understood = false
        while i < words.count {
            switch words[i] {
            case "full-width", "fullwidth", "full":
                isFullWidth = true
                understood = true
                i += 1
            case "widths":
                understood = true
                i += 1
                var numbers: [Double] = []
                while i < words.count, words[i] != "full-width", words[i] != "fullwidth", words[i] != "full" {
                    numbers.append(Double(words[i].replacingOccurrences(of: "%", with: "")) ?? .nan)
                    i += 1
                }
                widths = numbers
            default:
                i += 1
            }
        }
        return understood ? (widths, isFullWidth) : nil
    }

    /// The numbers of a widths comment (see `options(inComment:)`).
    public static func widths(inComment line: String) -> [Double]? {
        guard let options = options(inComment: line) else { return nil }
        return options.widths ?? (options.isFullWidth ? [] : nil)
    }

    // MARK: Writing

    static func escape(_ cell: String) -> String {
        cell.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "\\|")
    }

    /// The table as Markdown, columns padded to line up in the source.
    public func markdown() -> String {
        let escaped = rows.map { $0.map(Self.escape) }
        let widths = (0..<columnCount).map { c in max(3, escaped.map { $0[c].count }.max() ?? 3) }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { i, cell in cell + String(repeating: " ", count: widths[i] - cell.count) }.joined(separator: " | ") + " |"
        }
        let delimiter = "| " + alignments.enumerated().map { i, a in
            let w = widths[i]
            switch a {
            case .left: return ":" + String(repeating: "-", count: w - 1)
            case .center: return ":" + String(repeating: "-", count: w - 2) + ":"
            case .right: return String(repeating: "-", count: w - 1) + ":"
            }
        }.joined(separator: " | ") + " |"
        var lines = [line(escaped[0]), delimiter]
        lines += escaped.dropFirst().map(line)
        if let comment { lines.insert(comment, at: 0) }
        return lines.joined(separator: "\n")
    }

    // MARK: Reading

    /// The cells of one line of a table: the outer pipes are optional, `\|` is a pipe inside a cell.
    static func cells(in line: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var escaped = false
        for ch in line {
            if escaped {
                if ch != "|" { current.append("\\") }
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        parts.append(current)
        let trimmed = parts.map { $0.trimmingCharacters(in: .whitespaces) }
        var result = trimmed
        // Outer pipes leave an empty piece at either end.
        let stripped = line.trimmingCharacters(in: .whitespaces)
        if stripped.hasPrefix("|"), !result.isEmpty { result.removeFirst() }
        if stripped.hasSuffix("|"), !stripped.hasSuffix("\\|"), !result.isEmpty { result.removeLast() }
        return result
    }

    static func alignment(ofDelimiterCell cell: String) -> Alignment? {
        guard !cell.isEmpty else { return nil }
        var body = Substring(cell)
        let left = body.hasPrefix(":")
        if left { body = body.dropFirst() }
        let right = body.hasSuffix(":")
        if right { body = body.dropLast() }
        guard !body.isEmpty, body.allSatisfy({ $0 == "-" }) else { return nil }
        return left && right ? .center : right ? .right : .left
    }

    /// The delimiter row's alignments, or `nil` when the line isn't one.
    static func delimiterAlignments(in line: String) -> [Alignment]? {
        guard line.contains("|") else { return nil }
        let cells = Self.cells(in: line)
        let result = cells.compactMap(alignment(ofDelimiterCell:))
        return result.count == cells.count && !cells.isEmpty ? result : nil
    }

    /// Reads a whole table (header, delimiter, body rows), or `nil` if `text` isn't one.
    public static func parse(_ text: String) -> TableModel? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        var options: (widths: [Double]?, isFullWidth: Bool)?
        if let first = lines.first, let found = Self.options(inComment: first) {
            options = found
            lines.removeFirst()
        }
        guard lines.count >= 2, lines[0].contains("|"), let alignments = delimiterAlignments(in: lines[1]) else { return nil }
        let header = cells(in: lines[0])
        guard header.count == alignments.count else { return nil }
        return TableModel(alignments: alignments, rows: [header] + lines.dropFirst(2).map(cells(in:)),
                          widths: options?.widths, isFullWidth: options?.isFullWidth ?? false)
    }

    /// Every table in `text`: where it is (from the start of its first line to the end of its last, line break
    /// excluded) and what it holds. A table starts at a header line followed by a delimiter row with as many cells,
    /// and runs to the first line without a pipe. A widths comment on the line right above the header belongs to the
    /// table: the range starts with it.
    public static func detect(in text: String) -> [(range: NSRange, model: TableModel)] {
        guard text.utf8.contains(0x7C) else { return [] }
        // The lines are found in the UTF-16 code units, and a line's text is only made when it could be part of a
        // table: splitting a long text into strings on every key press was slow.
        let u = Array(text.utf16)
        let ns = text as NSString
        var lines: [(start: Int, length: Int, hasPipe: Bool, plain: Bool)] = []
        var start = 0
        while true {
            var end = start
            var hasPipe = false
            while end < u.count, u[end] != 0x0A {
                if u[end] == 0x7C { hasPipe = true }
                end += 1
            }
            // Not indented as code (at most 3 spaces) and not in a quote.
            var spaces = 0
            while start + spaces < end, u[start + spaces] == 0x20 { spaces += 1 }
            let plain = spaces <= 3 && !(start + spaces < end && u[start + spaces] == 0x3E)
            lines.append((start, end - start, hasPipe, plain))
            if end >= u.count { break }
            start = end + 1
        }
        func line(_ i: Int) -> String { ns.substring(with: NSRange(location: lines[i].start, length: lines[i].length)) }
        var result: [(NSRange, TableModel)] = []
        var i = 0
        while i + 1 < lines.count {
            guard lines[i].hasPipe, lines[i].plain, lines[i + 1].plain, lines[i + 1].hasPipe,
                  let alignments = delimiterAlignments(in: line(i + 1)),
                  cells(in: line(i)).count == alignments.count else { i += 1; continue }
            var end = i + 1
            while end + 1 < lines.count, lines[end + 1].hasPipe, lines[end + 1].plain { end += 1 }
            let body = ((i + 2)..<(end + 1)).map { cells(in: line($0)) }
            var first = i
            var options: (widths: [Double]?, isFullWidth: Bool)?
            if i > 0, let found = Self.options(inComment: line(i - 1)) { options = found; first = i - 1 }
            let model = TableModel(alignments: alignments, rows: [cells(in: line(i))] + body,
                                   widths: options?.widths, isFullWidth: options?.isFullWidth ?? false)
            result.append((NSRange(location: lines[first].start, length: lines[end].start + lines[end].length - lines[first].start), model))
            i = end + 1
        }
        return result
    }
}

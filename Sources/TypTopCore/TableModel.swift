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

    public var columnCount: Int { alignments.count }
    public var rowCount: Int { rows.count }

    public init(alignments: [Alignment], rows: [[String]]) {
        self.alignments = alignments.isEmpty ? [.left] : alignments
        self.rows = rows.isEmpty ? [[]] : rows
        normalize()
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

    public mutating func insertColumn(at index: Int, alignment: Alignment? = nil) {
        let i = min(max(index, 0), columnCount)
        alignments.insert(alignment ?? alignments[min(i, columnCount - 1)], at: i)
        for r in rows.indices { rows[r].insert("", at: i) }
    }

    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, alignments.indices.contains(index) else { return }
        alignments.remove(at: index)
        for r in rows.indices { rows[r].remove(at: index) }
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
        guard lines.count >= 2, lines[0].contains("|"), let alignments = delimiterAlignments(in: lines[1]) else { return nil }
        let header = cells(in: lines[0])
        guard header.count == alignments.count else { return nil }
        return TableModel(alignments: alignments, rows: [header] + lines.dropFirst(2).map(cells(in:)))
    }

    /// Every table in `text`: where it is (from the start of its first line to the end of its last, line break
    /// excluded) and what it holds. A table starts at a header line followed by a delimiter row with as many cells,
    /// and runs to the first line without a pipe.
    public static func detect(in text: String) -> [(range: NSRange, model: TableModel)] {
        guard text.contains("|") else { return [] }
        var lines: [(text: String, start: Int, length: Int)] = []
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            lines.append((s, offset, s.utf16.count))
            offset += s.utf16.count + 1
        }
        func plainLine(_ s: String) -> Bool {
            let spaces = s.prefix(while: { $0 == " " }).count
            return spaces <= 3 && !s.dropFirst(spaces).hasPrefix(">")
        }
        var result: [(NSRange, TableModel)] = []
        var i = 0
        while i + 1 < lines.count {
            guard lines[i].text.contains("|"), plainLine(lines[i].text), plainLine(lines[i + 1].text),
                  let alignments = delimiterAlignments(in: lines[i + 1].text),
                  cells(in: lines[i].text).count == alignments.count else { i += 1; continue }
            var end = i + 1
            while end + 1 < lines.count, lines[end + 1].text.contains("|"), plainLine(lines[end + 1].text) { end += 1 }
            let body = lines[(i + 2)..<(end + 1)].map { cells(in: $0.text) }
            let model = TableModel(alignments: alignments, rows: [cells(in: lines[i].text)] + body)
            result.append((NSRange(location: lines[i].start, length: lines[end].start + lines[end].length - lines[i].start), model))
            i = end + 1
        }
        return result
    }
}

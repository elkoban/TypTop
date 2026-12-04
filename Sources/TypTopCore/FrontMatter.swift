import Foundation

/// The fields of YAML frontmatter, shown and edited as a two-column table: keys on the left, values on the right.
public enum FrontMatter {
    public struct Field: Equatable, Sendable {
        public var key: String
        public var value: String
        /// The YAML lines the field takes (indexes into the lines between the `---`s), nested lines included.
        public var lines: Range<Int>
        /// Whether the value is a list (`[a, b]` or `- a` lines): shown as its items joined with commas.
        public var isList: Bool
    }

    /// The top-level `key: value` fields of `yaml` (the lines between the `---`s). A list or map under a key (indented
    /// lines, `- a`) becomes its items joined with commas, as does an inline list (`[a, b]`). Quotes around a value go.
    /// shortcut: not a YAML parser (block scalars `|` and nested maps read as plain lines); enough for frontmatter.
    public static func fields(in yaml: String) -> [Field] {
        var fields: [Field] = []
        var nested: [String] = []
        func finishNested() {
            guard !nested.isEmpty, !fields.isEmpty else { nested = []; return }
            let joined = nested.joined(separator: ", ")
            let last = fields.count - 1
            fields[last].value = fields[last].value.isEmpty ? joined : fields[last].value + ", " + joined
            fields[last].isList = true
            nested = []
        }
        for (i, raw) in yaml.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if raw.first == " " || raw.first == "\t" || line.hasPrefix("- ") || line == "-" {
                var item = line
                if item.hasPrefix("-") { item = String(item.dropFirst()).trimmingCharacters(in: .whitespaces) }
                if !item.isEmpty { nested.append(clean(item)) }
                if !fields.isEmpty { fields[fields.count - 1].lines = fields[fields.count - 1].lines.lowerBound..<(i + 1) }
                continue
            }
            finishNested()
            guard let colon = line.firstIndex(of: ":") else { continue }
            let rawValue = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            fields.append(Field(key: clean(String(line[..<colon])), value: clean(rawValue), lines: i..<(i + 1),
                                isList: rawValue.hasPrefix("[") && rawValue.hasSuffix("]")))
        }
        finishNested()
        return fields
    }

    /// A value without its quotes, an inline list as its items joined with commas.
    private static func clean(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespaces)
        if v.count >= 2, let first = v.first, let last = v.last, (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            v = String(v.dropFirst().dropLast())
        } else if v.hasPrefix("["), v.hasSuffix("]") {
            v = v.dropFirst().dropLast().split(separator: ",").map { clean(String($0)) }.joined(separator: ", ")
        }
        return v
    }

    /// The fields as a table: one row per field, the key in the first column and the value in the second. `nil`
    /// without any field.
    public static func table(in yaml: String) -> TableModel? {
        let fields = fields(in: yaml)
        guard !fields.isEmpty else { return nil }
        var model = TableModel(alignments: [.left, .left], rows: fields.map { [$0.key, $0.value] }, widths: [0.3, 0.7])
        model.isFrontMatter = true
        return model
    }

    /// The frontmatter `block` (its `---` lines included) with its fields made to match `rows` (key, value). A field
    /// whose key and value didn't change keeps its lines exactly; a changed one is written as `key: value` (a list as
    /// `[a, b]`); a new row is added after the last field; a field without a row goes.
    public static func updated(_ block: String, rows: [[String]]) -> String {
        var lines = block.components(separatedBy: "\n")
        guard lines.count >= 2 else { return block }
        let opening = lines.removeFirst(), closing = lines.removeLast()
        let fields = fields(in: lines.joined(separator: "\n"))
        // Each row's field: the one with its key, else the one in its place (its key was edited).
        var fieldOfRow: [Int?] = Array(repeating: nil, count: rows.count)
        var used = Set<Int>()
        for (r, row) in rows.enumerated() {
            if let f = fields.indices.first(where: { !used.contains($0) && fields[$0].key == row.first }) { fieldOfRow[r] = f; used.insert(f) }
        }
        for r in rows.indices where fieldOfRow[r] == nil && r < fields.count && !used.contains(r) { fieldOfRow[r] = r; used.insert(r) }
        var output: [String] = []
        var written = Set<Int>()
        var i = 0
        while i < lines.count {
            guard let f = fields.firstIndex(where: { $0.lines.lowerBound == i }) else { output.append(lines[i]); i += 1; continue }
            let field = fields[f]
            if let r = fieldOfRow.firstIndex(of: f) {
                written.insert(r)
                let row = rows[r]
                if row.first == field.key && row.last == field.value {
                    output += lines[field.lines]
                } else {
                    output.append(line(key: row.first ?? "", value: row.last ?? "", isList: field.isList))
                }
            }
            i = field.lines.upperBound
        }
        // New rows go after the last field (before any blank or comment lines that end the YAML).
        var insertAt = output.count
        while insertAt > 0, output[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty || output[insertAt - 1].hasPrefix("#") { insertAt -= 1 }
        let added = rows.indices.filter { !written.contains($0) }.map { line(key: rows[$0].first ?? "", value: rows[$0].last ?? "", isList: false) }
        output.insert(contentsOf: added, at: insertAt)
        return ([opening] + output + [closing]).joined(separator: "\n")
    }

    /// One field as a YAML line. A value YAML would read as something else is quoted.
    static func line(key: String, value: String, isList: Bool) -> String {
        guard !value.isEmpty else { return "\(key):" }
        if isList {
            return "\(key): [" + value.split(separator: ",").map { quoted(String($0).trimmingCharacters(in: .whitespaces)) }.joined(separator: ", ") + "]"
        }
        return "\(key): \(quoted(value))"
    }

    private static func quoted(_ value: String) -> String {
        let special = value.contains(": ") || value.contains(" #") || value.hasSuffix(":") || value != value.trimmingCharacters(in: .whitespaces)
            || "[]{}&*!|>'\"%@`,#".contains(value.first ?? " ") || value.hasPrefix("- ")
        guard special else { return value }
        return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

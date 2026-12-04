import Foundation

/// Footnote notes (`[^label]: …`) gathered at the end of the document.
public enum Footnotes {
    /// `text` with every footnote's note taken from where it is and put at the end, in the order the text first
    /// mentions them (notes nothing mentions last). `nil` when that changes nothing.
    public static func movedToEnd(in text: String) -> String? {
        guard let edits = moveEdits(in: text) else { return nil }
        let result = NSMutableString(string: text)
        for edit in edits { result.replaceCharacters(in: edit.range, with: edit.replacement) }
        return result as String
    }

    /// The edits that do `movedToEnd`, last first (so each range is still right when it is applied): each note cut
    /// from where it is, and the end of the text replaced by the notes. Text between stays as it is (and the cursor
    /// in it). `nil` when that changes nothing.
    ///
    /// A note is its `[^label]:` line, the lines right after it, and indented paragraphs after a blank line.
    /// shortcut: any non-blank line after a note continues it (a heading right under a note is taken along).
    public static func moveEdits(in text: String) -> [(range: NSRange, replacement: String)]? {
        let spans = MarkdownSpanParser.spans(in: text)
        let ns = text as NSString
        let lines = text.components(separatedBy: "\n")
        var starts: [Int] = []
        var position = 0
        for line in lines { starts.append(position); position += (line as NSString).length + 1 }
        func lineIndex(_ location: Int) -> Int { starts.lastIndex { $0 <= location } ?? 0 }

        var firstMention: [String: Int] = [:]
        var definitions: [(label: String, line: Int)] = []
        for span in spans {
            switch span.kind {
            case .footnoteReference(let label): if firstMention[label] == nil { firstMention[label] = span.range.location }
            case .footnoteDefinition(let label): definitions.append((label, lineIndex(span.range.location)))
            default: break
            }
        }
        guard !definitions.isEmpty else { return nil }

        let definitionLines = Set(definitions.map(\.line))
        func isBlank(_ i: Int) -> Bool { lines[i].trimmingCharacters(in: .whitespaces).isEmpty }
        func isIndented(_ i: Int) -> Bool { lines[i].hasPrefix("    ") || lines[i].hasPrefix("\t") }
        var notes: [(order: Int, index: Int, lines: ArraySlice<String>)] = []
        var removed = IndexSet()
        for (index, definition) in definitions.enumerated() {
            var end = definition.line + 1
            while end < lines.count, !definitionLines.contains(end) {
                if !isBlank(end) { end += 1; continue }
                // After a blank line the note goes on only with an indented paragraph.
                var next = end
                while next < lines.count, isBlank(next) { next += 1 }
                guard next < lines.count, isIndented(next), !definitionLines.contains(next) else { break }
                end = next + 1
            }
            removed.insert(integersIn: definition.line..<end)
            // The blank line that set the note apart goes with it.
            if definition.line == 0 || isBlank(definition.line - 1), end < lines.count, isBlank(end) { removed.insert(end) }
            notes.append((firstMention[definition.label] ?? Int.max, index, lines[definition.line..<end]))
        }

        // The end of the text from the last line that stays (and isn't blank) is replaced by the notes.
        let section = notes.sorted { ($0.order, $0.index) < ($1.order, $1.index) }.flatMap(\.lines).joined(separator: "\n")
            + (text.hasSuffix("\n") ? "\n" : "")
        let lastKept = lines.indices.last { !removed.contains($0) && !isBlank($0) }
        let tailStart = lastKept.map { starts[$0] + (lines[$0] as NSString).length } ?? 0
        var edits = [(range: NSRange(location: tailStart, length: ns.length - tailStart), replacement: (lastKept == nil ? "" : "\n\n") + section)]
        // Each run of note lines before that: cut, line breaks included.
        for run in removed.rangeView.reversed() where starts[run.lowerBound] < tailStart {
            edits.append((NSRange(location: starts[run.lowerBound], length: starts[run.upperBound] - starts[run.lowerBound]), ""))
        }
        let result = NSMutableString(string: text)
        for edit in edits { result.replaceCharacters(in: edit.range, with: edit.replacement) }
        return result as String == text ? nil : edits
    }
}

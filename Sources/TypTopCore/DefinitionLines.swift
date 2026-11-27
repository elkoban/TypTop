import Foundation

/// Definition lists: a term on a line, then one or more lines that start with `:`.
///
///     Term
///     : What it means
///
/// The parser knows nothing of them, so they are found line by line.
enum DefinitionLines {
    struct Found {
        /// The whole line, line break excluded.
        var line: NSRange
        /// The `:` and the spaces after it.
        var prefix: NSRange
    }

    private static let definition = try! NSRegularExpression(pattern: #"^( {0,3}:[ \t]+)(?:\S|$)"#)

    /// The definition lines of `text`: a line starting with `:` and a space, right below a line of text (the term) or
    /// another definition.
    static func detect(in text: String) -> [Found] {
        guard text.contains(":") else { return [] }
        var result: [Found] = []
        var previous: (text: String, isDefinition: Bool)?
        var offset = 0
        for lineText in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(lineText)
            let length = line.utf16.count
            defer { offset += length + 1 }
            let match = definition.firstMatch(in: line, range: NSRange(location: 0, length: length))
            if let match, let p = previous, p.isDefinition || isTerm(p.text) {
                result.append(Found(line: NSRange(location: offset, length: length),
                                    prefix: NSRange(location: offset, length: match.range(at: 1).length)))
                previous = (line, true)
            } else {
                previous = (line, false)
            }
        }
        return result
    }

    /// A line that can be the term of a definition: some text that isn't another kind of block.
    private static func isTerm(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        return !["#", ">", "|", "`", "~", "-", "*", "+", "<"].contains(trimmed.first!)
    }
}

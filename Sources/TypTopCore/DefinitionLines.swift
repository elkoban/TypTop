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
        guard text.utf8.contains(0x3A) else { return [] }
        // Lines are found in the UTF-16 code units; only a line that starts with `:` (after at most 3 spaces) is read
        // as text and matched. Splitting a long text into strings on every key press was slow.
        let u = Array(text.utf16)
        let ns = text as NSString
        var result: [Found] = []
        var previous: (range: NSRange, isDefinition: Bool)?
        var start = 0
        while true {
            var end = start
            while end < u.count, u[end] != 0x0A { end += 1 }
            let range = NSRange(location: start, length: end - start)
            var spaces = 0
            while spaces <= 3, start + spaces < end, u[start + spaces] == 0x20 { spaces += 1 }
            var isDefinition = false
            if spaces <= 3, start + spaces < end, u[start + spaces] == 0x3A, let p = previous {
                let line = ns.substring(with: range)
                if let match = definition.firstMatch(in: line, range: NSRange(location: 0, length: range.length)),
                   p.isDefinition || isTerm(ns.substring(with: p.range)) {
                    result.append(Found(line: range, prefix: NSRange(location: start, length: match.range(at: 1).length)))
                    isDefinition = true
                }
            }
            previous = (range, isDefinition)
            if end >= u.count { break }
            start = end + 1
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

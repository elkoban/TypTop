import Foundation

/// An SVG pasted into the text: `<svg …>` at the start of a line, through the line that holds its closing `</svg>`.
/// (Markdown has no syntax for it, and an SVG can have blank lines inside, which would cut it short as an HTML block.)
enum SVGBlock {
    struct Found {
        /// From the start of the first line to the end of the last, line break excluded.
        var range: NSRange
        /// Indexes of the lines it covers.
        var lines: ClosedRange<Int>
    }

    static func detect(in text: String) -> [Found] {
        guard text.range(of: "<svg", options: .caseInsensitive) != nil else { return [] }
        var lines: [(text: String, start: Int)] = []
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append((String(line), offset))
            offset += line.utf16.count + 1
        }
        func count(_ needle: String, in line: String) -> Int {
            var n = 0
            var range = line.startIndex..<line.endIndex
            while let found = line.range(of: needle, options: .caseInsensitive, range: range) { n += 1; range = found.upperBound..<line.endIndex }
            return n
        }
        func opensSVG(_ line: String) -> Bool {
            let trimmed = line.drop(while: { $0 == " " })
            guard line.count - trimmed.count <= 3, trimmed.lowercased().hasPrefix("<svg") else { return false }
            let after = trimmed.dropFirst(4).first
            return after == nil || after == " " || after == ">" || after == "\t" || after == "/" || after == "\r"
        }
        var result: [Found] = []
        var i = 0
        while i < lines.count {
            guard opensSVG(lines[i].text) else { i += 1; continue }
            var depth = 0
            var j = i
            var end: Int?
            while j < lines.count {
                depth += count("<svg", in: lines[j].text) - count("</svg>", in: lines[j].text)
                if depth <= 0 { end = j; break }
                j += 1
            }
            // Closed on a line that has nothing after the `</svg>`.
            if let end, let close = lines[end].text.range(of: "</svg>", options: [.caseInsensitive, .backwards]),
               lines[end].text[close.upperBound...].allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\r" }) {
                let last = lines[end]
                result.append(Found(range: NSRange(location: lines[i].start, length: last.start + last.text.utf16.count - lines[i].start), lines: i...end))
                i = end + 1
            } else {
                i += 1
            }
        }
        return result
    }
}

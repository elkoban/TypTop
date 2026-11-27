import Foundation

/// A toggle written as HTML: `<details>`, a `<summary>` line, a body, and `</details>`, each tag on a line of its own.
/// The editor shows the summary with a chevron and shows or hides the body; `open` in the first tag says which.
public struct DetailsInfo: Equatable, Sendable {
    public var isOpen: Bool
    /// The `<details>` line, line break excluded.
    public var openingLine: NSRange
    /// From the start of the summary line through `<summary>`.
    public var openTag: NSRange
    /// What is between `<summary>` and `</summary>`.
    public var summaryText: NSRange
    /// From `</summary>` to the end of the summary line.
    public var closeTag: NSRange
    /// The lines between the summary and `</details>`: from the start of the line after the summary to the start of the
    /// closing line (empty when there are none).
    public var body: NSRange
    /// The `</details>` line, line break excluded.
    public var closingLine: NSRange

    public var summaryLine: NSRange { NSRange(location: openTag.location, length: NSMaxRange(closeTag) - openTag.location) }
    public var bodyStart: Int { body.location }
    /// The toggle from the start of its first line to the end of its last (line break excluded).
    public var whole: NSRange { NSRange(location: openingLine.location, length: NSMaxRange(closingLine) - openingLine.location) }

    /// The span's markers, in the order `init(markers:)` reads them.
    var markers: [NSRange] { [openingLine, openTag, summaryText, closeTag, body, closingLine] }

    init(isOpen: Bool, markers m: [NSRange]) {
        self.isOpen = isOpen
        openingLine = m[0]; openTag = m[1]; summaryText = m[2]; closeTag = m[3]; body = m[4]; closingLine = m[5]
    }

    public init?(span: MarkdownSpan) {
        guard case .details(let open) = span.kind, span.markers.count == 6 else { return nil }
        self.init(isOpen: open, markers: span.markers)
    }
}

enum DetailsBlock {
    struct Found {
        var info: DetailsInfo
        /// Indexes of the opening, summary and closing lines.
        var lines: [Int]
    }

    private static let opening = try! NSRegularExpression(pattern: #"^ {0,3}<details(\s+open(\s*=\s*("[^"]*"|'[^']*'|[^\s>]*))?)?\s*>\s*$"#, options: [.caseInsensitive])
    private static let summary = try! NSRegularExpression(pattern: #"^( {0,3}<summary>)(.*)(</summary>\s*)$"#, options: [.caseInsensitive])
    private static let closing = try! NSRegularExpression(pattern: #"^ {0,3}</details>\s*$"#, options: [.caseInsensitive])

    /// The toggles in `text`: an opening line, a summary line right after it, and a closing line (nested ones included).
    /// A `<details>` that is never closed, or has no summary line, is plain text.
    static func detect(in text: String) -> [Found] {
        guard text.lowercased().contains("<details") else { return [] }
        var lines: [(text: String, start: Int)] = []
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append((String(line), offset))
            offset += line.utf16.count + 1
        }
        func full(_ s: String) -> NSRange { NSRange(location: 0, length: s.utf16.count) }
        func matches(_ regex: NSRegularExpression, _ s: String) -> NSTextCheckingResult? { regex.firstMatch(in: s, range: full(s)) }
        var stack: [Int] = []
        var result: [Found] = []
        for (i, line) in lines.enumerated() {
            if matches(opening, line.text) != nil {
                stack.append(i)
            } else if matches(closing, line.text) != nil, let o = stack.popLast() {
                guard o + 1 < i, let m = matches(summary, lines[o + 1].text) else { continue }
                let head = matches(opening, lines[o].text)!
                let isOpen = head.range(at: 1).location != NSNotFound
                let s = lines[o + 1]
                func line(_ i: Int) -> NSRange { NSRange(location: lines[i].start, length: lines[i].text.utf16.count) }
                let openTag = NSRange(location: s.start, length: m.range(at: 1).length)
                let text = NSRange(location: s.start + m.range(at: 2).location, length: m.range(at: 2).length)
                let closeTag = NSRange(location: NSMaxRange(text), length: s.start + s.text.utf16.count - NSMaxRange(text))
                let bodyStart = line(o + 1).location + line(o + 1).length + 1
                let body = NSRange(location: bodyStart, length: max(0, lines[i].start - bodyStart))
                result.append(Found(info: DetailsInfo(isOpen: isOpen, markers: [line(o), openTag, text, closeTag, body, line(i)]), lines: [o, o + 1, i]))
            }
        }
        return result.sorted { $0.info.openingLine.location < $1.info.openingLine.location }
    }
}

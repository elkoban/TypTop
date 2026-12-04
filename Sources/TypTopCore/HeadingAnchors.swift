import Foundation

/// The anchors of a document's headings, made the way GitHub makes them, so `[About](#-about)` finds the heading
/// `## ℹ️ About` here just as it does on GitHub.
///
/// GitHub's rule: take the heading's text (without its syntax), make it lower case, drop everything that isn't a
/// letter, mark, digit, `_`, `-` or space (emoji and punctuation go), and turn each space into `-`. A second heading with
/// the same anchor gets `-1`, the third `-2`, and so on.
public enum HeadingAnchors {
    public struct Anchor: Equatable, Sendable {
        public var slug: String
        /// Where the heading starts in the text.
        public var location: Int
    }

    public static func slug(_ text: String) -> String {
        var result = ""
        for scalar in text.lowercased().unicodeScalars {
            let p = scalar.properties
            if scalar == " " {
                result.append("-")
            } else if p.isEmoji && !scalar.isASCII {
                continue // emoji go, even the few that count as letters (ℹ️)
            } else if scalar == "-" || scalar == "_" || p.isAlphabetic || p.numericType != nil
                        || p.generalCategory == .nonspacingMark || p.generalCategory == .spacingMark || p.generalCategory == .enclosingMark {
                // Emoji presentation characters are not letters; variation selectors (marks) only matter after a letter.
                if p.generalCategory == .nonspacingMark, scalar.value >= 0xFE00, scalar.value <= 0xFE0F { continue }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Every heading's anchor, in order.
    public static func anchors(in text: String) -> [Anchor] {
        let spans = MarkdownSpanParser.spans(in: text)
        let ns = text as NSString
        var seen: [String: Int] = [:]
        var result: [Anchor] = []
        for span in spans {
            guard case .heading = span.kind else { continue }
            let base = slug(headingText(span, in: ns, spans: spans))
            let count = seen[base, default: 0]
            seen[base] = count + 1
            result.append(Anchor(slug: count == 0 ? base : "\(base)-\(count)", location: span.range.location))
        }
        return result
    }

    public struct Heading: Equatable, Sendable {
        /// The heading as it reads (without its syntax).
        public var text: String
        public var level: Int
        public var slug: String
    }

    /// Every heading, in order, with what it reads and its anchor (for picking one to link to).
    public static func headings(in text: String) -> [Heading] {
        let spans = MarkdownSpanParser.spans(in: text)
        let ns = text as NSString
        var seen: [String: Int] = [:]
        var result: [Heading] = []
        for span in spans {
            guard case .heading(let level) = span.kind else { continue }
            let title = headingText(span, in: ns, spans: spans)
            let base = slug(title)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            result.append(Heading(text: title, level: level, slug: count == 0 ? base : "\(base)-\(count)"))
        }
        return result
    }

    /// Where the heading that `fragment` (the part after `#`, percent-encoded or not) points to starts.
    public static func location(of fragment: String, in text: String) -> Int? {
        var wanted = fragment.hasPrefix("#") ? String(fragment.dropFirst()) : fragment
        wanted = (wanted.removingPercentEncoding ?? wanted).lowercased()
        guard !wanted.isEmpty else { return nil }
        let all = anchors(in: text)
        if let heading = all.first(where: { $0.slug == wanted }) { return heading.location }
        // An anchor set by hand: `<a name="top"></a>` or `id="top"` on any tag.
        if let html = htmlAnchors(in: text).first(where: { $0.slug.lowercased() == wanted }) { return html.location }
        return all.first { $0.slug == slug(wanted) }?.location
    }

    private static let htmlAnchorPattern = try! NSRegularExpression(
        pattern: #"<[A-Za-z][A-Za-z0-9]*\b[^>]*?\s(?:name|id)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, options: [.caseInsensitive])

    /// Anchors set in HTML (`<a name="top">`, `<div id="setup">`), not counting any inside code. Each one's location is
    /// the start of its line.
    public static func htmlAnchors(in text: String) -> [Anchor] {
        guard text.contains("name") || text.contains("id") else { return [] }
        let ns = text as NSString
        let code = MarkdownSpanParser.spans(in: text).filter { span in
            switch span.kind { case .inlineCode, .codeBlock: true; default: false }
        }.map(\.range)
        return htmlAnchorPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard !code.contains(where: { NSLocationInRange(m.range.location, $0) }),
                  let value = [1, 2, 3].lazy.map({ m.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { return nil }
            return Anchor(slug: ns.substring(with: value), location: ns.lineRange(for: NSRange(location: m.range.location, length: 0)).location)
        }
    }

    /// The text a heading shows: its first line without the `#`s (opening and closing), without the syntax of the
    /// formatting inside it, and with a link's text but not its address.
    static func headingText(_ heading: MarkdownSpan, in text: NSString, spans: [MarkdownSpan]) -> String {
        let line = text.lineRange(for: NSRange(location: heading.range.location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        var start = line.location
        while start < end, text.character(at: start) == 0x20 { start += 1 }
        if start < end, text.character(at: start) == 0x23 { // ATX: `## Title ##`
            while start < end, text.character(at: start) == 0x23 { start += 1 }
            var closing = end
            while closing > start, text.character(at: closing - 1) == 0x20 { closing -= 1 }
            var hashes = closing
            while hashes > start, text.character(at: hashes - 1) == 0x23 { hashes -= 1 }
            if hashes < closing, hashes == start || text.character(at: hashes - 1) == 0x20 { end = hashes }
        }
        let content = NSRange(location: start, length: max(end - start, 0))
        var hidden = IndexSet()
        for span in spans where NSIntersectionRange(span.range, content).length > 0 {
            switch span.kind {
            case .strong, .emphasis, .strikethrough, .inlineCode, .keyboard, .subscript, .superscript, .link, .image:
                for m in span.markers { hidden.insert(integersIn: m.location..<NSMaxRange(m)) }
            default: break
            }
        }
        var units: [unichar] = []
        for i in content.location..<NSMaxRange(content) where !hidden.contains(i) { units.append(text.character(at: i)) }
        return String(utf16CodeUnits: units, count: units.count).trimmingCharacters(in: .whitespaces)
    }
}

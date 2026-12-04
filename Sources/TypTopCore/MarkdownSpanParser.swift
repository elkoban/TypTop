import Foundation
import Markdown

/// Parses Markdown source into `MarkdownSpan`s using swift-markdown (cmark-gfm), so the
/// live editor follows the same CommonMark + GFM rules as the preview.
public enum MarkdownSpanParser {
    /// Whether TypTop's own syntax is read: `==highlight==` and `~underline~` (not part of CommonMark or GFM, where
    /// `~text~` is strikethrough). Set by the app from its settings; off by default.
    nonisolated(unsafe) public static var customSyntax = false
    // (With it on, `~text~` is subscript and `^text^` superscript, as in Pandoc; `==text==` a highlight.)

    public static func spans(in text: String) -> [MarkdownSpan] {
        // YAML frontmatter (`---` lines around it, at the very top) is not Markdown: its `---` would read as a rule or
        // a setext heading. It is a YAML code block, and the rest is parsed on its own.
        guard let front = frontMatter(in: text) else { return bodySpans(in: text) }
        let ns = text as NSString
        let rest = ns.substring(from: front.body)
        let block = MarkdownSpan(kind: .codeBlock(language: "yaml"), range: NSRange(location: 0, length: NSMaxRange(front.closing)),
                                 markers: [front.opening, front.closing], hidesMarkers: false)
        return [block] + bodySpans(in: rest).map { $0.shifted(by: front.body) }
    }

    /// The frontmatter at the top of `text`: its opening `---` line, its closing `---` (or `...`) line, both without
    /// their line breaks, and where the text after it starts.
    static func frontMatter(in text: String) -> (opening: NSRange, closing: NSRange, body: Int)? {
        guard text.hasPrefix("---") else { return nil }
        let ns = text as NSString
        func content(_ line: NSRange) -> NSRange {
            var r = line
            while r.length > 0, [0x0A, 0x0D].contains(ns.character(at: NSMaxRange(r) - 1)) { r.length -= 1 }
            return r
        }
        func trimmed(_ r: NSRange) -> String { ns.substring(with: r).trimmingCharacters(in: .whitespaces) }
        let first = ns.lineRange(for: NSRange(location: 0, length: 0))
        let opening = content(first)
        guard trimmed(opening) == "---", NSMaxRange(first) > opening.length else { return nil }
        var position = NSMaxRange(first)
        while position < ns.length {
            let line = ns.lineRange(for: NSRange(location: position, length: 0))
            let closing = content(line)
            if ["---", "..."].contains(trimmed(closing)) {
                return (NSRange(location: 0, length: opening.length), closing, NSMaxRange(line))
            }
            position = NSMaxRange(line)
        }
        return nil
    }

    private static func bodySpans(in text: String) -> [MarkdownSpan] {
        // CommonMark would take `> 1c` right after `> > 4` as more of that deeper quote's paragraph. Here a line
        // with fewer `>` than the one above goes back out to that level, so the text is parsed in pieces that
        // start at such lines.
        let cuts = quoteLevelCuts(in: text)
        guard !cuts.isEmpty else { return parseSpans(in: text) }
        let utf16 = Array(text.utf16)
        var result: [MarkdownSpan] = []
        var start = 0
        for cut in cuts + [utf16.count] {
            let piece = String(decoding: utf16[start..<cut], as: UTF16.self)
            for var span in parseSpans(in: piece) {
                span.range.location += start
                span.markers = span.markers.map { NSRange(location: $0.location + start, length: $0.length) }
                switch span.kind {
                case .orderedMarker(let list): span.kind = .orderedMarker(list: list + start)
                default: break
                }
                result.append(span)
            }
            start = cut
        }
        return result
    }

    /// UTF-16 offsets of the lines that sit at a shallower quote level than the line above them (and are still in a quote).
    static func quoteLevelCuts(in text: String) -> [Int] {
        guard text.utf8.contains(0x3E) else { return [] }
        // Read straight from the UTF-16 code units: splitting a long text into strings line by line was a good part
        // of the time each key press took.
        let u = Array(text.utf16)
        var cuts: [Int] = []
        var previous = 0
        var lineStart = 0
        while lineStart <= u.count {
            var depth = 0
            var i = lineStart
            while true {
                var j = i
                while j < u.count, u[j] == 0x20 { j += 1 }
                guard j < u.count, u[j] == 0x3E else { break }
                depth += 1
                i = j + 1
                if i < u.count, u[i] == 0x20 { i += 1 }
            }
            if depth >= 1, depth < previous { cuts.append(lineStart) }
            previous = depth
            var end = i
            while end < u.count, u[end] != 0x0A { end += 1 }
            lineStart = end + 1
        }
        return cuts
    }

    private static let keyboardPattern = try! NSRegularExpression(pattern: #"<(kbd|sub|sup|ins|u)>([^<>\n]+?)</\1>"#, options: [.caseInsensitive])

    /// `<kbd>…</kbd>`, `<sub>…</sub>`, `<sup>…</sup>`, and `<ins>…</ins>` or `<u>…</u>` (underline) on one line, with text
    /// between the tags (no other tags), and not inside code.
    static func keyboardSpans(in text: NSString, excluding spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard ["<kbd>", "<sub>", "<sup>", "<ins>", "<u>"].contains(where: { text.range(of: $0, options: .caseInsensitive).location != NSNotFound }) else { return [] }
        let code = spans.filter { span in
            switch span.kind { case .inlineCode, .codeBlock: true; default: false }
        }.map(\.range)
        return keyboardPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let r = match.range
            guard !code.contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return nil }
            let tag = match.range(at: 1).length
            let open = NSRange(location: r.location, length: tag + 2)
            let close = NSRange(location: NSMaxRange(r) - tag - 3, length: tag + 3)
            let kind: MarkdownSpan.Kind = switch text.substring(with: match.range(at: 1)).lowercased() {
            case "sub": .subscript
            case "sup": .superscript
            case "ins", "u": .underline
            default: .keyboard
            }
            return MarkdownSpan(kind: kind, range: r, markers: [open, close], hidesMarkers: true)
        }
    }

    private static let superscriptPattern = try! NSRegularExpression(pattern: #"(?<![\^\\])\^[^\s^\\]+\^"#)

    /// `^text^` (Pandoc's superscript, `x^2^`): no spaces inside, on one line, not inside code or an HTML block.
    static func superscriptSpans(in text: NSString, excluding spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard text.range(of: "^").location != NSNotFound else { return [] }
        let excluded = spans.filter { span in
            switch span.kind { case .inlineCode, .codeBlock, .htmlBlock, .link, .image: true; default: false }
        }.map(\.range)
        return superscriptPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let r = match.range
            guard !excluded.contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return nil }
            return MarkdownSpan(kind: .superscript, range: r, markers: [NSRange(location: r.location, length: 1),
                                                                        NSRange(location: NSMaxRange(r) - 1, length: 1)],
                                hidesMarkers: true)
        }
    }

    private static let highlightPattern = try! NSRegularExpression(pattern: #"(?<![=\\])==(?=[^\s=])[^\n]*?[^\s=\\]==(?!=)"#)

    /// `==text==` on one line (text right inside the `==`, no `===`), not inside code or an HTML block.
    static func highlightSpans(in text: NSString, excluding spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard text.range(of: "==").location != NSNotFound else { return [] }
        let excluded = spans.filter { span in
            switch span.kind { case .inlineCode, .codeBlock, .htmlBlock: true; default: false }
        }.map(\.range)
        return highlightPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let r = match.range
            guard r.length > 4, !excluded.contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return nil }
            return MarkdownSpan(kind: .highlight, range: r, markers: [NSRange(location: r.location, length: 2),
                                                                      NSRange(location: NSMaxRange(r) - 2, length: 2)],
                                hidesMarkers: true)
        }
    }

    private static let calloutPattern = try! NSRegularExpression(
        pattern: #"^[ \t]{0,3}>[ \t]?(\[!(note|tip|important|warning|caution)\])[ \t]*$"#, options: [.caseInsensitive])

    /// GitHub's callouts: a quote whose first line is `> [!NOTE]` (or TIP, IMPORTANT, WARNING, CAUTION) and nothing else.
    static func calloutSpans(in text: NSString, quotes spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard text.range(of: "[!").location != NSNotFound else { return [] }
        return spans.compactMap { span in
            guard span.kind == .blockQuote else { return nil }
            let line = text.lineRange(for: NSRange(location: span.range.location, length: 0))
            guard let m = calloutPattern.firstMatch(in: text as String, range: line) else { return nil }
            return MarkdownSpan(kind: .callout(type: text.substring(with: m.range(at: 2)).lowercased()), range: m.range(at: 1),
                                markers: [m.range(at: 1)], hidesMarkers: true)
        }
    }

    private static let anchorPattern = try! NSRegularExpression(
        pattern: #"(<a\s[^<>\n]*?\b(?:name|id)\s*=[^<>\n]*>)[ \t]*(</a>)"#, options: [.caseInsensitive])

    /// Empty `<a name="…"></a>` / `<a id="…"></a>` inside text, not inside code or a block of HTML (which shows its
    /// HTML its own way).
    static func anchorSpans(in text: NSString, excluding spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard text.range(of: "<a", options: .caseInsensitive).location != NSNotFound else { return [] }
        let skip = spans.filter { span in
            switch span.kind { case .inlineCode, .codeBlock, .htmlBlock: true; default: false }
        }.map(\.range)
        return anchorPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).compactMap { m in
            guard !skip.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else { return nil }
            return MarkdownSpan(kind: .anchor, range: m.range, markers: [m.range(at: 1), m.range(at: 2)], hidesMarkers: true)
        }
    }

    private static let footnoteDefinitionPattern = try! NSRegularExpression(pattern: #"(?m)^ {0,3}(\[\^)([^\]\s]+)(\]:[ \t]?)"#)
    private static let footnoteReferencePattern = try! NSRegularExpression(pattern: #"(?<!\\)(\[\^)([^\]\s]+)(\])"#)

    /// Footnotes as GitHub reads them: `[^label]` where a line starts with `[^label]: ` (its note), anywhere in the
    /// document. Not inside code or HTML.
    static func footnoteSpans(in text: NSString, excluding spans: [MarkdownSpan]) -> [MarkdownSpan] {
        guard text.range(of: "[^").location != NSNotFound else { return [] }
        let skip = spans.filter { span in
            switch span.kind { case .inlineCode, .codeBlock, .htmlBlock: true; default: false }
        }.map(\.range)
        func skipped(_ r: NSRange) -> Bool { skip.contains { NSIntersectionRange($0, r).length > 0 } }
        let all = NSRange(location: 0, length: text.length)
        var result: [MarkdownSpan] = []
        var labels = Set<String>()
        var definitionStarts = Set<Int>()
        for m in footnoteDefinitionPattern.matches(in: text as String, range: all) where !skipped(m.range) {
            let label = text.substring(with: m.range(at: 2))
            labels.insert(label)
            definitionStarts.insert(m.range(at: 1).location)
            let range = NSRange(location: m.range(at: 1).location, length: NSMaxRange(m.range) - m.range(at: 1).location)
            result.append(MarkdownSpan(kind: .footnoteDefinition(label: label), range: range, markers: [m.range(at: 1), m.range(at: 3)], hidesMarkers: true))
        }
        guard !labels.isEmpty else { return [] }
        for m in footnoteReferencePattern.matches(in: text as String, range: all)
        where !definitionStarts.contains(m.range.location) && !skipped(m.range) {
            let label = text.substring(with: m.range(at: 2))
            guard labels.contains(label) else { continue }
            result.append(MarkdownSpan(kind: .footnoteReference(label: label), range: m.range, markers: [m.range(at: 1), m.range(at: 3)], hidesMarkers: true))
        }
        return result
    }

    private static func parseSpans(in text: String) -> [MarkdownSpan] {
        // A toggle's tag lines are not Markdown (read as HTML they would swallow the lines after them), so the parser
        // gets them as blank lines of the same length; the toggle itself is read from the real text.
        let detected = DetailsBlock.detect(in: text)
        let svgs = SVGBlock.detect(in: text)
        var source = text
        if !detected.isEmpty || !svgs.isEmpty {
            let blank = Set(detected.flatMap(\.lines) + svgs.flatMap { Array($0.lines) })
            source = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { i, line in
                blank.contains(i) ? String(repeating: " ", count: line.utf8.count) : String(line)
            }.joined(separator: "\n")
        }
        source.makeContiguousUTF8()
        // The parser gets the text with spaces before a closing `*` loosened (same length, same positions);
        // everything else, the positions included, is read from the real text.
        let document = Document(parsing: relaxingClosingDelimiters(in: source), options: [])
        var map = SourceMap(text)
        var lazy = LazyLineFinder(map: map)
        lazy.visit(document)
        map.lazyShifts = lazy.shifts
        var walker = SpanWalker(map: map) // (the real text: the parse copy blanks toggle lines by bytes, which is not the same length in UTF-16)
        walker.visit(document)
        // Bold, italic, strikethrough and inline code stay on one line: if the closing syntax is on another line
        // than the opening, it isn't formatting.
        let ns = text as NSString
        var found = walker.spans
        var keys = keyboardSpans(in: ns, excluding: found) + anchorSpans(in: ns, excluding: found) + calloutSpans(in: ns, quotes: found)
        if customSyntax {
            // One tilde is subscript (two are strikethrough); `^…^` superscript; `==…==` a highlight.
            for i in found.indices {
                if case .strikethrough = found[i].kind, found[i].markers.first?.length == 1 { found[i].kind = .subscript }
            }
            keys += highlightSpans(in: ns, excluding: found) + superscriptSpans(in: ns, excluding: found)
        }
        let footnotes = footnoteSpans(in: ns, excluding: found)
        if !footnotes.isEmpty {
            // `[^a]: word` reads as a link definition, and `[^a]` as a link to "word": it's a footnote instead.
            let taken = footnotes.map(\.range)
            found.removeAll { span in
                if case .link = span.kind { return taken.contains { NSIntersectionRange($0, span.range).length > 0 } }
                return false
            }
            keys += footnotes
        }
        if !keys.isEmpty {
            found += keys
            found = found.enumerated().sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }.map(\.element)
        }
        // Pipe tables are found line by line (see `TableModel.detect`). One inside a code block, quote or list item is
        // plain text, and what the parser found inside a table (emphasis in a cell…) is not styled separately.
        var tables = TableModel.detect(in: text).filter { table in
            !found.contains { span in
                switch span.kind {
                case .codeBlock, .blockQuote, .listItem: NSIntersectionRange(span.range, table.range).length > 0
                default: false
                }
            }
        }
        // Backslash escapes (`\*`): the backslash is syntax. Not in code, HTML, a table, or an address shown as it is
        // (`<https://…>`, a bare URL), where it is a character.
        let nsText = text as NSString
        let firstBackslash = nsText.range(of: "\\").location
        let escapeSkips = firstBackslash == NSNotFound ? [] : found.filter { span in
            switch span.kind {
            case .inlineCode, .codeBlock, .htmlBlock: true
            case .link: span.markers.isEmpty
            default: false
            }
        }.map(\.range) + tables.map(\.range)
        var addedEscapes = false
        var position = firstBackslash == NSNotFound ? nsText.length : firstBackslash
        while position + 1 < nsText.length {
            guard nsText.character(at: position) == 0x5C else { position += 1; continue }
            let next = nsText.character(at: position + 1)
            let isPunctuation = (0x21...0x2F).contains(next) || (0x3A...0x40).contains(next) || (0x5B...0x60).contains(next) || (0x7B...0x7E).contains(next)
            if isPunctuation, !escapeSkips.contains(where: { NSLocationInRange(position, $0) }) {
                let range = NSRange(location: position, length: 2)
                found.append(MarkdownSpan(kind: .escape, range: range, markers: [NSRange(location: position, length: 1), NSRange(location: position + 2, length: 0)], hidesMarkers: true))
                addedEscapes = true
            }
            position += isPunctuation ? 2 : 1 // (`\\` is one escape: the second backslash is not a start)
        }

        // Hard line breaks written with a backslash: a line of a paragraph (not its last) that ends in an odd number of
        // backslashes (`\\` is a backslash, not a break). Not in code.
        let code = found.filter { span in
            switch span.kind { case .inlineCode, .codeBlock: true; default: false }
        }.map(\.range)
        for paragraph in found where paragraph.kind == .paragraph && firstBackslash != NSNotFound {
            var lineStart = paragraph.range.location
            while lineStart < NSMaxRange(paragraph.range) {
                var end = lineStart
                while end < NSMaxRange(paragraph.range), nsText.character(at: end) != 0x0A { end += 1 }
                defer { lineStart = end + 1 }
                guard end < NSMaxRange(paragraph.range) else { break } // the last line breaks nothing
                var run = 0
                while end - run - 1 >= lineStart, nsText.character(at: end - run - 1) == 0x5C { run += 1 }
                let slash = NSRange(location: end - 1, length: 1)
                if run % 2 == 1, !code.contains(where: { NSLocationInRange(slash.location, $0) }) {
                    found.append(MarkdownSpan(kind: .hardBreak, range: slash, markers: [slash], hidesMarkers: true))
                    addedEscapes = true // (sorted below with the escapes)
                }
            }
        }
        if addedEscapes { found = found.enumerated().sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }.map(\.element) }

        // Definition lists are found line by line. A definition inside a code block, quote, list or table is plain text.
        var addedDefinitions = false
        for definition in DefinitionLines.detect(in: text) {
            let inside = found.contains { span in
                switch span.kind {
                case .codeBlock, .blockQuote, .listItem: NSIntersectionRange(span.range, definition.line).length > 0
                default: false
                }
            } || tables.contains { NSIntersectionRange($0.range, definition.line).length > 0 }
            if !inside { addedDefinitions = true; found.append(MarkdownSpan(kind: .definition, range: definition.line, markers: [definition.prefix], hidesMarkers: false)) }
        }
        // SVGs (not in code, a quote, a list or a table, where they are text).
        var addedSVG = false
        for svg in svgs {
            let inside = found.contains { span in
                switch span.kind {
                case .codeBlock, .blockQuote, .listItem: NSIntersectionRange(span.range, svg.range).length > 0
                default: false
                }
            } || tables.contains { NSIntersectionRange($0.range, svg.range).length > 0 }
            if !inside { addedSVG = true; found.append(MarkdownSpan(kind: .svg, range: svg.range, markers: [], hidesMarkers: false)) }
        }
        if addedSVG { found = found.enumerated().sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }.map(\.element) }
        // A toggle inside a code block is just text.
        let toggles = detected.filter { toggle in
            // (A code block inside the toggle's body is fine: only one that holds the toggle's first line hides it.)
            !found.contains { if case .codeBlock = $0.kind { return NSLocationInRange(toggle.info.openingLine.location, $0.range) }; return false }
        }
        // The toggles. The summary is read on its own, so it can hold bold and the like.
        for toggle in toggles {
            let info = toggle.info
            found.append(MarkdownSpan(kind: .details(open: info.isOpen), range: info.whole, markers: info.markers, hidesMarkers: false))
            let inner = ns.substring(with: info.summaryText)
            for var span in parseSpans(in: inner) {
                switch span.kind {
                case .emphasis, .strong, .strikethrough, .inlineCode, .keyboard, .link, .image: break
                default: continue
                }
                span.range.location += info.summaryText.location
                span.markers = span.markers.map { NSRange(location: $0.location + info.summaryText.location, length: $0.length) }
                found.append(span)
            }
        }
        // A closed toggle has nothing else of its body: it is hidden, so what the parser found there is dropped.
        let closed = toggles.map(\.info).filter { !$0.isOpen }.map { NSRange(location: $0.bodyStart, length: NSMaxRange($0.closingLine) - $0.bodyStart) }
        if !closed.isEmpty {
            found.removeAll { span in closed.contains { NSLocationInRange(span.range.location, $0) } }
            tables = tables.filter { table in !closed.contains { NSLocationInRange(table.range.location, $0) } }
        }
        if !toggles.isEmpty || addedDefinitions {
            found = found.enumerated().sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }.map(\.element)
        }
        if !tables.isEmpty {
            found.removeAll { span in tables.contains { NSIntersectionRange($0.range, span.range).length > 0 || NSLocationInRange(span.range.location, $0.range) } }
            found += tables.map { MarkdownSpan(kind: .table, range: $0.range, markers: [], hidesMarkers: false) }
            found = found.enumerated().sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }.map(\.element)
        }
        return found.filter { span in
            switch span.kind {
            case .strong, .emphasis, .strikethrough, .inlineCode:
                guard NSMaxRange(span.range) <= ns.length else { return true }
                return ns.rangeOfCharacter(from: .newlines, range: span.range).location == NSNotFound
            default:
                return true
            }
        }
    }

    /// CommonMark ends an emphasis only at a delimiter that doesn't follow a space, so `*this *` is plain text. While
    /// typing, a space before the closing `*`, `_` or `~` shouldn't undo the formatting. This gives the parser a copy of
    /// the text in which those spaces are replaced by a letter (one byte for one byte, so every position stays the same);
    /// the emphasis then includes the space.
    ///
    /// Only a delimiter that can close is touched (one followed by a space, punctuation or the end of the line), and
    /// only when there is text before the spaces, so list bullets, indentation, `2 * 3` (nothing opens it) and
    /// thematic breaks (`* * *`) read as before.
    static func relaxingClosingDelimiters(in text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0x2A || $0 == 0x5F || $0 == 0x7E }) else { return text }
        var bytes = Array(text.utf8)
        var lineStart = 0
        while lineStart <= bytes.count {
            var lineEnd = lineStart
            while lineEnd < bytes.count, bytes[lineEnd] != 0x0A { lineEnd += 1 }
            relaxLine(&bytes, from: lineStart, to: lineEnd)
            lineStart = lineEnd + 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func relaxLine(_ bytes: inout [UInt8], from start: Int, to end: Int) {
        func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 }
        func isDelimiter(_ b: UInt8) -> Bool { b == 0x2A || b == 0x5F || b == 0x7E }
        var first = start
        while first < end, isSpace(bytes[first]) { first += 1 }
        guard first < end else { return }
        // A line of nothing but delimiters and spaces (`* * *`, `___`) is a thematic break.
        if bytes[first..<end].allSatisfy({ isDelimiter($0) || isSpace($0) }) { return }

        // Runs of each delimiter that open something so far (followed by text): a later run with spaces before it
        // and punctuation after it is a closing one if there is one to close, and an opening one if not (`x *(a)* y`).
        var open: [UInt8: Int] = [:]
        var i = first
        while i < end {
            guard isDelimiter(bytes[i]) else { i += 1; continue }
            let delimiter = bytes[i]
            var runEnd = i
            while runEnd < end, bytes[runEnd] == delimiter { runEnd += 1 }
            // Spaces (not tabs) just before the run, with some text before them.
            var spaces = 0
            while i - spaces - 1 >= first, bytes[i - spaces - 1] == 0x20 { spaces += 1 }
            let escaped = i - spaces - 1 >= first && bytes[i - spaces - 1] == 0x5C
            let nextIsSpace = runEnd == end || isSpace(bytes[runEnd])
            var relaxed = false
            if spaces > 0, i - spaces > first, !escaped {
                // Only a delimiter that can close: the end of the line, a space or punctuation follows it.
                var canClose = false
                if nextIsSpace {
                    canClose = true
                } else {
                    let next = bytes[runEnd]
                    let isLetterOrDigit = (next >= 0x30 && next <= 0x39) || (next >= 0x41 && next <= 0x5A) || (next >= 0x61 && next <= 0x7A) || next >= 0x80
                    canClose = !isLetterOrDigit && (open[delimiter] ?? 0) > 0 // punctuation after it: closing only if something is open
                }
                if canClose {
                    for k in (i - spaces)..<i { bytes[k] = 0x61 }
                    open[delimiter] = max((open[delimiter] ?? 0) - 1, 0)
                    relaxed = true
                }
            }
            if !relaxed {
                let previousIsSpace = i == first || isSpace(bytes[i - 1])
                if previousIsSpace && !nextIsSpace { open[delimiter, default: 0] += 1 }
                else if (open[delimiter] ?? 0) > 0 { open[delimiter]! -= 1 }
            }
            i = runEnd
        }
    }
}

// MARK: - Source positions

/// Converts swift-markdown `SourceLocation`s (1-based line, 1-based UTF-8 column) to UTF-16 offsets.
struct SourceMap {
    let text: String
    let utf16: [UInt16]
    /// UTF-8 byte offset at which each line starts.
    private var lineStarts: [Int] = [0]
    /// UTF-16 offset for every UTF-8 offset (index = UTF-8 offset).
    private var utf8ToUTF16: [Int] = []

    init(_ text: String) {
        self.text = text
        self.utf16 = Array(text.utf16)
        var u16 = 0
        var offset = 0
        utf8ToUTF16.reserveCapacity(text.utf8.count + 1)
        for scalar in text.unicodeScalars {
            let len8 = UTF8.width(scalar)
            for _ in 0..<len8 { utf8ToUTF16.append(u16) }
            offset += len8
            u16 += UTF16.width(scalar)
            if scalar == "\n" { lineStarts.append(offset) }
        }
        utf8ToUTF16.append(u16)
    }

    /// Lines (1-based) where the parser's columns are too far right by this many: a lazy continuation line of a list item (a line of
    /// the item's paragraph that isn't indented under it). cmark counts its columns from the item's text, not from the line.
    var lazyShifts: [Int: Int] = [:]

    /// The spaces at the start of a line (1-based), or `nil` if the line is empty or doesn't exist.
    func indent(ofLine line: Int) -> Int? {
        guard line >= 1, line <= lineStarts.count else { return nil }
        var i = utf8ToUTF16[min(lineStarts[line - 1], utf8ToUTF16.count - 1)]
        var n = 0
        while i < utf16.count, utf16[i] == 0x20 { i += 1; n += 1 }
        return i < utf16.count && utf16[i] != 0x0A ? n : nil
    }

    func offset(_ loc: SourceLocation, raw: Bool = false) -> Int? {
        guard loc.line >= 1, loc.line <= lineStarts.count else { return nil }
        var column = loc.column - 1
        if !raw, let shift = lazyShifts[loc.line], column >= shift { column -= shift }
        let byte = lineStarts[loc.line - 1] + column
        guard byte >= 0 else { return nil }
        return utf8ToUTF16[min(byte, utf8ToUTF16.count - 1)]
    }

    /// `raw`: for a block (a list item): its columns are right where an inline's on a lazy line are not (`lazyShifts`).
    func nsRange(_ range: SourceRange?, raw: Bool = false) -> NSRange? {
        guard let range, let lo = offset(range.lowerBound, raw: raw), let hi = offset(range.upperBound, raw: raw), hi >= lo else { return nil }
        return NSRange(location: lo, length: hi - lo)
    }

    func char(at i: Int) -> UInt16? { i >= 0 && i < utf16.count ? utf16[i] : nil }

    /// Number of consecutive `c` characters starting at `i`.
    func run(of c: Character, from i: Int, limit: Int) -> Int {
        let u = c.utf16.first!
        var n = 0
        while i + n < limit, utf16[i + n] == u { n += 1 }
        return n
    }

    /// Ranges of the lines (without their line break) that intersect `range`.
    func lines(in range: NSRange) -> [NSRange] {
        var result: [NSRange] = []
        var start = range.location
        let end = min(range.location + range.length, utf16.count)
        while start < end || (start == end && result.isEmpty) {
            var i = start
            while i < end, utf16[i] != 0x0A { i += 1 }
            result.append(NSRange(location: start, length: i - start))
            start = i + 1
            if i >= end { break }
        }
        return result
    }
}

// MARK: - Walker

private struct SpanWalker: MarkupWalker {
    let map: SourceMap
    var spans: [MarkdownSpan] = []
    /// Per ordered list (by where it starts): the open indentation levels and their numbering groups.
    private var groupStacks: [Int: [(indent: Int, id: Int)]] = [:]
    /// Per ordered list: where its most recent numbered item starts.
    private var lastOrderedMarker: [Int: Int] = [:]

    init(map: SourceMap) { self.map = map }

    /// Opening/closing markers = whatever lies between the element's edges and its children.
    private func wrapperMarkers(_ markup: Markup, range: NSRange, fallback: Int) -> [NSRange] {
        let end = range.location + range.length
        let childRanges = markup.children.compactMap { map.nsRange($0.range) }
        if let first = childRanges.first, let last = childRanges.last {
            let open = NSRange(location: range.location, length: max(0, first.location - range.location))
            let lastEnd = last.location + last.length
            let close = NSRange(location: lastEnd, length: max(0, end - lastEnd))
            return [open, close].filter { $0.length > 0 }
        }
        let n = min(fallback, range.length / 2)
        return [NSRange(location: range.location, length: n), NSRange(location: end - n, length: n)]
    }

    private mutating func add(_ kind: MarkdownSpan.Kind, _ range: NSRange, _ markers: [NSRange], hides: Bool = true) {
        spans.append(MarkdownSpan(kind: kind, range: range, markers: markers, hidesMarkers: hides))
    }

    mutating func visitParagraph(_ node: Paragraph) {
        if let r = map.nsRange(node.range) { add(.paragraph, r, [], hides: false) }
        descendInto(node)
    }

    // Inline

    /// The extent of an emphasis (`length` 1) or strong (`length` 2) element and its two delimiters, worked out from
    /// where its text is. The parser's own range for the element can swallow a stray delimiter: in `**word*` it
    /// starts at the first `*`, though only the second one belongs to the italic. Nested elements (`***word***`) are
    /// worked out inside out. `nil` when the characters around the text aren't delimiters (use the parser's range).
    private func delimited(_ node: Markup, length n: Int) -> (range: NSRange, markers: [NSRange])? {
        var start: Int?, end: Int?
        for child in node.children {
            let r: NSRange?
            if let emphasis = child as? Emphasis { r = delimited(emphasis, length: 1)?.range ?? map.nsRange(emphasis.range) }
            else if let strong = child as? Strong { r = delimited(strong, length: 2)?.range ?? map.nsRange(strong.range) }
            else { r = map.nsRange(child.range) }
            guard let r else { continue }
            start = min(start ?? r.location, r.location)
            end = max(end ?? NSMaxRange(r), NSMaxRange(r))
        }
        guard let start, let end, start - n >= 0 else { return nil }
        let open = NSRange(location: start - n, length: n), close = NSRange(location: end, length: n)
        func isDelimiterRun(_ range: NSRange) -> Bool {
            guard let first = map.char(at: range.location), first == 0x2A || first == 0x5F else { return false }
            return (0..<range.length).allSatisfy { map.char(at: range.location + $0) == first }
        }
        guard isDelimiterRun(open), isDelimiterRun(close) else { return nil }
        return (NSRange(location: open.location, length: NSMaxRange(close) - open.location), [open, close])
    }

    mutating func visitEmphasis(_ node: Emphasis) {
        if let element = delimited(node, length: 1) {
            add(.emphasis, element.range, element.markers)
        } else if let r = map.nsRange(node.range) {
            add(.emphasis, r, wrapperMarkers(node, range: r, fallback: 1))
        }
        descendInto(node)
    }

    mutating func visitStrong(_ node: Strong) {
        if let element = delimited(node, length: 2) {
            add(.strong, element.range, element.markers)
        } else if let r = map.nsRange(node.range) {
            add(.strong, r, wrapperMarkers(node, range: r, fallback: 2))
        }
        descendInto(node)
    }

    mutating func visitStrikethrough(_ node: Strikethrough) {
        if var r = map.nsRange(node.range) {
            let n = map.run(of: "~", from: r.location, limit: r.location + r.length)
            // The parser's range for a strikethrough that runs over a line break stops at the end of the first line;
            // the text inside tells where it really ends.
            if let lastChild = node.children.compactMap({ map.nsRange($0.range) }).last, NSMaxRange(lastChild) + max(1, n) > NSMaxRange(r) {
                r.length = NSMaxRange(lastChild) + max(1, n) - r.location
            }
            add(.strikethrough, r, wrapperMarkers(node, range: r, fallback: max(1, n)))
        }
        descendInto(node)
    }

    mutating func visitInlineCode(_ node: InlineCode) {
        guard let r = map.nsRange(node.range) else { return }
        let n = max(1, map.run(of: "`", from: r.location, limit: r.location + r.length))
        let end = r.location + r.length
        add(.inlineCode, r, [NSRange(location: r.location, length: n), NSRange(location: end - n, length: n)])
    }

    mutating func visitLink(_ node: Link) {
        if let r = map.nsRange(node.range) {
            // Autolinks (<https://…> or bare URLs) have no separate syntax to hide.
            let isBracketed = map.char(at: r.location) == UInt16(UInt8(ascii: "["))
            add(.link(destination: node.destination), r, isBracketed ? wrapperMarkers(node, range: r, fallback: 1) : [])
        }
        descendInto(node)
    }

    mutating func visitImage(_ node: Image) {
        if let r = map.nsRange(node.range) { add(.image(destination: node.source), r, [r], hides: false) }
    }

    // Blocks

    mutating func visitHeading(_ node: Heading) {
        if let r = map.nsRange(node.range) {
            let lines = map.lines(in: r)
            if lines.count > 1 {
                // Setext heading ("Title" + "=====" line): the underline is the marker. The parser's range for it runs on
                // into the text that follows the underline, so the real end is found from the underline itself.
                let childEnd = node.children.compactMap { map.nsRange($0.range) }.map { NSMaxRange($0) }.max() ?? r.location
                if let underline = lines.first(where: { $0.location >= childEnd && isSetextUnderline($0) }) {
                    // An underline of one or two characters is still being drawn: a single `-` or `=` under a line of
                    // text would otherwise turn it into a heading. Three or more make it one, like a horizontal rule.
                    guard setextUnderlineLength(underline) >= 3 else { descendInto(node); return }
                    // Text directly under the underline breaks the heading: it reads as plain text, not a heading with
                    // stray lines after it. (A blank line, or the end of the text, keeps it a heading.)
                    guard !hasTextRightAfter(underline) else { descendInto(node); return }
                    let heading = NSRange(location: r.location, length: NSMaxRange(underline) - r.location)
                    add(.heading(level: node.level), heading, [underline])
                }
            } else {
                // ATX heading: "## " before the text (and optional closing "##").
                let end = r.location + r.length
                let childRanges = node.children.compactMap { map.nsRange($0.range) }
                var markers: [NSRange] = []
                if let first = childRanges.first, let last = childRanges.last {
                    markers.append(NSRange(location: r.location, length: first.location - r.location))
                    let lastEnd = last.location + last.length
                    if end > lastEnd { markers.append(NSRange(location: lastEnd, length: end - lastEnd)) }
                } else {
                    markers.append(r) // just "#" with no text yet
                }
                add(.heading(level: node.level), r, markers.filter { $0.length > 0 })
            }
        }
        descendInto(node)
    }

    mutating func visitBlockQuote(_ node: BlockQuote) {
        if let r = map.nsRange(node.range) {
            // A line's marker for this quote runs from the start of the line through this quote's own `>`
            // (so for a nested quote it covers the outer quotes' `>` too).
            var depth = 1
            var ancestor = node.parent
            while let a = ancestor { if a is BlockQuote { depth += 1 }; ancestor = a.parent }
            var markers: [NSRange] = []
            for line in map.lines(in: r) {
                var lineStart = line.location
                while lineStart > 0, map.utf16[lineStart - 1] != 0x0A { lineStart -= 1 }
                var i = lineStart
                let end = line.location + line.length
                var found = 0
                while found < depth {
                    while i < end, map.utf16[i] == 0x20 { i += 1 }
                    guard i < end, map.utf16[i] == UInt16(UInt8(ascii: ">")) else { break }
                    i += 1
                    if i < end, map.utf16[i] == 0x20 { i += 1 }
                    found += 1
                }
                guard found == depth else { continue }
                markers.append(NSRange(location: lineStart, length: i - lineStart))
            }
            // A lone `>` is still being typed: a quote starts once a space or text follows the first `>` (`>text` is a
            // quote too, as on GitHub).
            if let first = markers.first {
                let after = NSMaxRange(first)
                let spaced = first.length >= 2 && map.utf16[after - 1] == 0x20
                let text = after < map.utf16.count && map.utf16[after] != 0x0A && map.utf16[after] != 0x0D
                if spaced || text { add(.blockQuote, r, markers) }
            }
        }
        descendInto(node)
    }

    mutating func visitCodeBlock(_ node: CodeBlock) {
        guard let r = map.nsRange(node.range) else { return }
        let lines = map.lines(in: r)
        var markers: [NSRange] = []
        /// The fence on a line: its character and length, and whether only spaces follow it.
        func fence(_ line: NSRange) -> (char: UInt8, count: Int, bare: Bool)? {
            let end = line.location + line.length
            var i = line.location
            while i < end, map.utf16[i] == 0x20 || map.utf16[i] == 0x3E { i += 1 } // spaces and quote markers
            for char in [UInt8(ascii: "`"), UInt8(ascii: "~")] {
                let count = map.run(of: Character(UnicodeScalar(char)), from: i, limit: end)
                if count >= 3 {
                    var j = i + count
                    while j < end, map.utf16[j] == 0x20 || map.utf16[j] == 0x09 { j += 1 }
                    return (char, count, j == end)
                }
            }
            return nil
        }
        if let first = lines.first, let opening = fence(first) {
            markers.append(first)
            // The closing fence is alone on its line (nothing but spaces after it), the same character, at least as long.
            if lines.count > 1, let last = lines.last, let closing = fence(last),
               closing.char == opening.char, closing.count >= opening.count, closing.bare {
                markers.append(last)
            }
        }
        add(.codeBlock(language: node.language), r, markers, hides: false)
    }

    mutating func visitListItem(_ node: ListItem) {
        if let r = map.nsRange(node.range, raw: true) {
            let ordered = node.parent is OrderedList
            // The bullet/number is everything before the first child block.
            var markers: [NSRange] = []
            if let first = node.children.compactMap({ map.nsRange($0.range, raw: true) }).first, first.location > r.location {
                markers.append(NSRange(location: r.location, length: first.location - r.location))
            }
            add(.listItem(ordered: ordered), r, markers, hides: false)
            // Read the box from the source itself: swift-markdown's `checkbox` can be thrown off by
            // task syntax appearing later in the item's text (e.g. inside inline code).
            if let (box, checked) = checkbox(in: r) {
                // The span runs from the bullet or number through the box.
                let prefix = NSRange(location: r.location, length: NSMaxRange(box) - r.location)
                if ordered, let parent = node.parent.flatMap({ map.nsRange($0.range, raw: true) }), let marker = orderedMarkerRange(in: r) {
                    // A numbered checklist item shows its number, then the checkbox: the number is part of the list
                    // (aligned, counted and renumbered with it), and only the `[ ]` is replaced by the box.
                    add(.orderedMarker(list: numberingGroup(parent: parent.location, marker: marker)), marker, [], hides: false)
                    add(.taskCheckbox(checked: checked), prefix, [])
                } else {
                    // A bullet is collapsed, with its spaces: the checkbox stands in for it.
                    let bullet = NSRange(location: r.location, length: box.location - r.location)
                    add(.taskCheckbox(checked: checked), prefix, bullet.length > 0 ? [bullet] : [])
                }
            } else if ordered, let parent = node.parent.flatMap({ map.nsRange($0.range, raw: true) }), let marker = orderedMarkerRange(in: r) {
                add(.orderedMarker(list: numberingGroup(parent: parent.location, marker: marker)), marker, [], hides: false)
            } else if !ordered, let c = map.char(at: r.location), c == 0x2D || c == 0x2A || c == 0x2B,
                      let next = map.char(at: r.location + 1), next == 0x20 || next == 0x09 {
                // (A bullet needs a space after it. A lone `*` or `-` is an "empty list item" to the parser, but
                // while typing it is more likely the start of `*bold*`, so it stays plain text.)
                add(.bulletMarker, NSRange(location: r.location, length: 1), [], hides: false)
            }
        }
        descendInto(node)
    }

    mutating func visitHTMLBlock(_ node: HTMLBlock) {
        guard let r = map.nsRange(node.range) else { return }
        // The parser's range ends with the block's last line break; the block is its lines without it.
        var range = r
        while range.length > 0, let c = map.char(at: NSMaxRange(range) - 1), c == 0x0A || c == 0x0D { range.length -= 1 }
        add(.htmlBlock, range, [], hides: false)
    }

    mutating func visitThematicBreak(_ node: ThematicBreak) {
        // The `---` is collapsed: the editor draws a line across the page in its place.
        if var r = map.nsRange(node.range) {
            // (The parser's range sometimes includes the line break that ends the line.)
            while r.length > 0, let last = map.char(at: r.location + r.length - 1), last == 0x0A || last == 0x0D { r.length -= 1 }
            if r.length > 0 { add(.thematicBreak, r, [r], hides: true) }
        }
    }

    /// Items of one list that are indented by different numbers of spaces count as different levels, each
    /// numbered on its own, however the Markdown rules would nest them (one extra space is still a sibling
    /// item there). The group is identified by where its first item starts.
    private mutating func numberingGroup(parent: Int, marker: NSRange) -> Int {
        var indent = 0
        while marker.location - indent - 1 >= 0, map.char(at: marker.location - indent - 1) == 0x20 { indent += 1 }
        // (The space after a quote's `>` belongs to the quote, not to the indentation.)
        if indent > 0, marker.location - indent - 1 >= 0, map.char(at: marker.location - indent - 1) == 0x3E { indent -= 1 }
        var stack = groupStacks[parent] ?? []
        // A blank line or a line of other text between two numbered items ends the numbering: what
        // follows counts on its own, even where Markdown would still see one list.
        if let previous = lastOrderedMarker[parent], !onlyListItemLines(between: previous, and: marker.location) {
            stack.removeAll()
        }
        lastOrderedMarker[parent] = marker.location
        while let last = stack.last, last.indent > indent { stack.removeLast() }
        let id: Int
        if let last = stack.last, last.indent == indent {
            id = last.id
        } else {
            id = marker.location
            stack.append((indent, id))
        }
        groupStacks[parent] = stack
        return id
    }

    /// Whether every line after the one holding `previous`, up to the one holding `next`, is a list item
    /// (a bullet or number followed by a space). A blank line or plain text returns false.
    private func onlyListItemLines(between previous: Int, and next: Int) -> Bool {
        var i = previous
        while i < next, map.char(at: i) != 0x0A { i += 1 } // end of the previous item's line
        while i < next {
            i += 1 // start of the next line
            var j = i
            while let c = map.char(at: j), c == 0x20 || c == 0x09 { j += 1 }
            if j >= next { break } // reached the next item's own line
            var k = j
            if let c = map.char(at: k), c == 0x2D || c == 0x2A || c == 0x2B {
                k += 1
            } else {
                while let c = map.char(at: k), c >= 0x30, c <= 0x39 { k += 1 }
                guard k > j, let d = map.char(at: k), d == 0x2E || d == 0x29 else { return false }
                k += 1
            }
            guard let after = map.char(at: k), after == 0x20 || after == 0x09 || after == 0x0A else { return false }
            while i < next, map.char(at: i) != 0x0A { i += 1 }
        }
        return true
    }

    /// A line of only `=` or only `-` (up to three spaces before, spaces after): what makes the line above a heading.
    private func isSetextUnderline(_ line: NSRange) -> Bool {
        var i = line.location
        let end = line.location + line.length
        var indent = 0
        while i < end, map.char(at: i) == 0x20, indent < 3 { i += 1; indent += 1 }
        guard i < end, let first = map.char(at: i), first == 0x3D || first == 0x2D else { return false }
        while i < end, map.char(at: i) == first { i += 1 }
        while i < end, let c = map.char(at: i), c == 0x20 || c == 0x09 { i += 1 }
        return i == end
    }

    /// How many `=` or `-` the underline has.
    private func setextUnderlineLength(_ line: NSRange) -> Int {
        (0..<line.length).filter { let c = map.char(at: line.location + $0); return c == 0x3D || c == 0x2D }.count
    }

    /// Whether the line after `line` has any text on it.
    private func hasTextRightAfter(_ line: NSRange) -> Bool {
        var i = line.location + line.length
        guard map.char(at: i) == 0x0A else { return false }
        i += 1
        while let c = map.char(at: i), c != 0x0A {
            if c != 0x20 && c != 0x09 && c != 0x0D { return true }
            i += 1
        }
        return false
    }

    /// The digits and `.` / `)` at the start of an ordered item.
    private func orderedMarkerRange(in item: NSRange) -> NSRange? {
        var i = item.location
        let end = item.location + item.length
        while i < end, let c = map.char(at: i), c >= 0x30, c <= 0x39 { i += 1 }
        guard i > item.location, i < end, let d = map.char(at: i), d == 0x2E || d == 0x29 else { return nil }
        return NSRange(location: item.location, length: i + 1 - item.location)
    }

    /// The `[ ]` / `[x]` that directly follows the bullet or number of a list item, and whether it's
    /// ticked. It must be followed by a space or the end of the line, like GFM requires.
    private func checkbox(in item: NSRange) -> (NSRange, Bool)? {
        var i = item.location
        let end = item.location + item.length
        while i < end, let c = map.char(at: i), c != 0x20, c != 0x09, c != 0x0A { i += 1 } // bullet / "1."
        while i < end, let c = map.char(at: i), c == 0x20 || c == 0x09 { i += 1 }          // spaces after it
        guard i + 2 < end || i + 3 == end,
              map.char(at: i) == 0x5B, map.char(at: i + 2) == 0x5D,
              let mid = map.char(at: i + 1), mid == 0x20 || mid == 0x78 || mid == 0x58 else { return nil }
        // The checkbox appears once the space after it has been typed: `- [ ]` alone is still being written.
        guard let after = map.char(at: i + 3), after == 0x20 || after == 0x09 else { return nil }
        return (NSRange(location: i, length: 3), mid != 0x20)
    }

    private func leadingSpaces(_ line: NSRange) -> Int {
        var n = 0
        while n < line.length, map.utf16[line.location + n] == 0x20 { n += 1 }
        return n
    }
}


/// Finds the lazy continuation lines of list items (see `SourceMap.lazyShifts`).
private struct LazyLineFinder: MarkupWalker {
    let map: SourceMap
    var shifts: [Int: Int] = [:]

    mutating func visitListItem(_ node: ListItem) {
        if let range = node.range, let first = node.child(at: 0)?.range, first.lowerBound.line == range.lowerBound.line {
            let content = first.lowerBound.column - 1 // where the item's text starts on its first line
            if range.upperBound.line > range.lowerBound.line {
                for line in (range.lowerBound.line + 1)...range.upperBound.line {
                    if let indent = map.indent(ofLine: line), indent < content { shifts[line] = max(shifts[line] ?? 0, content - indent) }
                }
            }
        }
        descendInto(node)
    }
}

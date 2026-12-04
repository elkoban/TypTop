import Foundation

/// Bold, italic, strikethrough, inline code, underline (`<ins>`), subscript, superscript, and (with TypTop's own syntax on, see
/// `MarkdownSpanParser.customSyntax`) highlight, applied to or removed from a selection the way a word processor does it.
///
/// Every visible character of the selection gets or loses the format; the Markdown around it is then written again
/// from those characters, so the syntax always comes out balanced:
///
/// - A format counts as on for a selection only if *all* of its visible text has it. Toggling then removes it from
///   the selection; otherwise toggling adds it to the whole selection.
/// - Removing it from part of an element splits the element (`**This is bold**`, "is" → `**This** is **bold**`).
/// - Adding it across or right next to existing formatting merges with it (`**a**b`, "b" → `**ab**`).
/// - Spaces at the edges of a formatted run stay outside its syntax (`**bold** `, not `**bold **`, which isn't bold).
/// - Line breaks and the syntax at the start of a line (list bullets, `#`, `>`) are never formatted.
/// - Code is innermost: bold code is `` **`x`** ``.
///
/// The result is parsed again; if it wouldn't read back as intended, nothing is changed.
public enum InlineFormat: CaseIterable, Sendable {
    case bold, italic, strikethrough, code
    /// `==text==` (TypTop's own syntax).
    case highlight
    /// `<ins>text</ins>` (HTML: GitHub shows it underlined; `<u>` is read too).
    case underline
    /// `~text~` / `^text^` with TypTop's own syntax on (Pandoc's), else `<sub>` / `<sup>`.
    case `subscript`, superscript

    fileprivate var bit: UInt8 {
        switch self { case .bold: 1; case .italic: 2; case .strikethrough: 4; case .code: 8; case .highlight: 16; case .underline: 32; case .subscript: 64; case .superscript: 128 }
    }

    /// Whether this is TypTop's own syntax, not standard Markdown (offered only while that syntax is on).
    public var isCustomSyntax: Bool { self == .highlight }
}

public enum InlineFormatting {
    /// An edit to make: replace `range` with `replacement`, then select `selection`.
    public struct Edit: Equatable, Sendable {
        public var range: NSRange
        public var replacement: String
        public var selection: NSRange
    }

    /// Which formats the selection has throughout (a format that only part of it has is off), whether it is inside
    /// a link, and whether it can be formatted at all.
    public struct State: Equatable, Sendable {
        public var active: Set<InlineFormat>
        public var isLink: Bool
        /// A link can be added (the selection is on one line).
        public var canLink: Bool
    }

    // MARK: State

    /// The selection's formatting, or `nil` when it can't be formatted (nothing selected, or it touches a code block,
    /// table or other block that has no inline formatting).
    public static func state(in text: String, selection: NSRange) -> State? {
        let spans = MarkdownSpanParser.spans(in: text)
        guard let doc = Document(text: text, spans: spans, selection: selection) else { return nil }
        let chars = doc.selectedCharacters()
        guard !chars.isEmpty else { return nil }
        var active = Set<InlineFormat>()
        for format in InlineFormat.allCases where chars.allSatisfy({ $0.formats & format.bit != 0 }) { active.insert(format) }
        let ns = text as NSString
        let isLink = links(in: spans, touching: selection).isEmpty == false
        let canLink = !ns.substring(with: selection).contains("\n")
        return State(active: active, isLink: isLink, canLink: canLink)
    }

    // MARK: Toggling

    /// Adds `format` to the whole selection, or removes it when all of the selection already has it.
    public static func toggle(_ format: InlineFormat, in text: String, selection: NSRange) -> Edit? {
        guard let state = state(in: text, selection: selection) else { return nil }
        return set(format, to: !state.active.contains(format), in: text, selection: selection)
    }

    /// Gives the selection `format` (`on`) or takes it away.
    public static func set(_ format: InlineFormat, to on: Bool, in text: String, selection: NSRange) -> Edit? {
        let spans = MarkdownSpanParser.spans(in: text)
        guard var doc = Document(text: text, spans: spans, selection: selection) else { return nil }
        for i in doc.chars.indices where doc.chars[i].isSelected && !doc.chars[i].isFixed {
            if on { doc.chars[i].formats |= format.bit } else { doc.chars[i].formats &= ~format.bit }
        }
        doc.keepSpacesOutside()
        // `*` for italic reads best; `_` is the fallback where `*` next to `**` would be ambiguous.
        // Pandoc's `~x~` / `^x^` while TypTop's own syntax is on; HTML where that wouldn't read back (`^a b^`).
        for pandoc in MarkdownSpanParser.customSyntax ? [true, false] : [false] {
            for italic in ["*", "_"] {
                let (replacement, newSelection) = doc.write(italic: italic, pandoc: pandoc)
                let edit = Edit(range: doc.region, replacement: replacement, selection: newSelection)
                if doc.readsBack(edit, in: text) { return edit }
            }
        }
        return nil
    }

    // MARK: Links

    /// Removes the link syntax around the selection (keeping the text), or wraps the selection in `[…]()` with the
    /// cursor between the parentheses, ready for the address.
    public static func toggleLink(in text: String, selection: NSRange) -> Edit? {
        guard let state = state(in: text, selection: selection) else { return nil }
        let ns = text as NSString
        let spans = MarkdownSpanParser.spans(in: text)
        if state.isLink {
            let found = links(in: spans, touching: selection)
            guard let first = found.first, let last = found.last else { return nil }
            let region = NSUnionRange(first.range, last.range)
            var replacement = ""
            var position = region.location
            var removedBeforeStart = 0, removedBeforeEnd = 0
            let markers = found.flatMap(\.markers).sorted { $0.location < $1.location }
            for marker in markers {
                replacement += ns.substring(with: NSRange(location: position, length: marker.location - position))
                if marker.location < selection.location { removedBeforeStart += min(marker.length, selection.location - marker.location) }
                if marker.location < NSMaxRange(selection) { removedBeforeEnd += min(marker.length, NSMaxRange(selection) - marker.location) }
                position = NSMaxRange(marker)
            }
            replacement += ns.substring(with: NSRange(location: position, length: NSMaxRange(region) - position))
            let start = max(selection.location - removedBeforeStart, region.location)
            let end = max(NSMaxRange(selection) - removedBeforeEnd, start)
            return Edit(range: region, replacement: replacement, selection: NSRange(location: start, length: end - start))
        }
        guard state.canLink else { return nil }
        let selected = ns.substring(with: selection)
        let replacement = "[" + selected + "]()"
        let cursor = selection.location + (replacement as NSString).length - 1
        return Edit(range: selection, replacement: replacement, selection: NSRange(location: cursor, length: 0))
    }

    private static func links(in spans: [MarkdownSpan], touching selection: NSRange) -> [MarkdownSpan] {
        spans.filter { span in
            guard case .link = span.kind, !span.markers.isEmpty else { return false }
            return NSIntersectionRange(span.range, selection).length > 0
                || (selection.length == 0 && NSLocationInRange(selection.location, span.range))
        }.sorted { $0.range.location < $1.range.location }
    }

    // MARK: The characters

    /// The part of the text the edit rewrites: the selection, grown to take in every bold, italic, struck-out or code
    /// element it reaches into. Each character knows its formats; syntax characters are left out.
    private struct Document {
        struct Char {
            var unit: unichar
            var source: Int
            var formats: UInt8
            var isSelected: Bool
            /// Never formatted: line breaks and the syntax at the start of a line.
            var isFixed: Bool
            var isSpace: Bool { unit == 0x20 || unit == 0x09 }
        }

        var region: NSRange
        var chars: [Char]
        let selection: NSRange

        init?(text: String, spans: [MarkdownSpan], selection: NSRange) {
            let ns = text as NSString
            guard selection.length > 0, NSMaxRange(selection) <= ns.length else { return nil }
            // Not inside blocks that have no inline formatting.
            for span in spans {
                switch span.kind {
                case .codeBlock, .table, .thematicBreak:
                    if NSIntersectionRange(span.range, selection).length > 0 { return nil }
                default: break
                }
            }
            let inline = spans.filter { span in
                switch span.kind { case .strong, .emphasis, .strikethrough, .inlineCode, .highlight, .underline, .subscript, .superscript: true; default: false }
            }
            var region = selection
            var grew = true
            while grew {
                grew = false
                // Elements the region reaches into or touches (`**a**|b`: writing them separately would give `****`).
                for span in inline where span.range.location <= NSMaxRange(region) && NSMaxRange(span.range) >= region.location
                    && NSUnionRange(span.range, region) != region {
                    region = NSUnionRange(span.range, region)
                    grew = true
                }
            }
            var markers = IndexSet()
            for span in inline where NSIntersectionRange(span.range, region).length > 0 {
                for m in span.markers { markers.insert(integersIn: m.location..<NSMaxRange(m)) }
            }
            // The syntax at the start of each line the region covers.
            var fixed = IndexSet()
            var lineStart = ns.lineRange(for: NSRange(location: region.location, length: 0)).location
            while lineStart < NSMaxRange(region) {
                let line = ns.lineRange(for: NSRange(location: lineStart, length: 0))
                fixed.insert(integersIn: lineStart..<(lineStart + Self.linePrefixLength(ns.substring(with: line))))
                lineStart = NSMaxRange(line)
                if line.length == 0 { break }
            }
            var chars: [Char] = []
            for i in region.location..<NSMaxRange(region) where !markers.contains(i) {
                var formats: UInt8 = 0
                for span in inline where NSLocationInRange(i, span.range) {
                    switch span.kind {
                    case .strong: formats |= InlineFormat.bold.bit
                    case .emphasis: formats |= InlineFormat.italic.bit
                    case .strikethrough: formats |= InlineFormat.strikethrough.bit
                    case .inlineCode: formats |= InlineFormat.code.bit
                    case .highlight: formats |= InlineFormat.highlight.bit
                    case .underline: formats |= InlineFormat.underline.bit
                    case .subscript: formats |= InlineFormat.subscript.bit
                    case .superscript: formats |= InlineFormat.superscript.bit
                    default: break
                    }
                }
                let unit = ns.character(at: i)
                let isFixed = unit == 0x0A || unit == 0x0D || fixed.contains(i)
                chars.append(Char(unit: unit, source: i, formats: isFixed ? 0 : formats,
                                  isSelected: NSLocationInRange(i, selection), isFixed: isFixed))
            }
            self.region = region
            self.chars = chars
            self.selection = selection
        }

        /// The selected characters that formatting is about: not spaces, line breaks or line syntax.
        func selectedCharacters() -> [Char] {
            chars.filter { $0.isSelected && !$0.isFixed && !$0.isSpace }
        }

        /// Indentation, `>` of quotes, a list bullet or number (and checkbox), or a heading's `#`s, with their spaces.
        static func linePrefixLength(_ line: String) -> Int {
            let pattern = #"^[ \t]*(?:>[ \t]?)*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?|#{1,6}[ \t]+|:[ \t]+)?"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return 0 }
            return m.range.length
        }

        /// A formatted run's edge spaces lose the format, so the syntax hugs the text (`**word** `).
        mutating func keepSpacesOutside() {
            for format in InlineFormat.allCases {
                var i = 0
                while i < chars.count {
                    guard chars[i].formats & format.bit != 0 else { i += 1; continue }
                    var end = i
                    while end < chars.count, chars[end].formats & format.bit != 0 { end += 1 }
                    var a = i, b = end
                    while a < b, chars[a].isSpace { chars[a].formats &= ~format.bit; a += 1 }
                    while b > a, chars[b - 1].isSpace { chars[b - 1].formats &= ~format.bit; b -= 1 }
                    i = end
                }
            }
        }

        /// The region as Markdown, and where the selection is in it (around the same characters, inside their syntax).
        func write(italic: String, pandoc: Bool) -> (String, NSRange) {
            let order: [InlineFormat] = [.bold, .italic, .highlight, .underline, .strikethrough, .subscript, .superscript, .code]
            var out = ""
            var stack: [(format: InlineFormat, marker: String)] = []
            var selStart: Int?, selEnd: Int?
            func length() -> Int { (out as NSString).length }

            func marker(for format: InlineFormat, from index: Int) -> String {
                switch format {
                case .bold: return "**"
                case .italic: return italic
                case .strikethrough: return "~~"
                case .highlight: return "=="
                case .underline: return "<ins>"
                case .subscript: return pandoc ? "~" : "<sub>"
                case .superscript: return pandoc ? "^" : "<sup>"
                case .code:
                    // As many backticks as the longest run inside the code, plus one.
                    var longest = 0, run = 0
                    var j = index
                    while j < chars.count, chars[j].formats & InlineFormat.code.bit != 0 {
                        run = chars[j].unit == 0x60 ? run + 1 : 0
                        longest = max(longest, run)
                        j += 1
                    }
                    return String(repeating: "`", count: longest + 1)
                }
            }

            for (index, char) in chars.enumerated() {
                let wanted = order.filter { char.formats & $0.bit != 0 }
                // Keep the open formats the character still has (from the outside in); code must stay innermost.
                var keep = 0
                while keep < stack.count, wanted.contains(stack[keep].format) { keep += 1 }
                let toOpen = wanted.filter { f in !stack.prefix(keep).contains { $0.format == f } }
                if !toOpen.isEmpty, let codeAt = stack.prefix(keep).firstIndex(where: { $0.format == .code }) { keep = codeAt }
                while stack.count > keep { out += stack.removeLast().marker }
                // Formats that start here open longest-lasting first (outermost), so they close in the right order
                // later: `***bold** and*`, not `***bold**** and*`. Code is always innermost.
                func runLength(_ format: InlineFormat) -> Int {
                    var j = index
                    while j < chars.count, chars[j].formats & format.bit != 0 { j += 1 }
                    return format == .code ? -1 : j - index
                }
                let opening = order.filter { f in wanted.contains(f) && !stack.contains(where: { $0.format == f }) }
                    .sorted { runLength($0) > runLength($1) }
                for format in opening {
                    let m = marker(for: format, from: index)
                    var open = m, close = m.hasPrefix("<") ? "</" + m.dropFirst() : m
                    if format == .code {
                        // Code that starts or ends with a backtick needs a space inside its syntax there.
                        var last = index
                        while last + 1 < chars.count, chars[last + 1].formats & InlineFormat.code.bit != 0 { last += 1 }
                        if char.unit == 0x60 || chars[last].unit == 0x60 { open = m + " "; close = " " + m }
                    }
                    out += open
                    stack.append((format, close))
                }
                if char.isSelected, selStart == nil { selStart = length() }
                out += String(utf16CodeUnits: [char.unit], count: 1)
                if char.isSelected { selEnd = length() }
            }
            while let top = stack.popLast() { out += top.marker }
            let start = region.location + (selStart ?? 0)
            let end = region.location + (selEnd ?? selStart ?? 0)
            return (out, NSRange(location: start, length: max(end - start, 0)))
        }

        /// Whether the edited text, parsed again, gives every character of the region the formats it should have.
        func readsBack(_ edit: Edit, in text: String) -> Bool {
            let edited = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
            let spans = MarkdownSpanParser.spans(in: edited)
            let newRegion = NSRange(location: edit.range.location, length: (edit.replacement as NSString).length)
            let check = Document(text: edited, spans: spans, selection: newRegion)
            guard let check else { return false }
            let visible = check.chars.filter { NSLocationInRange($0.source, newRegion) }
            guard visible.count == chars.count else { return false }
            return zip(visible, chars).allSatisfy { $0.unit == $1.unit && $0.formats == $1.formats }
        }
    }
}

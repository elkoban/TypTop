import Foundation

/// A link as the link editor sees it: its text, where it goes, and how it is written in the Markdown.
///
/// The ways a link can be written:
/// - inline: `[text](https://example.com)`, or `[text](#a-heading)` for a heading in the same document;
/// - reference: `[text][label]`, with the address on a line of its own elsewhere: `[label]: https://example.com`
///   (also `[text][]` and `[text]`, where the text is the label);
/// - autolink: `<https://example.com>`, the address shown as it is (a bare address is one too).
public struct LinkMarkup: Equatable, Sendable {
    public enum Style: String, CaseIterable, Sendable {
        case inline, reference, autolink
    }

    public var text: String
    public var destination: String
    /// The tooltip title (`[text](url "title")`), kept as it was.
    public var title: String?
    public var style: Style
    /// The reference label (`[text][label]`); for other styles, the one it would get.
    public var label: String

    public init(text: String, destination: String, title: String? = nil, style: Style, label: String = "") {
        self.text = text
        self.destination = destination
        self.title = title
        self.style = style
        self.label = label
    }

    /// Whether the address can be written as an autolink (`<…>` needs a scheme, and the text is the address).
    public static func canBeAutolink(_ destination: String) -> Bool {
        let d = destination.trimmingCharacters(in: .whitespaces)
        guard !d.isEmpty, !d.contains(" "), !d.contains("<"), !d.contains(">") else { return false }
        return d.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]{1,31}:"#, options: .regularExpression) != nil
    }

    /// The web address that `destination` is when it was written without `https://` (`example.com/docs`,
    /// `www.example.com`), or nil when it isn't one: it has a scheme, it's a heading or a path (`notes.md`,
    /// `../docs/setup.md`, `/Users/…`), or it ends in a file extension rather than a domain.
    public static func webAddress(for destination: String) -> String? {
        let d = destination.trimmingCharacters(in: .whitespaces)
        guard !d.isEmpty, !d.contains(" "), !d.contains("://"), !canBeAutolink(d),
              let first = d.first, !"#/~.\\".contains(first) else { return nil }
        if d.lowercased().hasPrefix("www.") { return "https://" + d }
        let host = d.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? d
        let parts = host.split(separator: ".")
        guard parts.count >= 2, let tld = parts.last.map(String.init), (2...24).contains(tld.count),
              tld.allSatisfy(\.isLetter), !fileExtensions.contains(tld.lowercased()) else { return nil }
        return "https://" + d
    }

    /// Extensions that make `name.ext` a file, not a domain (`readme.md`, not `example.com`).
    static let fileExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "txt", "text", "rtf", "html", "htm", "pdf", "png", "jpg", "jpeg",
        "gif", "svg", "webp", "heic", "tif", "tiff", "bmp", "ico", "json", "yaml", "yml", "xml", "csv", "tsv", "swift",
        "js", "ts", "css", "py", "rb", "sh", "zip", "gz", "tar", "dmg", "pkg", "doc", "docx", "xls", "xlsx", "ppt",
        "pptx", "key", "pages", "numbers", "mov", "mp4", "mp3", "wav", "m4a", "log", "plist", "toml", "ini", "conf",
    ]

    // MARK: Reading

    /// Reads a link from its Markdown (`source`, the whole link), looking up a reference's address in `document`.
    public static func parse(_ source: String, in document: String) -> LinkMarkup? {
        let s = source as NSString
        guard s.length > 0 else { return nil }
        // Autolink, or a bare address.
        if s.hasPrefix("<"), s.hasSuffix(">"), s.length > 2 {
            let address = s.substring(with: NSRange(location: 1, length: s.length - 2))
            return LinkMarkup(text: address, destination: address, style: .autolink, label: defaultLabel(for: address))
        }
        guard s.hasPrefix("[") else {
            return LinkMarkup(text: source, destination: source, style: .autolink, label: defaultLabel(for: source))
        }
        guard let close = closingBracket(in: s, from: 0) else { return nil }
        let text = s.substring(with: NSRange(location: 1, length: close - 1))
        let rest = s.substring(from: close + 1)
        if rest.hasPrefix("(") && rest.hasSuffix(")") {
            let inner = String(rest.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            let (destination, title) = splitDestination(inner)
            return LinkMarkup(text: text, destination: destination, title: title, style: .inline, label: defaultLabel(for: text))
        }
        var label = text
        if rest.hasPrefix("[") && rest.hasSuffix("]") {
            let inner = String(rest.dropFirst().dropLast())
            if !inner.trimmingCharacters(in: .whitespaces).isEmpty { label = inner }
        } else if !rest.isEmpty {
            return nil
        }
        let definition = definitions(in: document).first { normalized($0.label) == normalized(label) }
        return LinkMarkup(text: text, destination: definition?.destination ?? "", title: definition?.title,
                          style: .reference, label: label)
    }

    /// The bracket that closes the one at `start` (nested brackets and `\]` skipped).
    private static func closingBracket(in s: NSString, from start: Int) -> Int? {
        var depth = 0
        var i = start
        while i < s.length {
            let c = s.character(at: i)
            if c == 0x5C { i += 2; continue } // backslash
            if c == 0x5B { depth += 1 }
            if c == 0x5D { depth -= 1; if depth == 0 { return i } }
            i += 1
        }
        return nil
    }

    /// `url "title"`, `<url with spaces> 'title'` → the address and the title.
    static func splitDestination(_ inner: String) -> (String, String?) {
        var destination = inner
        var title: String?
        if let m = inner.range(of: #"\s+("[^"]*"|'[^']*'|\([^)]*\))$"#, options: .regularExpression) {
            let quoted = inner[m].trimmingCharacters(in: .whitespaces)
            title = String(quoted.dropFirst().dropLast())
            destination = String(inner[..<m.lowerBound])
        }
        destination = destination.trimmingCharacters(in: .whitespaces)
        if destination.hasPrefix("<"), destination.hasSuffix(">") { destination = String(destination.dropFirst().dropLast()) }
        return (destination, title)
    }

    // MARK: Writing

    /// The link's own Markdown, in its style. (A reference's address goes in its definition, see `edits`.)
    public var markdown: String {
        switch style {
        case .autolink:
            return "<\(destination)>"
        case .reference:
            return Self.normalized(label) == Self.normalized(text) ? "[\(text)][]" : "[\(text)][\(label)]"
        case .inline:
            return "[\(text)](\(Self.writtenDestination(destination))\(titleSuffix))"
        }
    }

    private var titleSuffix: String {
        guard let title, !title.isEmpty else { return "" }
        return title.contains("\"") ? " '\(title)'" : " \"\(title)\""
    }

    /// An address with spaces (or nothing) goes in `<…>`.
    static func writtenDestination(_ destination: String) -> String {
        destination.isEmpty || destination.contains(" ") ? "<\(destination)>" : destination
    }

    /// The definition line of a reference: `[label]: address "title"`.
    public var definitionLine: String {
        "[\(label)]: \(Self.writtenDestination(destination))\(titleSuffix)"
    }

    // MARK: Reference definitions

    public struct Definition: Equatable, Sendable {
        public var label: String
        public var destination: String
        public var title: String?
        /// The whole line, with its line break.
        public var lineRange: NSRange
    }

    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"(?m)^ {0,3}\[([^\]\n]+)\]:[ \t]*(<[^>\n]*>|\S+)(?:[ \t]+("[^"\n]*"|'[^'\n]*'|\([^)\n]*\)))?[ \t]*$"#)

    /// The reference definitions in a document (`[label]: address`), not counting any inside code blocks.
    public static func definitions(in document: String) -> [Definition] {
        let ns = document as NSString
        let code = MarkdownSpanParser.spans(in: document).filter { if case .codeBlock = $0.kind { true } else { false } }.map(\.range)
        return definitionPattern.matches(in: document, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard !code.contains(where: { NSLocationInRange(m.range.location, $0) }) else { return nil }
            var destination = ns.substring(with: m.range(at: 2))
            if destination.hasPrefix("<") { destination = String(destination.dropFirst().dropLast()) }
            let title = m.range(at: 3).location == NSNotFound ? nil : String(ns.substring(with: m.range(at: 3)).dropFirst().dropLast())
            return Definition(label: ns.substring(with: m.range(at: 1)), destination: destination, title: title,
                              lineRange: ns.lineRange(for: m.range))
        }
    }

    /// Labels match ignoring case and runs of spaces.
    public static func normalized(_ label: String) -> String {
        label.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A label for a new reference: the link's text, made simple (lower case; no brackets).
    public static func defaultLabel(for text: String) -> String {
        let simple = text.lowercased().replacingOccurrences(of: #"[\[\]\\]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return simple.isEmpty ? "link" : simple
    }

    /// A label not used by another definition (other than for `destination`): `label`, or `label 2`, `label 3`…
    public static func freeLabel(_ label: String, for destination: String, in document: String) -> String {
        let taken = definitions(in: document)
        var candidate = label
        var n = 2
        while let d = taken.first(where: { normalized($0.label) == normalized(candidate) }), d.destination != destination {
            candidate = "\(label) \(n)"
            n += 1
        }
        return candidate
    }

    // MARK: Changing the document

    /// The changes to `document` that turn the link at `range` (written as `old`) into `new`, last first (so each
    /// range is still right when the ones after it were made):
    /// - the link itself is rewritten;
    /// - a reference gets its definition: changed if there is one (every link using the label then goes to the new
    ///   address), or added at the end of the document;
    /// - a definition that only this link used goes when the link stops using it.
    public static func edits(replacing range: NSRange, old: LinkMarkup?, with new: LinkMarkup,
                             in document: String) -> [(range: NSRange, text: String)] {
        let ns = document as NSString
        var edits: [(range: NSRange, text: String)] = [(range, new.markdown)]
        let definitions = definitions(in: document)
        if new.style == .reference {
            if let existing = definitions.first(where: { normalized($0.label) == normalized(new.label) }) {
                if existing.destination != new.destination || existing.title != new.title {
                    let ending = ns.substring(with: existing.lineRange).hasSuffix("\n") ? "\n" : ""
                    edits.append((existing.lineRange, new.definitionLine + ending))
                }
            } else {
                // At the end, after a blank line (unless the last line is a definition already).
                var insertion = ""
                let trimmed = document.trimmingCharacters(in: .whitespacesAndNewlines)
                let lastLine = trimmed.components(separatedBy: "\n").last ?? ""
                let endsWithDefinition = definitionPattern.firstMatch(in: lastLine, range: NSRange(location: 0, length: (lastLine as NSString).length)) != nil
                if !document.hasSuffix("\n") && !document.isEmpty { insertion += "\n" }
                if !trimmed.isEmpty && !endsWithDefinition && !document.hasSuffix("\n\n") { insertion += "\n" }
                insertion += new.definitionLine + "\n"
                edits.append((NSRange(location: ns.length, length: 0), insertion))
            }
        }
        if let old, old.style == .reference,
           new.style != .reference || normalized(new.label) != normalized(old.label),
           let definition = definitions.first(where: { normalized($0.label) == normalized(old.label) }),
           !isLabelUsed(old.label, in: document, apartFrom: range) {
            edits.append((definition.lineRange, ""))
        }
        return edits.sorted { $0.range.location > $1.range.location }
    }

    /// Whether another link than the one at `apartFrom` uses `label` (`[x][label]`, `[label][]` or `[label]`).
    static func isLabelUsed(_ label: String, in document: String, apartFrom range: NSRange) -> Bool {
        let spans = MarkdownSpanParser.spans(in: document)
        let ns = document as NSString
        for span in spans {
            guard case .link = span.kind, span.range != range, NSMaxRange(span.range) <= ns.length else { continue }
            let source = ns.substring(with: span.range)
            guard let link = parse(source, in: ""), link.style == .reference else { continue }
            if normalized(link.label) == normalized(label) { return true }
        }
        return false
    }
}

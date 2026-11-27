import Foundation

/// The HTML that READMEs commonly use, read well enough to show it formatted: headings and paragraphs (optionally
/// centred or right-aligned), pictures with a width, bold, italic, code, links, line breaks and comments.
///
/// A block that uses any other tag is not read (`parse` returns `nil`) and stays plain source: better than a guess.
public struct HTMLBlockLayout: Equatable, Sendable {
    public enum Alignment: String, Equatable, Sendable { case left, center, right }

    public struct Heading: Equatable, Sendable { public var range: NSRange; public var level: Int }
    public struct Aligned: Equatable, Sendable { public var range: NSRange; public var alignment: Alignment }
    public struct Link: Equatable, Sendable { public var range: NSRange; public var href: String }
    public struct Image: Equatable, Sendable {
        /// The whole `<img …>` tag.
        public var tag: NSRange
        public var source: String
        public var width: Double?
        public var height: Double?
        public var alt: String?
        public var alignment: Alignment
    }

    /// Every tag and comment: hidden when the block is shown formatted.
    public var tags: [NSRange] = []
    public var headings: [Heading] = []
    public var aligned: [Aligned] = []
    public var bold: [NSRange] = []
    public var italic: [NSRange] = []
    public var code: [NSRange] = []
    public var links: [Link] = []
    public var images: [Image] = []

    static let elements: Set<String> = ["p", "div", "center", "h1", "h2", "h3", "h4", "h5", "h6",
                                        "b", "strong", "i", "em", "code", "a", "span", "img", "br"]
    static let voidElements: Set<String> = ["img", "br"]

    private static let tagPattern = try! NSRegularExpression(pattern: #"<!--[\s\S]*?-->|<(/?)([A-Za-z][A-Za-z0-9]*)\b((?:[^>"']|"[^"]*"|'[^']*')*)>"#)
    private static let attributePattern = try! NSRegularExpression(pattern: #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>/]+))"#)

    /// Reads the HTML block at `block` in `text`, or `nil` if it uses tags this doesn't know or isn't well formed.
    public static func parse(_ text: NSString, block: NSRange) -> HTMLBlockLayout? {
        var layout = HTMLBlockLayout()
        struct Open { var name: String; var contentStart: Int; var attributes: [String: String] }
        var stack: [Open] = []
        let matches = tagPattern.matches(in: text as String, range: block)
        guard !matches.isEmpty else { return nil }

        func alignment(of open: Open) -> Alignment? {
            if open.name == "center" { return .center }
            return open.attributes["align"].flatMap { Alignment(rawValue: $0.lowercased()) }
        }
        func currentAlignment() -> Alignment {
            stack.reversed().lazy.compactMap(alignment(of:)).first ?? .left
        }

        for match in matches {
            let whole = match.range
            layout.tags.append(whole)
            guard match.range(at: 2).location != NSNotFound else { continue } // a comment
            let name = text.substring(with: match.range(at: 2)).lowercased()
            guard elements.contains(name) else { return nil }
            let closing = match.range(at: 1).length > 0
            let attributeText = match.range(at: 3).location == NSNotFound ? "" : text.substring(with: match.range(at: 3))
            if closing {
                guard let index = stack.lastIndex(where: { $0.name == name }), index == stack.count - 1 else { return nil }
                let open = stack.removeLast()
                let content = NSRange(location: open.contentStart, length: max(whole.location - open.contentStart, 0))
                switch name {
                case "h1", "h2", "h3", "h4", "h5", "h6": layout.headings.append(Heading(range: content, level: Int(name.dropFirst()) ?? 1))
                case "b", "strong": layout.bold.append(content)
                case "i", "em": layout.italic.append(content)
                case "code": layout.code.append(content)
                case "a": if let href = open.attributes["href"] { layout.links.append(Link(range: content, href: href)) }
                default: break
                }
                if let a = alignment(of: open) { layout.aligned.append(Aligned(range: content, alignment: a)) }
                continue
            }
            let attributes = Self.attributes(in: attributeText)
            if name == "img" {
                guard let source = attributes["src"], !source.isEmpty else { continue }
                layout.images.append(Image(tag: whole, source: source, width: number(attributes["width"]), height: number(attributes["height"]),
                                           alt: attributes["alt"], alignment: attributes["align"].flatMap { Alignment(rawValue: $0.lowercased()) } ?? currentAlignment()))
                continue
            }
            if voidElements.contains(name) || attributeText.hasSuffix("/") { continue }
            stack.append(Open(name: name, contentStart: NSMaxRange(whole), attributes: attributes))
        }
        // An element left open runs to the end of the block (GitHub is forgiving about that, so this is too).
        while let open = stack.popLast() {
            let content = NSRange(location: open.contentStart, length: max(NSMaxRange(block) - open.contentStart, 0))
            if let a = alignment(of: open) { layout.aligned.append(Aligned(range: content, alignment: a)) }
            if open.name.count == 2, open.name.hasPrefix("h"), let level = Int(open.name.dropFirst()) {
                layout.headings.append(Heading(range: content, level: level))
            }
        }
        return layout
    }

    static func attributes(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        let ns = text as NSString
        for m in attributePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            let value = [2, 3, 4].lazy.map { m.range(at: $0) }.first { $0.location != NSNotFound }.map(ns.substring(with:)) ?? ""
            result[name] = value
        }
        return result
    }

    /// `128` or `128px`; a percentage or anything else isn't a size this uses.
    private static func number(_ value: String?) -> Double? {
        guard var v = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        if v.hasSuffix("px") { v.removeLast(2) }
        return Double(v).flatMap { $0 > 0 ? $0 : nil }
    }
}

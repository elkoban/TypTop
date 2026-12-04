import Foundation

/// One formatted element found in the Markdown source, with everything needed to style it
/// live: where it is, which characters are syntax ("markers"), and whether those markers
/// should disappear when the cursor is elsewhere.
///
/// All ranges are UTF-16 `NSRange`s into the source text, so they can be used directly
/// with `NSTextStorage` / `NSTextView`.
public struct MarkdownSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case emphasis
        case strong
        case strikethrough
        /// `==text==`: highlighted. TypTop's own syntax (see `MarkdownSpanParser.customSyntax`), as in Bear and Obsidian.
        case highlight
        /// `<ins>text</ins>` or `<u>text</u>`: underlined. The tags are the markers.
        case underline
        case inlineCode
        /// `<kbd>…</kbd>`: a key or keyboard shortcut. The two tags are the markers.
        case keyboard
        /// `<sub>…</sub>` and `<sup>…</sup>` (with TypTop's own syntax on, also `~…~` and `^…^`): lowered or raised,
        /// smaller text (as GitHub shows them). The tags (or `~`, `^`) are the markers.
        case `subscript`, superscript
        /// `\*`: a backslash escape. The span is the backslash and the character after it; the backslash is the first marker
        /// (hidden), and the second marker is empty, at the end.
        case escape
        /// An empty HTML anchor inside text (`<a name="top"></a>`), there only as a link target. Invisible: its two
        /// tags are the markers.
        case anchor
        /// An SVG pasted into the text (whole lines, `<svg>` through `</svg>`). The editor draws it.
        case svg
        /// A block of HTML (whole lines). The editor shows the HTML it understands formatted (see `HTMLBlockLayout`).
        case htmlBlock
        case link(destination: String?)
        case image(destination: String?)
        case blockQuote
        /// A paragraph: lines of text that belong together (no blank line between them). Its lines are spaced like the
        /// lines of a wrapped line, not like paragraphs.
        case paragraph
        /// The `\` at the end of a line that breaks it inside its paragraph (a hard line break). It is the marker.
        case hardBreak
        /// The `[!NOTE]` that makes a quote a GitHub callout (alert): note, tip, important, warning or caution, lower
        /// case. The range is the `[!…]` itself, which is the marker: shown as a title (icon and name) when hidden.
        case callout(type: String)
        case codeBlock(language: String?)
        case listItem(ordered: Bool)
        case thematicBreak
        /// A pipe table (whole lines, last line break excluded). The editor draws it as a grid and edits its cells.
        case table
        /// A toggle (`<details>` with a `<summary>`); see `DetailsInfo`, which reads the markers.
        case details(open: Bool)
        /// `[^label]` with a note for it (`[^label]: …`): a footnote. The `[^` and `]` are the markers.
        case footnoteReference(label: String)
        /// The start of a footnote's note, `[^label]: `, at the start of a line. The `[^` and `]: ` are the markers.
        case footnoteDefinition(label: String)
        /// A line of a definition list (`: text`). The first marker is the `: `, always hidden.
        case definition
        /// The `[ ]` / `[x]` of a task list item (the last three characters of `range`; the bullet before them is the marker, hidden like other syntax).
        case taskCheckbox(checked: Bool)
        /// The `-`, `*` or `+` of a plain bullet item (one character), drawn as a bullet point.
        case bulletMarker
        /// The number and delimiter (`1.`, `10)`) of an ordered item. `list` identifies the list it
        /// belongs to (where it starts in the text), so a list's numbers can be aligned together.
        case orderedMarker(list: Int)
    }

    public var kind: Kind
    /// The whole element, syntax included (e.g. `**bold**`).
    public var range: NSRange
    /// Syntax characters (e.g. the two `**` pairs, or `# ` of a heading).
    public var markers: [NSRange]
    /// When `true`, markers are hidden unless the selection touches `range` (live preview).
    /// When `false`, markers always stay visible but are styled as syntax (list bullets, fences…).
    public var hidesMarkers: Bool

    public init(kind: Kind, range: NSRange, markers: [NSRange], hidesMarkers: Bool) {
        self.kind = kind
        self.range = range
        self.markers = markers
        self.hidesMarkers = hidesMarkers
    }

    /// The same element `delta` characters further on (its ranges, markers and list identity moved along).
    public func shifted(by delta: Int) -> MarkdownSpan {
        guard delta != 0 else { return self }
        var span = self
        span.range.location += delta
        span.markers = markers.map { NSRange(location: $0.location + delta, length: $0.length) }
        if case .orderedMarker(let list) = kind { span.kind = .orderedMarker(list: list + delta) }
        return span
    }

    public var isBlock: Bool {
        switch kind {
        case .heading, .blockQuote, .codeBlock, .listItem, .thematicBreak, .table, .details, .htmlBlock, .paragraph: true
        default: false
        }
    }

    /// Whether the cursor/selection is "inside" this element, so its markers should be revealed.
    /// Touching either edge counts: a cursor right after `*word*` still shows the asterisks.
    public func isActive(for selection: NSRange) -> Bool {
        let start = range.location
        let end = range.location + range.length
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        return selStart <= end && selEnd >= start
    }
}

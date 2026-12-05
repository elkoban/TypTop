import AppKit
import TypTopCore

extension NSAttributedString.Key {
    /// Marks syntax characters that are currently collapsed (drawn as nothing, zero width).
    /// The layout manager delegate turns these into null glyphs; the text itself is untouched.
    static let typtopHidden = NSAttributedString.Key("TypTopHiddenMarker")
    /// Extra space (CGFloat) above the first line of a paragraph, added by the layout manager delegate.
    static let typtopSpaceBefore = NSAttributedString.Key("TypTopSpaceBefore")
    /// Marks the `[ ]` / `[x]` characters of a task list item. Value: `Bool` (checked). The text
    /// stays in the document but is drawn invisible; `CheckboxLayoutManager` paints a real checkbox over it.
    /// The one-character marker (`-`, `*`, `+`) of a bullet item, drawn as a bullet point by `CheckboxLayoutManager`.
    static let typtopBullet = NSAttributedString.Key("TypTopBullet")
    /// On the last character of an ATX heading's collapsed `## `: the heading level (Int). Marks where the
    /// heading's "H2" label belongs; the label is painted in the margin (see `HeadingLabelOverlay`) while the
    /// cursor is on the heading (`typtopHeadingActive`) or the pointer is over it.
    static let typtopHeadingLabel = NSAttributedString.Key("TypTopHeadingLabel")
    /// Next to `typtopHeadingLabel`, when the cursor is on that heading.
    static let typtopHeadingActive = NSAttributedString.Key("TypTopHeadingActive")
    /// Marks inline code (the whole span, backticks included). The box behind it is painted by
    /// `CheckboxLayoutManager` instead of being a plain background colour, so it can have padding and rounded corners.
    static let typtopInlineCodeBox = NSAttributedString.Key("TypTopInlineCodeBox")
    /// The text of a `<kbd>` element: drawn with an outlined box, like inline code without the fill.
    static let typtopKeyboardBox = NSAttributedString.Key("TypTopKeyboardBox")
    /// On a code block that has a language (the `swift` of ```swift): the language, shown as a label in the box.
    static let typtopCodeLanguage = NSAttributedString.Key("TypTopCodeLanguage")
    /// On every line of a block quote: how many quotes deep it is (Int). A bar is drawn left of those lines.
    static let typtopQuoteLevel = NSAttributedString.Key("TypTopQuoteLevel")
    /// A blank line between blocks, and how it is shown (see `BlankLine`).
    static let typtopBlankLine = NSAttributedString.Key("TypTopBlankLine")
    /// The lines of a GitHub callout (a quote that starts with `[!NOTE]`…): its type, which gives the bar its colour.
    static let typtopCallout = NSAttributedString.Key("TypTopCallout")
    /// A callout's `[!NOTE]`: while hidden, its title (icon and name) is drawn in its place.
    static let typtopCalloutTitle = NSAttributedString.Key("TypTopCalloutTitle")
    /// Marks a horizontal rule's collapsed `---`; a line is painted across the page on its line.
    static let typtopThematicBreak = NSAttributedString.Key("TypTopThematicBreak")
    /// Marks a collapsed fence line (with its line break) of a code block, so the box can leave it out.
    static let typtopFenceLine = NSAttributedString.Key("TypTopFenceLine")
    /// On the line of a picture that stands alone (String: the key of its image). The picture is drawn on that line.
    static let typtopImageLine = NSAttributedString.Key("TypTopImageLine")
    /// With `typtopImageLine`, from HTML (`<img width=…>` in a centred `<p>`): the size and alignment the picture asks for.
    static let typtopImageLayout = NSAttributedString.Key("TypTopImageLayout")
    /// On the last character of an image inside a line of text (a badge): the key of the picture drawn there. The rest
    /// of the image's syntax is hidden and this character is as wide as the picture.
    static let typtopInlineImage = NSAttributedString.Key("TypTopInlineImage")
    /// On a line break between two lines that hold nothing but pictures: it acts as a space, so a row of badges
    /// written one per line sits on one line, as on GitHub.
    static let typtopSoftBreak = NSAttributedString.Key("TypTopSoftBreak")
    /// On a toggle's summary line (Bool: whether it is open). A chevron is drawn at its left.
    static let typtopSummary = NSAttributedString.Key("TypTopSummary")
    /// Highlighted text (`==text==`): a highlighter stroke is drawn behind it.
    static let typtopHighlight = NSAttributedString.Key("TypTopHighlight")
    /// The details of an open toggle: a line is drawn beside them.
    static let typtopToggleBody = NSAttributedString.Key("TypTopToggleBody")
    /// On the first line of a table (Int: which table). The layout manager gives that line the table's whole height.
    static let typtopTableLine = NSAttributedString.Key("TypTopTableLine")
    /// Marks a code block (fences included). The box is painted by `CheckboxLayoutManager`.
    static let typtopCodeBlock = NSAttributedString.Key("TypTopCodeBlock")
    static let typtopCheckbox = NSAttributedString.Key("TypTopCheckbox")
}

/// Applies live-preview formatting to an `NSTextStorage` holding raw Markdown.
///
/// The text storage always contains the exact Markdown source (that's what gets saved).
/// Formatting is only attributes: fonts, colours, and a "hidden" flag on syntax markers
/// (`#`, `*`, `` ` `` …) of elements the cursor is not in. Moving the cursor into an element
/// reveals its markers so they can be edited or deleted.
@MainActor
final class LiveMarkdownStyler {
    enum Style { case formatted, source }

    var style: Style = .formatted
    /// Preview: formatted like `.formatted`, but nothing can be edited, so syntax markers stay
    /// hidden wherever the selection is, and links are clickable (`.link` attributes).
    var readOnly = false
    /// When set, no element is treated as "under the cursor". Used right after a document opens,
    /// where the cursor sits at the start only because it has to be somewhere.
    var suppressReveal = false
    /// Width of the widest number of each ordered list (key: where the list starts).
    private var orderedWidths: [Int: CGFloat] = [:]
    /// A fenced code block as the styler sees it. The fence lines (and their line breaks) are collapsed; the
    /// cursor never rests in them.
    struct CodeBlock: Equatable {
        /// The whole block, fences included.
        var range: NSRange
        /// The opening fence line with its line break, when it is collapsed (it isn't while it is still being typed).
        var opening: NSRange?
        /// The closing fence line with its line break (if any).
        var closing: NSRange?
        /// Whether the closing fence line ends with a line break (it doesn't at the very end of the text).
        var closingHasLineBreak = false
        /// A closed block with nothing between the fences. Its closing fence line then stands in for the one line
        /// of code (kept visible as an empty box), and the cursor may rest at the start of it.
        var isEmpty: Bool {
            guard let opening, let closing else { return false }
            return NSMaxRange(opening) == closing.location
        }
        /// The block as a unit: from the start of the opening fence line to the end of the closing one.
        var fullRange: NSRange {
            let start = opening?.location ?? range.location
            let end = closing.map(NSMaxRange) ?? NSMaxRange(range)
            return NSRange(location: start, length: max(0, end - start))
        }
        /// The text between the fences.
        var content: NSRange {
            let start = opening.map(NSMaxRange) ?? range.location
            let end = closing?.location ?? NSMaxRange(range)
            return NSRange(location: start, length: max(0, end - start))
        }
    }
    private(set) var codeBlocks: [CodeBlock] = []

    /// A pipe table as the styler sees it. Its source lines are collapsed; a table view draws it and edits its cells.
    struct TableBlock: Equatable {
        /// From the start of the first line to the end of the last (its line break excluded).
        var range: NSRange
        /// The table as a unit: `range` and the line break after it, if there is one.
        var fullRange: NSRange
        var model: TableModel
    }
    private(set) var tables: [TableBlock] = []
    /// The toggles (`<details>`) of the text, outermost first. A closed one hides its body.
    private(set) var toggles: [DetailsInfo] = []
    /// The lines of horizontal rules: the line without its line break, and with it.
    private(set) var ruleLines: [(range: NSRange, fullRange: NSRange)] = []
    /// The blocks the cursor never rests in and that are selected as a whole: tables and horizontal rules.
    var atomicBlocks: [(range: NSRange, fullRange: NSRange)] { tables.map { ($0.range, $0.fullRange) } + ruleLines }
    /// Room for the chevron before a summary's text.
    static let toggleIndent: CGFloat = 22
    /// How far a definition is indented under its term.
    static let definitionIndent: CGFloat = 22

    func isSpanActive(_ index: Int) -> Bool { activeSpans.contains(index) }

    /// A toggle that is opening or closing, one frame of it: its body is shown shrunk to `progress` (0: no height, and
    /// invisible; 1: all of it). `key` is where the toggle's `<details>` line starts. While it closes, its text still says
    /// "open"; the chevron already points right.
    struct ToggleAnimation: Equatable {
        var key: Int
        var progress: CGFloat
        var closing: Bool
    }
    var toggleAnimation: ToggleAnimation?

    /// Finds the picture for an image's destination (and asks for it if it isn't loaded yet): the key of the picture
    /// to draw, or `nil` when it isn't there (yet), in which case the image stays as text.
    var imageKey: ((String) -> String?)?
    /// The loaded picture for a key from `imageKey`.
    var imageForKey: ((String) -> NSImage?)? = { EditorImages.shared.image(forKey: $0) }
    /// How tall a picture inside a line of text may be: the height of a line, so badges sit in the text.
    var inlineImageHeight: CGFloat { max(20, (bodySize * 1.25).rounded()) }
    /// The pictures standing alone on a line: their span, and that line. The text is hidden unless the cursor is on it.
    private var blockImages: [(span: Int, line: NSRange)] = []
    private var editingImages: Set<Int> = []
    /// The HTML blocks the cursor is in: they show their source instead of being formatted.
    private var editingHTML: Set<Int> = []
    /// The pictures inside lines of text (badges) the cursor is on, or on their link: they show their source.
    private var editingInline: Set<Int> = []
    /// Whether the last restyle drew any picture inside a line (only then can lines of pictures run together).
    private var hasInlineImages = false

    private(set) var spans: [MarkdownSpan] = []
    private var activeSpans: Set<Int> = []
    /// UTF-16 length of the text `spans` were parsed from. If the storage no longer has this
    /// length (e.g. its whole text was just replaced by another document), the spans are stale
    /// and must not be applied: their ranges may lie past the end of the new text.
    private var spannedLength: Int?
    /// Length of the text the current spans describe (nil if they're stale).
    var spansLength: Int? { spannedLength }

    // MARK: Theme (one place to tweak; becomes user-configurable later)

    var bodySize: CGFloat = 16
    var sourceSize: CGFloat = 14
    private let headingScale: [CGFloat] = [2.5, 2.0, 1.5, 1.25, 1.0, 0.875] // H1...H6, relative to the body size (rem)

    private var bodyFont: NSFont { Typography.font(ofSize: bodySize) }

    /// Overrides the app-wide spacing step (for tests); `nil` follows `Typography.spacingStep`.
    var spacingStepOverride: Int?
    /// The spacing of formatted text relative to the default: 1 at step 3.
    private var spacing: CGFloat { Typography.spacingScale(forStep: spacingStepOverride ?? Typography.spacingStep) }

    private var baseParagraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        // The line height is 1.25 times the font's at the default step; the extra 0.25 grows or shrinks with the step.
        p.lineHeightMultiple = style == .formatted ? 1 + 0.25 * spacing : 1.15
        p.paragraphSpacing = style == .formatted ? 4 * spacing : 0
        return p
    }

    /// What new text is typed with: the base attributes, spaced like a line of a paragraph (see `applyParagraphLines`),
    /// so the empty last line doesn't lose a gap when its first letter is typed.
    var typingAttributes: [NSAttributedString.Key: Any] {
        var attributes = baseAttributes
        if style == .formatted {
            let paragraph = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            paragraph.paragraphSpacing = 0
            attributes[.paragraphStyle] = paragraph
        }
        return attributes
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: style == .formatted ? bodyFont : Typography.monoFont(ofSize: sourceSize),
            .foregroundColor: style == .formatted ? Palette.bodyNS : Palette.primaryNS,
            .paragraphStyle: baseParagraph,
        ]
    }

    static let markerSide: CGFloat = 18
    static let markerFont: NSFont = {
        let probe = NSFont.monospacedSystemFont(ofSize: 100, weight: .regular)
        let advance = ("0" as NSString).size(withAttributes: [.font: probe]).width / 100
        return NSFont.monospacedSystemFont(ofSize: markerSide / 3 / advance, weight: .regular)
    }()

    /// Where the text of every list item starts (bullets, checkboxes and numbered lists alike):
    /// room for a two-digit number and its dot, then a space.
    private var listTextIndent: CGFloat {
        ("00." as NSString).size(withAttributes: [.font: bodyFont]).width + (" " as NSString).size(withAttributes: [.font: bodyFont]).width
    }

    /// A code block: space between the edge of the box and its text (left and right), room above and below the
    /// text inside the box, and the gap between the box and the text around it.
    static let codeBlockPaddingX: CGFloat = 14
    static let codeBlockPaddingY: CGFloat = 10
    static let codeBlockMargin: CGFloat = 12
    /// How round the corners of a code block's box are.
    static let codeBlockCornerRadius: CGFloat = 16
    /// Room above the code in a box that has a language label.
    static let codeBlockLanguagePaddingTop: CGFloat = 30
    static let codeBlockLanguageFontSize: CGFloat = 11

    /// Space between the edge of an inline code box and its text, left and right, and the extra height above and
    /// below the text (points).
    static let inlineCodePaddingX: CGFloat = 2
    /// The same for a `<kbd>` box.
    static let keyboardPaddingX: CGFloat = 5
    static let inlineCodePaddingY: CGFloat = 1

    /// How far each level of block quote moves its text to the right (the bar is drawn in the space left of it).
    static let quoteIndent: CGFloat = 16

    /// Where the `>` markers of the block quote(s) on the line holding `location` end, or `nil` when the line is not
    /// inside a quote that marks it (a line of lazy continuation has no marker).
    func quotePrefixEnd(ofParagraphContaining location: Int, in text: NSString) -> Int? {
        guard location <= text.length, spannedLength == text.length else { return nil }
        let paragraph = text.paragraphRange(for: NSRange(location: min(location, text.length), length: 0))
        var end: Int?
        for span in spans where span.kind == .blockQuote {
            for marker in span.markers where marker.location >= paragraph.location && marker.location < NSMaxRange(paragraph) {
                end = max(end ?? 0, NSMaxRange(marker))
            }
        }
        return end
    }

    /// Gives every line of a block quote its level (how many quotes it is in): each level moves the text over, and a
    /// bar is drawn left of it by `CheckboxLayoutManager`. Done after the elements inside the quote have been styled,
    /// so a heading or list inside it keeps its own layout and only moves over.
    private func applyQuoteLayout(_ storage: NSTextStorage, in region: NSRange? = nil) {
        let text = storage.string as NSString
        var levels: [Int: Int] = [:]
        for span in spans where span.kind == .blockQuote && NSMaxRange(span.range) <= text.length
            && region.map({ NSLocationInRange(span.range.location, $0) }) ?? true {
            var location = text.paragraphRange(for: NSRange(location: span.range.location, length: 0)).location
            while location < NSMaxRange(span.range), location < text.length {
                levels[location, default: 0] += 1
                location = NSMaxRange(text.paragraphRange(for: NSRange(location: location, length: 0)))
            }
        }
        // A callout's lines carry its type (for the bar and box), its `[!NOTE]` the title.
        for span in spans where NSMaxRange(span.range) <= text.length {
            guard case .callout(let type) = span.kind,
                  let quote = spans.first(where: { $0.kind == .blockQuote && NSLocationInRange(span.range.location, $0.range) }) else { continue }
            storage.addAttribute(.typtopCallout, value: type, range: text.paragraphRange(for: quote.range))
            storage.addAttribute(.typtopCalloutTitle, value: type, range: span.range)
        }
        for (start, level) in levels where start < storage.length {
            let paragraph = text.paragraphRange(for: NSRange(location: start, length: 0))
            storage.addAttribute(.typtopQuoteLevel, value: level, range: paragraph)
            let existing = (storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
            let style = existing.mutableCopy() as! NSMutableParagraphStyle
            style.firstLineHeadIndent += CGFloat(level) * Self.quoteIndent
            style.headIndent += CGFloat(level) * Self.quoteIndent
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        }
    }

    /// How a blank line shows in the formatted view. Paragraphs are kept apart by a gap, not an empty line: in a run of
    /// blank lines the first (and, with three or more, the last) is a gap; the others are slivers, except that the
    /// middle of three or more is an ordinary empty line, where a new paragraph is being written.
    enum BlankLine: Int { case gap, sliver, empty }

    /// The height of a paragraph gap.
    var paragraphGap: CGFloat { max(bodySize * spacing, 6) }

    /// Marks the blank lines (see `BlankLine`), in `region` (grown to whole runs of blank lines) or everywhere. Lines in
    /// code or HTML, and lines already collapsed (a closed toggle's body…), are left alone.
    private func markBlankLines(_ storage: NSTextStorage, in region: NSRange? = nil) {
        guard style == .formatted else { return }
        let text = storage.string as NSString
        let length = text.length
        func isBlank(_ line: NSRange) -> Bool {
            var i = line.location
            while i < NSMaxRange(line) {
                let c = text.character(at: i)
                if c != 0x20, c != 0x09, c != 0x0A, c != 0x0D { return false }
                i += 1
            }
            guard NSMaxRange(line) > line.location, text.character(at: NSMaxRange(line) - 1) == 0x0A else { return false } // (not the last line)
            if let p = storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle,
               p.maximumLineHeight == 1, p.minimumLineHeight == 1 { return false }
            return true
        }
        let excluded = spans.filter { span in
            switch span.kind { case .codeBlock, .htmlBlock, .table: true; default: false }
        }.map(\.range)
        // The lines to look at: the region's, grown by the runs of blank lines on either side.
        var start = region.map { text.lineRange(for: NSRange(location: min($0.location, length), length: 0)).location } ?? 0
        var end = region.map { min(NSMaxRange(text.lineRange(for: NSRange(location: min(NSMaxRange($0), length), length: 0))), length) } ?? length
        while start > 0 {
            let previous = text.lineRange(for: NSRange(location: start - 1, length: 0))
            guard isBlank(previous) else { break }
            start = previous.location
        }
        while end < length {
            let next = text.lineRange(for: NSRange(location: end, length: 0))
            guard isBlank(next) else { break }
            end = NSMaxRange(next)
        }
        // A toggle's summary line and its closing tag line: a blank line right after the one or before the other is
        // just an empty line (the body being written), not a gap.
        let toggleEdges = toggles.flatMap { d in
            [text.lineRange(for: NSRange(location: d.summaryLine.location, length: 0)), text.lineRange(for: NSRange(location: d.closingLine.location, length: 0))]
        }
        func isToggleEdge(_ location: Int) -> Bool {
            location >= 0 && location < length && toggleEdges.contains { NSLocationInRange(location, $0) }
        }
        var run: [NSRange] = []
        func finishRun() {
            let besideHidden = run.first.map { isToggleEdge($0.location - 1) } == true || run.last.map { isToggleEdge(NSMaxRange($0)) } == true
            for (i, line) in run.enumerated() {
                let kind: BlankLine = besideHidden ? .empty
                    : i == 0 || (run.count >= 3 && i == run.count - 1) ? .gap : run.count >= 3 ? .empty : .sliver
                storage.addAttribute(.typtopBlankLine, value: kind.rawValue, range: line)
            }
            run = []
        }
        var location = start
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(line) }
            if isBlank(line), !excluded.contains(where: { NSLocationInRange(line.location, $0) }) {
                run.append(line)
            } else {
                finishRun()
            }
            if NSMaxRange(line) <= location { break }
        }
        finishRun()
    }

    /// The lines of a paragraph are spaced like the lines of a wrapped line: no paragraph gap under any of them, the last
    /// included. Paragraphs are kept apart by the blank line between them (which keeps its gap). So starting a new line
    /// at the end of a paragraph moves nothing above it: the line was never "last" with a gap of its own. Done after the
    /// other layout, which builds on each line's style.
    private func applyParagraphLines(_ storage: NSTextStorage, in region: NSRange? = nil) {
        let text = storage.string as NSString
        let items = spans.compactMap { span -> NSRange? in if case .listItem = span.kind { return span.range }; return nil }
        for span in spans where span.kind == .paragraph && NSMaxRange(span.range) <= text.length
            && region.map({ NSIntersectionRange(span.range, $0).length > 0 || NSLocationInRange(span.range.location, $0) }) ?? true {
            // A list item's text keeps the gap under its last line: the items stay apart.
            let inItem = items.contains { NSLocationInRange(span.range.location, $0) }
            var location = span.range.location
            repeat {
                let line = text.paragraphRange(for: NSRange(location: location, length: 0))
                defer { location = NSMaxRange(line) }
                if inItem, NSMaxRange(line) >= NSMaxRange(span.range) { continue }
                let existing = (storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
                guard existing.paragraphSpacing != 0 else { continue }
                let style = existing.mutableCopy() as! NSMutableParagraphStyle
                style.paragraphSpacing = 0
                storage.addAttribute(.paragraphStyle, value: style, range: line)
            } while location < NSMaxRange(span.range)
        }
    }

    /// The lines of an open toggle's body line up with the summary's text: they move over by the chevron's room, on top
    /// of whatever indentation they have (a list in the body keeps its own). Done after the body has been styled.
    private func applyDetailsLayout(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        for d in toggles where d.isOpen && d.body.length > 0 && NSMaxRange(d.body) <= text.length {
            var location = d.body.location
            while location < NSMaxRange(d.body) {
                let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
                defer { location = NSMaxRange(paragraph) }
                let existing = (storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
                guard existing.maximumLineHeight != 1 || existing.minimumLineHeight != 1 else { continue } // a collapsed line
                let style = existing.mutableCopy() as! NSMutableParagraphStyle
                style.firstLineHeadIndent += Self.toggleIndent
                style.headIndent += Self.toggleIndent
                storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            }
        }
    }

    /// One frame of a toggle opening or closing: the lines of its body are squeezed to the animation's progress and faded
    /// with it, so the text below moves up or down as the body grows or shrinks.
    private func applyToggleAnimation(_ storage: NSTextStorage) {
        guard let animation = toggleAnimation, let d = toggles.first(where: { $0.openingLine.location == animation.key }),
              d.isOpen, d.body.length > 0 else { return }
        let text = storage.string as NSString
        guard NSMaxRange(d.body) <= text.length else { return }
        let p = min(max(animation.progress, 0), 1)
        var location = d.body.location
        while location < NSMaxRange(d.body) {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(paragraph) }
            let existing = (storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
            guard existing.maximumLineHeight != 1 || existing.minimumLineHeight != 1 else { continue } // a collapsed line
            let font = (storage.attribute(.font, at: paragraph.location, effectiveRange: nil) as? NSFont) ?? bodyFont
            let natural = (font.ascender - font.descender + font.leading) * max(existing.lineHeightMultiple, 1)
            let style = existing.mutableCopy() as! NSMutableParagraphStyle
            style.minimumLineHeight = max(natural * p, 0.5)
            style.maximumLineHeight = max(natural * p, 0.5)
            style.paragraphSpacing *= p
            style.paragraphSpacingBefore *= p
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            storage.enumerateAttribute(.foregroundColor, in: paragraph) { value, range, _ in
                let colour = (value as? NSColor) ?? Palette.bodyNS
                storage.addAttribute(.foregroundColor, value: colour.withAlphaComponent(colour.alphaComponent * p), range: range)
            }
        }
    }

    /// How far each level of list indentation moves a list item to the right. One level = one space typed
    /// before the bullet or number.
    static let listLevelIndent: CGFloat = 20

    /// The spaces directly before a list marker (its indentation), each widened to one level.
    /// Returns how far the item is shifted.
    private func indentLeadingSpaces(before marker: NSRange, in storage: NSTextStorage) -> CGFloat {
        let text = storage.string as NSString
        var start = marker.location
        // (Not the space after a quote's `>`: that belongs to the quote.)
        let floor = quotePrefixEnd(ofParagraphContaining: marker.location, in: text) ?? 0
        while start > floor, text.character(at: start - 1) == 0x20 { start -= 1 }
        let count = marker.location - start
        guard count > 0 else { return 0 }
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: bodyFont]).width
        storage.addAttribute(.kern, value: Self.listLevelIndent - spaceWidth, range: NSRange(location: start, length: count))
        return CGFloat(count) * Self.listLevelIndent
    }

    // MARK: Full restyle (after every text change)

    func restyle(_ storage: NSTextStorage, selection: NSRange) {
        let full = NSRange(location: 0, length: storage.length)
        spans = style == .formatted ? MarkdownSpanParser.spans(in: storage.string) : []
        hasReferenceDefinitions = Self.referenceDefinition.firstMatch(in: storage.string, range: full) != nil
        spannedLength = storage.length
        codeBlocks = []
        tables = []
        toggles = []
        ruleLines = []
        hasInlineImages = false
        blockImages = []

        // Numbers of one list are right-aligned: every item gets the width of the list's widest number.
        orderedWidths = [:]
        let nsText = storage.string as NSString
        for span in spans {
            if case .orderedMarker(let list) = span.kind, NSMaxRange(span.range) <= nsText.length {
                let marker = nsText.substring(with: span.range)
                let w = marker.size(withAttributes: [.font: bodyFont]).width
                // Room for two digits from the start, so the text doesn't shift when item 10 is added.
                let twoDigits = ("00." as NSString).size(withAttributes: [.font: bodyFont]).width
                orderedWidths[list] = max(orderedWidths[list] ?? twoDigits, w, twoDigits)
            }
        }

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: full)
        editingHTML = editingHTMLSet(for: selection, in: storage.string as NSString)
        editingInline = editingInlineSet(for: selection)
        for (i, span) in spans.enumerated() { apply(span, index: i, to: storage) }
        activeSpans = active(for: selection, in: storage.string as NSString)
        editingImages = editingImageSet(for: selection)
        for image in blockImages where !editingImages.contains(image.span) {
            let r = spans[image.span].range
            if NSMaxRange(r) <= storage.length { storage.addAttribute(.typtopHidden, value: true, range: r) }
        }
        for (i, span) in spans.enumerated() where span.hidesMarkers && !activeSpans.contains(i) {
            for m in span.markers where NSMaxRange(m) <= storage.length {
                storage.addAttribute(.typtopHidden, value: true, range: m)
            }
        }
        applyHeadingMarkers(storage)
        applyQuoteLayout(storage)
        applyParagraphLines(storage)
        markBlankLines(storage)
        applyDetailsLayout(storage)
        applyToggleAnimation(storage)
        applySoftBreaks(storage)
        storage.endEditing()
    }

    // MARK: Restyling after an edit: only the blocks around it

    /// Restyles after an edit. Where it can, only the blocks around the edit are parsed and styled again (`edit`: the
    /// new text's changed range, and how much longer the text got); otherwise everything is, as `restyle` does.
    func restyle(_ storage: NSTextStorage, selection: NSRange, edit: (range: NSRange, delta: Int)?) {
        if let edit, restyleAroundEdit(storage, selection: selection, edit: edit) {
            lastRestyleWasPartial = true
            return
        }
        lastRestyleWasPartial = false
        restyle(storage, selection: selection)
    }

    /// Whether the last restyle after an edit only redid the part around it (the full check when typing pauses then
    /// makes sure nothing else changed: see `MarkdownTextView.Coordinator`).
    private(set) var lastRestyleWasPartial = false
    /// Whether the text defines reference links (`[label]: https://…`): a link anywhere can depend on those.
    private var hasReferenceDefinitions = false
    private static let referenceDefinition = try! NSRegularExpression(pattern: #"(?m)^ {0,3}\[[^\]\n]+\]:"#)

    /// Elements whose styling reaches beyond their own text (the lists of tables, code blocks, toggles, rules and
    /// pictures, or many lines at once): an edit that touches one, or makes one, restyles everything.
    private static func needsFullRestyle(_ kind: MarkdownSpan.Kind) -> Bool {
        switch kind {
        case .table, .codeBlock, .details, .htmlBlock, .thematicBreak, .image, .callout, .footnoteReference, .footnoteDefinition: true
        default: false
        }
    }

    /// The part of the text an edit can affect: the edited lines, grown to whole blocks. It takes in every element
    /// the edit touched, every line of the same paragraph, and lines further away that can still belong to the same
    /// block across blank lines (list items, indented lines, quotes).
    func regionAffected(by edit: (range: NSRange, delta: Int), in text: NSString) -> NSRange? {
        let length = text.length
        let editStart = edit.range.location, newEditEnd = NSMaxRange(edit.range), oldEditEnd = newEditEnd - edit.delta
        guard editStart <= length, newEditEnd <= length, oldEditEnd >= editStart else { return nil }
        // The old elements, where they are in the new text (one the edit was inside stretches over the edit).
        func mapped(_ r: NSRange) -> NSRange {
            let start = r.location <= editStart ? r.location : (r.location >= oldEditEnd ? r.location + edit.delta : editStart)
            let oldEnd = NSMaxRange(r)
            let end = oldEnd <= editStart ? oldEnd : (oldEnd >= oldEditEnd ? oldEnd + edit.delta : newEditEnd)
            return NSRange(location: start, length: max(end - start, 0))
        }
        let old = spans.map { mapped($0.range) }
        func isBlank(_ line: NSRange) -> Bool {
            for i in line.location..<NSMaxRange(line) {
                let c = text.character(at: i)
                if c != 0x20, c != 0x09, c != 0x0A, c != 0x0D { return false }
            }
            return true
        }
        /// A line that can belong to the block above it across blank lines: indented, a quote, or a list item.
        func continues(_ line: NSRange) -> Bool {
            guard line.length > 0 else { return false }
            let c = text.character(at: line.location)
            if c == 0x20 || c == 0x09 || c == 0x3E { return true }
            var i = line.location
            if c == 0x2D || c == 0x2A || c == 0x2B { i += 1 } else {
                while i < NSMaxRange(line), (0x30...0x39).contains(text.character(at: i)) { i += 1 }
                guard i > line.location, i < NSMaxRange(line), [0x2E, 0x29].contains(text.character(at: i)) else { return false }
                i += 1
            }
            return i < NSMaxRange(line) && [0x20, 0x09].contains(text.character(at: i))
        }
        var region = text.lineRange(for: NSRange(location: editStart, length: edit.range.length))
        var changed = true
        while changed {
            changed = false
            for r in old where r.location <= NSMaxRange(region) && NSMaxRange(r) >= region.location && NSUnionRange(r, region) != region {
                region = NSUnionRange(r, region)
                changed = true
            }
            let lines = text.lineRange(for: region)
            if lines != region { region = lines; changed = true }
            // A region that starts with a blank line: the block above can end in the blank lines (a list item takes them
            // in when text follows), so it is read again too.
            if region.location > 0, isBlank(text.lineRange(for: NSRange(location: region.location, length: 0))) {
                var start = region.location
                while start > 0 {
                    let line = text.lineRange(for: NSRange(location: start - 1, length: 0))
                    start = line.location
                    if !isBlank(line) { break }
                }
                if start < region.location { region = NSUnionRange(NSRange(location: start, length: 0), region); changed = true }
            }
            if region.location > 0 {
                let above = text.lineRange(for: NSRange(location: region.location - 1, length: 0))
                if !isBlank(above) {
                    region = NSUnionRange(above, region); changed = true
                } else if continues(text.lineRange(for: NSRange(location: region.location, length: 0))) {
                    var start = above.location
                    while start > 0 {
                        let line = text.lineRange(for: NSRange(location: start - 1, length: 0))
                        start = line.location
                        if !isBlank(line) { break }
                    }
                    if start < region.location { region = NSUnionRange(NSRange(location: start, length: 0), region); changed = true }
                }
            }
            if NSMaxRange(region) < length {
                let below = text.lineRange(for: NSRange(location: NSMaxRange(region), length: 0))
                if !isBlank(below) {
                    region = NSUnionRange(below, region); changed = true
                } else {
                    var next = NSMaxRange(below)
                    while next < length {
                        let line = text.lineRange(for: NSRange(location: next, length: 0))
                        if !isBlank(line) {
                            if continues(line) { region = NSUnionRange(line, region); changed = true }
                            break
                        }
                        next = NSMaxRange(line)
                    }
                }
            }
        }
        // And the blank lines after it: where an element ends can depend on what follows (a list item followed by a
        // blank line takes in its line break), so the region is read with the same blank lines after it.
        var end = NSMaxRange(region)
        while end < length {
            let line = text.lineRange(for: NSRange(location: end, length: 0))
            guard isBlank(line) else { break }
            end = NSMaxRange(line)
        }
        region.length = end - region.location
        return region
    }

    /// Restyles only the blocks around an edit. Returns false (and changes nothing) when it can't be done safely.
    private func restyleAroundEdit(_ storage: NSTextStorage, selection: NSRange, edit: (range: NSRange, delta: Int)) -> Bool {
        guard style == .formatted, !hasReferenceDefinitions, let oldLength = spannedLength,
              oldLength + edit.delta == storage.length else { return false }
        let text = storage.string as NSString
        let length = text.length
        guard let region = regionAffected(by: edit, in: text) else { return false }
        // Text that can open or close something that runs on past the region: let the whole text be read.
        let chunk = text.substring(with: region)
        for opener in ["```", "~~~", "<!--", "-->"] where chunk.contains(opener) { return false }
        if chunk.range(of: "details", options: .caseInsensitive) != nil { return false }
        // A footnote is one only with its note, which can be anywhere in the text.
        if chunk.contains("[^") { return false }
        // A `---` or `...` line can close frontmatter opened at the top.
        if text.hasPrefix("---"), chunk.contains("---") || chunk.contains("...") { return false }

        let oldRegionEnd = NSMaxRange(region) - edit.delta
        var before: [(Int, MarkdownSpan)] = [], after: [(Int, MarkdownSpan)] = [], insideCount = 0
        for (i, span) in spans.enumerated() {
            if span.range.location < region.location {
                guard NSMaxRange(span.range) <= region.location else { return false }
                before.append((i, span))
            } else if span.range.location >= oldRegionEnd, span.range.location > region.location || region.length == 0 {
                after.append((i, span))
            } else {
                guard NSMaxRange(span.range) <= oldRegionEnd, !Self.needsFullRestyle(span.kind) else { return false }
                insideCount += 1
            }
        }
        let parsed = MarkdownSpanParser.spans(in: chunk).map { $0.shifted(by: region.location) }
        guard !parsed.contains(where: { Self.needsFullRestyle($0.kind) }),
              parsed.allSatisfy({ NSMaxRange($0.range) <= NSMaxRange(region) }) else { return false }
        _ = insideCount

        // The new list of elements: those before the region, the region's, and those after it, moved along.
        var newIndex: [Int: Int] = [:]
        var newSpans: [MarkdownSpan] = []
        for (i, span) in before { newIndex[i] = newSpans.count; newSpans.append(span) }
        let regionIndexes = newSpans.count..<(newSpans.count + parsed.count)
        newSpans += parsed
        for (i, span) in after { newIndex[i] = newSpans.count; newSpans.append(span.shifted(by: edit.delta)) }
        let oldActive = Set(activeSpans.compactMap { newIndex[$0] })

        spans = newSpans
        spannedLength = length
        // The blocks outside the region move along; none were inside it (those restyle everything).
        func moved(_ r: NSRange) -> NSRange { r.location >= oldRegionEnd ? NSRange(location: r.location + edit.delta, length: r.length) : r }
        codeBlocks = codeBlocks.map { block in
            var b = block
            b.range = moved(b.range)
            b.opening = b.opening.map(moved)
            b.closing = b.closing.map(moved)
            return b
        }
        tables = tables.map { TableBlock(range: moved($0.range), fullRange: moved($0.fullRange), model: $0.model) }
        ruleLines = ruleLines.map { (moved($0.range), moved($0.fullRange)) }
        blockImages = blockImages.compactMap { image in newIndex[image.span].map { ($0, moved(image.line)) } }
        toggles = spans.compactMap { DetailsInfo(span: $0) }.filter { NSMaxRange($0.closingLine) <= length }
        // Numbered lists in the region: their numbers' column width.
        let twoDigits = ("00." as NSString).size(withAttributes: [.font: bodyFont]).width
        var widths: [Int: CGFloat] = [:]
        for span in parsed {
            if case .orderedMarker(let list) = span.kind {
                let w = text.substring(with: span.range).size(withAttributes: [.font: bodyFont]).width
                widths[list] = max(widths[list] ?? twoDigits, w)
            }
        }
        for (list, w) in widths { orderedWidths[list] = w }

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: region)
        editingHTML = editingHTMLSet(for: selection, in: text)
        editingInline = editingInlineSet(for: selection)
        for i in regionIndexes { apply(spans[i], index: i, to: storage) }
        activeSpans = active(for: selection, in: text)
        editingImages = editingImageSet(for: selection)
        for i in regionIndexes where spans[i].hidesMarkers && !activeSpans.contains(i) {
            for m in spans[i].markers where NSMaxRange(m) <= length { storage.addAttribute(.typtopHidden, value: true, range: m) }
        }
        // Elements outside the region the cursor entered or left (rare while typing): show or hide their syntax.
        for i in oldActive.symmetricDifference(activeSpans) where !regionIndexes.contains(i) && spans[i].hidesMarkers {
            for m in spans[i].markers where NSMaxRange(m) <= length {
                if activeSpans.contains(i) { storage.removeAttribute(.typtopHidden, range: m) }
                else { storage.addAttribute(.typtopHidden, value: true, range: m) }
            }
        }
        applyHeadingMarkers(storage)
        applyQuoteLayout(storage, in: region)
        applyParagraphLines(storage, in: region)
        markBlankLines(storage, in: region)
        storage.endEditing()
        return true
    }

    /// The `## ` that opens an ATX heading: the hashes plus the spaces after them. `nil` for other
    /// headings, and while a line is just `#` or `##` with no space yet (still being typed).
    private func atxOpening(of span: MarkdownSpan, in text: NSString) -> NSRange? {
        guard case .heading = span.kind, span.range.location < text.length,
              text.character(at: span.range.location) == 0x23 else { return nil }
        var i = span.range.location
        while i < text.length, text.character(at: i) == 0x23 { i += 1 }
        guard i < text.length, text.character(at: i) == 0x20 else { return nil }
        while i < text.length, text.character(at: i) == 0x20 { i += 1 }
        return NSRange(location: span.range.location, length: i - span.range.location)
    }

    /// ATX headings keep their `## ` collapsed even under the cursor. Instead, while the cursor is on the
    /// heading, a small "H2" label shows its level in the margin.
    ///
    /// Only what differs is written. Any change to the text storage makes the layout manager lay out again from there to
    /// the end of the text, so rewriting every heading's (unchanged) markers on each cursor move made a long document
    /// lay out in full whenever the cursor moved.
    private func applyHeadingMarkers(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        for (i, span) in spans.enumerated() {
            guard case .heading(let level) = span.kind, let opening = atxOpening(of: span, in: text),
                  NSMaxRange(opening) <= storage.length else { continue }
            var hiddenRun = NSRange(location: 0, length: 0)
            if storage.attribute(.typtopHidden, at: opening.location, longestEffectiveRange: &hiddenRun, in: opening) == nil
                || NSIntersectionRange(hiddenRun, opening) != opening {
                storage.addAttribute(.typtopHidden, value: true, range: opening)
            }
            let labelChar = NSRange(location: NSMaxRange(opening) - 1, length: 1)
            if storage.attribute(.typtopHeadingLabel, at: labelChar.location, effectiveRange: nil) as? Int != level {
                storage.addAttribute(.typtopHeadingLabel, value: level, range: labelChar)
            }
            let isActive = storage.attribute(.typtopHeadingActive, at: labelChar.location, effectiveRange: nil) != nil
            if activeSpans.contains(i), !isActive {
                storage.addAttribute(.typtopHeadingActive, value: true, range: labelChar)
            } else if !activeSpans.contains(i), isActive {
                storage.removeAttribute(.typtopHeadingActive, range: labelChar)
            }
        }
    }

    // MARK: Line prefixes the cursor skips

    /// The syntax at the start of a list item or ATX heading line: indentation, the bullet / number /
    /// checkbox or the `#`s, and the spaces after it. Returns that range (from the line start to where the
    /// text begins) if `location` lies inside it, so the cursor can be moved out; `nil` otherwise, also when
    /// `location` is exactly where the text begins.
    func linePrefix(containing location: Int, in text: NSString, includeHeadings: Bool = true) -> NSRange? {
        guard style == .formatted, spannedLength == text.length, location <= text.length else { return nil }
        let paragraph = text.paragraphRange(for: NSRange(location: min(location, text.length), length: 0))
        var contentEnd = NSMaxRange(paragraph)
        while contentEnd > paragraph.location, [0x0A, 0x0D].contains(text.character(at: contentEnd - 1)) { contentEnd -= 1 }
        guard location >= paragraph.location, location <= contentEnd else { return nil }

        // Inside a block quote the line starts after its `>` markers, which are part of the prefix too.
        let quoteEnd = quotePrefixEnd(ofParagraphContaining: location, in: text)
        let lineStart = quoteEnd ?? paragraph.location
        func onlySpaces(before index: Int) -> Bool {
            (lineStart..<index).allSatisfy { [0x20, 0x09].contains(text.character(at: $0)) }
        }
        var markerEnd: Int? = quoteEnd
        for span in spans {
            let marker: NSRange
            switch span.kind {
            case .bulletMarker, .orderedMarker, .taskCheckbox: marker = span.range
            case .definition: guard let prefix = span.markers.first else { continue }; marker = prefix
            case .heading: guard includeHeadings, let opening = atxOpening(of: span, in: text) else { continue }; marker = opening
            default: continue
            }
            guard marker.length > 0, marker.location >= lineStart, NSMaxRange(marker) <= contentEnd,
                  onlySpaces(before: marker.location) else { continue }
            markerEnd = max(markerEnd ?? 0, NSMaxRange(marker))
        }
        guard var textStart = markerEnd else { return nil }
        while textStart < contentEnd, [0x20, 0x09].contains(text.character(at: textStart)) { textStart += 1 }
        guard location < textStart else { return nil }
        return NSRange(location: paragraph.location, length: textStart - paragraph.location)
    }

    /// The code block whose collapsed fence line contains `location` (the cursor must not rest there), with
    /// which fence it is.
    func codeFence(containing location: Int, textLength: Int) -> (block: CodeBlock, isOpening: Bool)? {
        guard style == .formatted, spannedLength == textLength else { return nil }
        for block in codeBlocks {
            if let o = block.opening, location >= o.location, location < NSMaxRange(o) { return (block, true) }
            if let c = block.closing, location >= c.location {
                if block.isEmpty && location == c.location { continue } // the line the empty block's code goes on
                // A closing fence at the very end of the text has no line break after it: the end of the text is on it too.
                let endIsOnIt = !block.closingHasLineBreak && NSMaxRange(c) == textLength
                if location < NSMaxRange(c) || (endIsOnIt && location == NSMaxRange(c)) { return (block, false) }
            }
        }
        return nil
    }

    /// Forgets the current spans, before the storage's text is replaced wholesale.
    func reset() {
        spans = []
        activeSpans = []
        spannedLength = nil
    }

    // MARK: Cursor moved: reveal / collapse only what changed

    func selectionChanged(_ storage: NSTextStorage, selection: NSRange) {
        guard style == .formatted, !readOnly, storage.length == spannedLength else { return }
        let newActive = active(for: selection, in: storage.string as NSString)
        // A picture shows its text while the cursor is on its line: that changes the line's height, so restyle.
        if editingImageSet(for: selection) != editingImages || editingHTMLSet(for: selection, in: storage.string as NSString) != editingHTML
            || editingInlineSet(for: selection) != editingInline {
            restyle(storage, selection: selection)
            return
        }
        guard newActive != activeSpans else { return }
        let changed = newActive.symmetricDifference(activeSpans)
        activeSpans = newActive

        let affected = changed.flatMap { spans[$0].markers }
        storage.beginEditing()
        for r in affected where NSMaxRange(r) <= storage.length { storage.removeAttribute(.typtopHidden, range: r) }
        // Re-hide markers of any still-inactive element overlapping those ranges (nested syntax like ***x***).
        for (i, span) in spans.enumerated() where span.hidesMarkers && !newActive.contains(i) {
            for m in span.markers where NSMaxRange(m) <= storage.length && affected.contains(where: { NSIntersectionRange($0, m).length > 0 }) {
                storage.addAttribute(.typtopHidden, value: true, range: m)
            }
        }
        applyHeadingMarkers(storage)
        storage.endEditing()
    }

    /// Smaller text, raised (`up`) or lowered from the line's baseline; the line keeps its height.
    private func shiftBaseline(of r: NSRange, up: Bool, in storage: NSTextStorage) {
        // The text system makes the line taller by the raise or drop; the paragraph's lines keep their own height.
        let paragraph = (storage.string as NSString).paragraphRange(for: r)
        if let lineFont = storage.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont,
           let existing = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle,
           existing.maximumLineHeight == 0 {
            let style = existing.mutableCopy() as! NSMutableParagraphStyle
            let natural = NSLayoutManager().defaultLineHeight(for: lineFont) * max(existing.lineHeightMultiple, 1)
            style.minimumLineHeight = natural
            style.maximumLineHeight = natural
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        }
        mapFonts(in: r, of: storage) { $0.withSize($0.pointSize * 0.75) }
        if let font = storage.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont {
            storage.addAttribute(.baselineOffset, value: up ? font.pointSize * 0.5 : -font.pointSize * 0.25, range: r)
        }
    }

    /// Where a click on a footnote goes, as a link: `footnote:label` (the note) or `footnote-back:label` (the text).
    static func footnoteLink(_ kind: MarkdownSpan.Kind) -> String? {
        switch kind {
        case .footnoteReference(let label): "footnote:" + label
        case .footnoteDefinition(let label): "footnote-back:" + label
        default: nil
        }
    }

    /// Bold, italic, strikethrough and inline code keep their syntax collapsed wherever the cursor is: the cursor
    /// skips it and Backspace deletes around it (see `InlineSyntaxEditing`).
    static func hasPermanentlyCollapsedSyntax(_ kind: MarkdownSpan.Kind) -> Bool {
        switch kind {
        case .strong, .emphasis, .strikethrough, .highlight, .underline, .inlineCode, .keyboard, .subscript, .superscript,
             .anchor, .escape, .thematicBreak, .blockQuote: true
        default: false
        }
    }

    /// One bold, italic, strikethrough or inline code element: the whole span, its syntax at both ends and the text between.
    struct InlineElement: Equatable {
        var range: NSRange
        var opening: NSRange
        var closing: NSRange
        var content: NSRange { NSRange(location: NSMaxRange(opening), length: max(0, closing.location - NSMaxRange(opening))) }
    }

    /// The inline elements with permanently collapsed syntax.
    var inlineElements: [InlineElement] {
        spans.compactMap { span in
            guard span.kind == .strong || span.kind == .emphasis || span.kind == .strikethrough || span.kind == .inlineCode
                    || span.kind == .highlight || span.kind == .underline
                    || span.kind == .keyboard || span.kind == .subscript || span.kind == .superscript
                    || span.kind == .anchor || span.kind == .escape, span.markers.count == 2,
                  let open = span.markers.first, let close = span.markers.last, NSMaxRange(open) <= close.location else { return nil }
            return InlineElement(range: span.range, opening: open, closing: close)
        }
    }

    /// The `---` / `***` / `___` lines (horizontal rules).
    var thematicBreakRanges: [NSRange] {
        spans.filter { $0.kind == .thematicBreak }.compactMap(\.markers.first)
    }

    /// The collapsed syntax of those elements, where touching syntax (`***`) is merged into one run. The cursor is
    /// never strictly inside a run, only at its two ends.
    var inlineSyntaxRuns: [NSRange] {
        let ranges = inlineElements.flatMap { [$0.opening, $0.closing] }.filter { $0.length > 0 }.sorted { $0.location < $1.location }
        var runs: [NSRange] = []
        for range in ranges {
            if let last = runs.last, range.location <= NSMaxRange(last) {
                runs[runs.count - 1] = NSUnionRange(last, range)
            } else {
                runs.append(range)
            }
        }
        return runs
    }

    private func active(for selection: NSRange, in text: NSString) -> Set<Int> {
        var result = Set<Int>()
        guard !readOnly, !suppressReveal else { return result }
        for (i, span) in spans.enumerated() where span.hidesMarkers {
            // A checklist's `- ` stays hidden even when the selection covers it: the cursor never stops there.
            if case .taskCheckbox = span.kind { continue }
            // So does the syntax of bold, italic and inline code: the cursor skips it instead.
            if Self.hasPermanentlyCollapsedSyntax(span.kind) { continue }
            var range = span.range
            // A heading or quote is "being edited" while the cursor is anywhere on its line, even in
            // trailing spaces the parser leaves out (typing "# Two words": after "# Two " the
            // heading's range ends before the cursor).
            if span.isBlock, NSMaxRange(range) <= text.length {
                let lines = text.lineRange(for: range)
                var end = NSMaxRange(lines)
                while end > lines.location, let c = Optional(text.character(at: end - 1)), c == 0x0A || c == 0x0D { end -= 1 }
                range = NSRange(location: range.location, length: max(range.length, end - range.location))
            }
            if MarkdownSpan(kind: span.kind, range: range, markers: span.markers, hidesMarkers: true).isActive(for: selection) {
                result.insert(i)
            }
        }
        return result
    }

    /// The link an image is the whole text of (`[![badge](…)](link)`), if any.
    private func link(around image: MarkdownSpan) -> MarkdownSpan? {
        spans.first { span in
            guard case .link = span.kind, span.markers.count == 2 else { return false }
            return NSMaxRange(span.markers[0]) == image.range.location && span.markers[1].location == NSMaxRange(image.range)
        }
    }

    /// The images inside lines the cursor is on or right after, or whose link it is in (they show their source).
    private func editingInlineSet(for selection: NSRange) -> Set<Int> {
        guard !readOnly, !suppressReveal else { return [] }
        var result = Set<Int>()
        for (i, span) in spans.enumerated() {
            guard case .image = span.kind else { continue }
            let outer = link(around: span)?.range ?? span.range
            if NSIntersectionRange(outer, selection).length > 0 || NSLocationInRange(selection.location, outer)
                || selection.location == NSMaxRange(outer) { result.insert(i) }
        }
        return result
    }

    /// Lines that hold nothing but pictures (and spaces) run together where they follow each other: the line break
    /// between them acts as a space.
    private func applySoftBreaks(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        guard text.length > 0, hasInlineImages else { return }
        func picturesOnly(_ line: NSRange) -> Bool {
            var content = line
            while content.length > 0, [0x0A, 0x0D].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            guard content.length > 0 else { return false }
            var hasPicture = false
            for i in content.location..<NSMaxRange(content) {
                if storage.attribute(.typtopInlineImage, at: i, effectiveRange: nil) != nil { hasPicture = true; continue }
                if storage.attribute(.typtopHidden, at: i, effectiveRange: nil) != nil { continue }
                let c = text.character(at: i)
                if c == 0x20 || c == 0x09 { continue }
                return false
            }
            return hasPicture
        }
        var lineStart = 0
        var previous: NSRange?
        while lineStart < text.length {
            let line = text.lineRange(for: NSRange(location: lineStart, length: 0))
            let isPictures = picturesOnly(line)
            if isPictures, let previous, picturesOnly(previous), NSMaxRange(previous) > previous.location,
               text.character(at: NSMaxRange(previous) - 1) == 0x0A {
                storage.addAttribute(.typtopSoftBreak, value: true, range: NSRange(location: NSMaxRange(previous) - 1, length: 1))
            }
            previous = line
            if NSMaxRange(line) <= lineStart { break }
            lineStart = NSMaxRange(line)
        }
    }

    /// The HTML blocks the cursor is on or the selection touches (they show their source).
    /// A tag or comment of HTML: `<p align="center">`, `</p>`, `<br/>`, `<!-- … -->`.
    private static let htmlTagPattern = try! NSRegularExpression(pattern: #"<!--[\s\S]*?-->|</?[A-Za-z][^<>]*>"#)

    /// The YAML frontmatter's lines, from the opening `---` to the end of the closing one (its line break excluded).
    var frontMatterRange: NSRange? {
        guard let first = spans.first, first.range.location == 0, first.kind == .codeBlock(language: "yaml"),
              first.markers.first.map({ $0.location == 0 && $0.length >= 3 }) == true else { return nil }
        return first.range
    }

    /// A table's lines: all slivers, their text hidden; the first is stretched to the table's height by the layout
    /// manager, and a `TableBlockView` is put over it.
    private func addTable(_ model: TableModel, range r: NSRange, to storage: NSTextStorage) {
        let text = storage.string as NSString
        var full = r
        if NSMaxRange(r) < text.length, text.character(at: NSMaxRange(r)) == 0x0A { full.length += 1 }
        // Every line is a sliver; the first one is stretched to the table's height by the layout manager.
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: full)
        let sliver = NSMutableParagraphStyle()
        sliver.minimumLineHeight = 1
        sliver.maximumLineHeight = 1
        storage.addAttribute(.paragraphStyle, value: sliver, range: full)
        // The line breaks stay ordinary line breaks (hiding them would run the lines together).
        var lineStart = r.location
        while lineStart < NSMaxRange(r) {
            var lineEnd = lineStart
            while lineEnd < NSMaxRange(r), text.character(at: lineEnd) != 0x0A { lineEnd += 1 }
            storage.addAttribute(.typtopHidden, value: true, range: NSRange(location: lineStart, length: lineEnd - lineStart))
            lineStart = lineEnd + 1
        }
        let first = text.lineRange(for: NSRange(location: r.location, length: 0))
        storage.addAttribute(.typtopTableLine, value: tables.count, range: first)
        tables.append(TableBlock(range: r, fullRange: full, model: model))
    }

    /// Frontmatter shown as GitHub shows it: a table of its fields (keys left, values right), edited in its cells
    /// like a table (see `FrontMatter`). `false` without fields: it is then a YAML code block.
    private func applyFrontMatterTable(_ span: MarkdownSpan, to storage: NSTextStorage) -> Bool {
        let text = storage.string as NSString
        guard span.range == frontMatterRange, span.markers.count == 2 else { return false }
        let yaml = NSRange(location: NSMaxRange(span.markers[0]), length: max(0, span.markers[1].location - NSMaxRange(span.markers[0])))
        guard let model = FrontMatter.table(in: text.substring(with: yaml)) else { return false }
        addTable(model, range: span.range, to: storage)
        return true
    }

    private func editingHTMLSet(for selection: NSRange, in text: NSString) -> Set<Int> {
        guard !readOnly, !suppressReveal else { return [] }
        var result = Set<Int>()
        for (i, span) in spans.enumerated() where (span.kind == .htmlBlock || span.kind == .svg) && NSMaxRange(span.range) <= text.length {
            let lines = text.lineRange(for: span.range)
            if NSIntersectionRange(lines, selection).length > 0 || NSLocationInRange(selection.location, lines)
                || selection.location == NSMaxRange(span.range) { result.insert(i) }
        }
        return result
    }

    /// An HTML block shown formatted: its tags hidden, headings, alignment, bold, italic, code and links applied, a
    /// picture alone on its line drawn there, and lines with nothing to show collapsed. A block with HTML this
    /// doesn't read stays source.
    private func applyHTMLBlock(_ span: MarkdownSpan, index: Int, to storage: NSTextStorage) {
        let text = storage.string as NSString
        let r = span.range
        guard !editingHTML.contains(index), let layout = HTMLBlockLayout.parse(text, block: r) else {
            // Shown as source (being edited, or HTML this doesn't read): the tags are syntax, the text between them is
            // text, as with Markdown. (`<img …>` is all tag; in `<h1>TypTop</h1>` "TypTop" is ordinary text.)
            storage.addAttribute(.foregroundColor, value: Palette.bodyNS, range: r)
            for tag in Self.htmlTagPattern.matches(in: text as String, range: r) {
                storage.addAttribute(.foregroundColor, value: Palette.syntaxNS, range: tag.range)
            }
            return
        }
        var hidden = IndexSet()
        for tag in layout.tags {
            storage.addAttribute(.typtopHidden, value: true, range: tag)
            hidden.insert(integersIn: tag.location..<NSMaxRange(tag))
        }
        for heading in layout.headings {
            let size = bodySize * headingScale[min(max(heading.level, 1), 6) - 1]
            storage.addAttribute(.font, value: Typography.font(ofSize: size, weight: .semibold), range: heading.range)
            storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: heading.range)
            let paragraph = text.paragraphRange(for: heading.range)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.paragraphSpacing = 6 * spacing
            storage.addAttribute(.paragraphStyle, value: p, range: paragraph)
            storage.addAttribute(.typtopSpaceBefore, value: CGFloat(heading.level <= 2 ? 14 : 8) * spacing, range: paragraph)
        }
        for range in layout.bold { addTraits(.bold, in: range, of: storage) }
        for range in layout.italic { addTraits(.italic, in: range, of: storage) }
        for range in layout.code { mapFonts(in: range, of: storage) { Typography.monoFont(ofSize: $0.pointSize * 0.9) } }
        for link in layout.links {
            storage.addAttribute(.foregroundColor, value: Palette.rareAccentNS, range: link.range)
            if readOnly { storage.addAttribute(.link, value: link.href, range: link.range) }
        }

        // Line by line: a picture alone on its line, lines with nothing visible, and the indentation of the HTML.
        var lineStart = r.location
        while lineStart < NSMaxRange(r) {
            let line = text.lineRange(for: NSRange(location: lineStart, length: 0))
            var content = line
            while content.length > 0, [0x0A, 0x0D].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            content = NSIntersectionRange(content, r)
            let visible = (content.location..<NSMaxRange(content)).filter { i in
                !hidden.contains(i) && !(text.character(at: i) == 0x20 || text.character(at: i) == 0x09)
            }
            let images = layout.images.filter { NSLocationInRange($0.tag.location, content) }
            if visible.isEmpty, images.count == 1, let image = images.first, let key = imageKey?(image.source) {
                storage.addAttribute(.typtopHidden, value: true, range: content)
                storage.addAttribute(.typtopImageLine, value: key, range: line)
                storage.addAttribute(.typtopImageLayout, value: ImageLayout(width: image.width, height: image.height, alignment: image.alignment), range: line)
            } else if visible.isEmpty {
                // Only tags and spaces: the line takes (almost) no room.
                storage.addAttribute(.typtopHidden, value: true, range: content)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: line)
                let sliver = NSMutableParagraphStyle()
                sliver.minimumLineHeight = 1
                sliver.maximumLineHeight = 1
                storage.addAttribute(.paragraphStyle, value: sliver, range: line)
                storage.removeAttribute(.typtopSpaceBefore, range: line)
            } else {
                // The spaces that indent the HTML, and those after the text, aren't part of what it shows.
                if let first = visible.first, first > content.location {
                    storage.addAttribute(.typtopHidden, value: true, range: NSRange(location: content.location, length: first - content.location))
                }
                for a in layout.aligned where NSIntersectionRange(a.range, content).length > 0 && a.alignment != .left {
                    let existing = (storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
                    let p = existing.mutableCopy() as! NSMutableParagraphStyle
                    p.alignment = a.alignment == .center ? .center : .right
                    storage.addAttribute(.paragraphStyle, value: p, range: line)
                }
            }
            if NSMaxRange(line) <= lineStart { break }
            lineStart = NSMaxRange(line)
        }
    }

    /// The block pictures the cursor is on (they show their text).
    private func editingImageSet(for selection: NSRange) -> Set<Int> {
        guard !readOnly, !suppressReveal else { return [] }
        return Set(blockImages.filter { NSIntersectionRange($0.line, selection).length > 0 || NSLocationInRange(selection.location, $0.line) }.map(\.span))
    }

    // MARK: Per-element styling

    private func apply(_ span: MarkdownSpan, index: Int, to storage: NSTextStorage) {
        let r = span.range
        guard r.location + r.length <= storage.length else { return }

        switch span.kind {
        case .heading(let level):
            let size = bodySize * headingScale[min(max(level, 1), 6) - 1]
            // Style the whole line, trailing spaces included (the parser leaves them out). Otherwise a
            // body-sized space after "###### " makes the line taller than the heading text, so it jumps.
            let text = storage.string as NSString
            var lineEnd = NSMaxRange(text.lineRange(for: r))
            while lineEnd > r.location, text.character(at: lineEnd - 1) == 0x0A || text.character(at: lineEnd - 1) == 0x0D { lineEnd -= 1 }
            let r = NSRange(location: r.location, length: max(r.length, lineEnd - r.location))
            storage.addAttribute(.font, value: Typography.font(ofSize: size, weight: .semibold), range: r)
            storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: r) // (headings keep the full text colour)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            // Space above is added by the layout manager delegate (`paragraphSpacingBefore` jumps
            // when the paragraph's first glyphs are collapsed `#` markers).
            p.paragraphSpacing = 6 * spacing
            storage.addAttribute(.paragraphStyle, value: p, range: r)
            storage.addAttribute(.typtopSpaceBefore, value: CGFloat(level <= 2 ? 14 : 8) * spacing, range: r)

        case .strong:
            addTraits(.bold, in: r, of: storage)

        case .emphasis:
            addTraits(.italic, in: r, of: storage)

        case .strikethrough:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)

        case .underline:
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)

        case .highlight:
            // A marker's stroke behind the text, drawn by the layout manager (like the box of inline code).
            storage.addAttribute(.typtopHighlight, value: true, range: r)

        case .inlineCode:
            mapFonts(in: r, of: storage) { Typography.monoFont(ofSize: $0.pointSize * 0.9) }
            storage.addAttribute(.typtopInlineCodeBox, value: true, range: r)
            // Padding left and right: real space inside the box, after the opening backticks and after the closing
            // ones. (The backticks themselves are collapsed zero-width characters.) The right padding goes after the
            // closing backticks, not after the last code character: the cursor at the end of the code is left of
            // them, and should sit right behind the last letter, inside the box.
            if let open = span.markers.first, let close = span.markers.last, NSMaxRange(open) <= close.location, close.length > 0 {
                storage.addAttribute(.kern, value: Self.inlineCodePaddingX, range: NSRange(location: NSMaxRange(open) - 1, length: 1))
                storage.addAttribute(.kern, value: Self.inlineCodePaddingX, range: NSRange(location: NSMaxRange(close) - 1, length: 1))
            }

        case .htmlBlock:
            applyHTMLBlock(span, index: index, to: storage)

        case .svg:
            // Drawn as a picture where it is, its lines collapsed; with the cursor in it, its source shows.
            let text = storage.string as NSString
            guard NSMaxRange(r) <= text.length else { return }
            if !editingHTML.contains(index), let key = EditorImages.shared.svgKey(for: text.substring(with: r)) {
                var start = r.location
                var isFirst = true
                while start <= NSMaxRange(r) {
                    var end = start
                    while end < NSMaxRange(r), text.character(at: end) != 0x0A { end += 1 }
                    let line = text.lineRange(for: NSRange(location: start, length: 0))
                    if end > start { storage.addAttribute(.typtopHidden, value: true, range: NSRange(location: start, length: end - start)) }
                    if isFirst {
                        storage.addAttribute(.typtopImageLine, value: key, range: line)
                    } else {
                        let sliver = NSMutableParagraphStyle()
                        sliver.minimumLineHeight = 1
                        sliver.maximumLineHeight = 1
                        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: line)
                        storage.addAttribute(.paragraphStyle, value: sliver, range: line)
                    }
                    isFirst = false
                    start = end + 1
                }
            } else {
                storage.addAttribute(.font, value: Typography.monoFont(ofSize: bodySize * 0.85), range: r) // (source: not a picture)
            }

        case .escape:
            break // (only its backslash, hidden like other syntax)

        case .anchor:
            // Nothing to show: its tags are hidden like other syntax. A line with nothing else on it takes no room.
            let text = storage.string as NSString
            let line = text.lineRange(for: r)
            var content = line
            while content.length > 0, [0x0A, 0x0D].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            let before = text.substring(with: NSRange(location: content.location, length: max(r.location - content.location, 0)))
            let after = text.substring(with: NSRange(location: NSMaxRange(r), length: max(NSMaxRange(content) - NSMaxRange(r), 0)))
            if (before + after).trimmingCharacters(in: .whitespaces).isEmpty {
                storage.addAttribute(.typtopHidden, value: true, range: content)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: line)
                let sliver = NSMutableParagraphStyle()
                sliver.minimumLineHeight = 1
                sliver.maximumLineHeight = 1
                storage.addAttribute(.paragraphStyle, value: sliver, range: line)
            }

        case .subscript, .superscript:
            // Smaller, and lowered or raised from the line's baseline (as GitHub shows `<sub>` and `<sup>`).
            shiftBaseline(of: r, up: span.kind == .superscript, in: storage)

        case .footnoteReference, .footnoteDefinition:
            // A raised label in the link colour, as GitHub shows it; a click goes to the note, or back to the text.
            shiftBaseline(of: r, up: true, in: storage)
            storage.addAttribute(.foregroundColor, value: Palette.rareAccentNS, range: r)
            if readOnly, let target = Self.footnoteLink(span.kind) { storage.addAttribute(.link, value: target, range: r) }

        case .keyboard:
            // Like inline code (same font, padding and box), but outlined instead of filled.
            mapFonts(in: r, of: storage) { Typography.monoFont(ofSize: $0.pointSize * 0.9) }
            storage.addAttribute(.typtopKeyboardBox, value: true, range: r)
            storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: r) // (keys keep the full text colour)
            if let open = span.markers.first, let close = span.markers.last, NSMaxRange(open) <= close.location {
                storage.addAttribute(.kern, value: Self.keyboardPaddingX, range: NSRange(location: NSMaxRange(open) - 1, length: 1))
                storage.addAttribute(.kern, value: Self.keyboardPaddingX, range: NSRange(location: NSMaxRange(close) - 1, length: 1))
            }

        case .link(let destination):
            storage.addAttribute(.foregroundColor, value: Palette.rareAccentNS, range: r)
            if readOnly, let destination, !destination.isEmpty {
                storage.addAttribute(.link, value: destination, range: r)
            }

        case .image(let destination):
            storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)
            // A picture alone on its line is drawn there, with its text hidden unless the cursor is on the line.
            let text = storage.string as NSString
            let line = text.paragraphRange(for: r)
            var content = line
            while content.length > 0, [0x0A, 0x0D].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            // A linked picture alone on its line is a picture of its own line too when it's big (a README's banner);
            // a small one (a badge) sits in the text, and lines of them run together into a row.
            let key = destination.flatMap { imageKey?($0) }
            let isBig = key.flatMap { imageForKey?($0) }.map { $0.size.height > 2 * inlineImageHeight } ?? false
            let aloneOnLine = content == r || (link(around: span)?.range == content && isBig)
            if aloneOnLine, let key {
                storage.addAttribute(.typtopImageLine, value: key, range: line)
                blockImages.append((index, line))
            } else if !aloneOnLine, !editingInline.contains(index), r.length > 1,
                      let key, let image = imageForKey?(key) {
                // A picture inside a line (a badge): its syntax collapses, and its last character makes room for it.
                let last = NSRange(location: NSMaxRange(r) - 1, length: 1)
                storage.addAttribute(.typtopHidden, value: true, range: NSRange(location: r.location, length: r.length - 1))
                let font = (storage.attribute(.font, at: last.location, effectiveRange: nil) as? NSFont) ?? bodyFont
                let size = ImageMetrics.inlineSize(of: image, lineHeight: inlineImageHeight)
                let advance = (text.substring(with: last) as NSString).size(withAttributes: [.font: font]).width
                storage.addAttribute(.typtopInlineImage, value: key, range: last)
                hasInlineImages = true
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: last)
                storage.addAttribute(.kern, value: size.width + 2 * ImageMetrics.inlineGap - advance, range: last)
            }

        case .paragraph, .hardBreak:
            break // spacing: see `applyParagraphLines`; a hard break's `\` is syntax (hidden or shown like any)

        case .callout:
            break // its `[!NOTE]` is syntax (hidden or shown like any); the title and colours are drawn

        case .blockQuote:
            // The text of a quote is body text; its layout (indent, bar) comes from `applyQuoteLayout`.
            break

        case .codeBlock(let language):
            if applyFrontMatterTable(span, to: storage) { return }
            let text = storage.string as NSString
            // The language label sits in the top of the box, which then has more room above the code.
            let languageName = language?.split(separator: " ").first.map(String.init) ?? ""
            let paddingTop = languageName.isEmpty ? Self.codeBlockPaddingY : Self.codeBlockLanguagePaddingTop
            if !languageName.isEmpty { storage.addAttribute(.typtopCodeLanguage, value: languageName, range: r) }
            storage.addAttribute(.font, value: Typography.monoFont(ofSize: bodySize * 0.85), range: r)
            storage.addAttribute(.typtopCodeBlock, value: true, range: r)
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = 1 + 0.15 * spacing
            p.firstLineHeadIndent = Self.codeBlockPaddingX
            p.headIndent = Self.codeBlockPaddingX
            p.tailIndent = -Self.codeBlockPaddingX
            storage.addAttribute(.paragraphStyle, value: p, range: r)

            // The fence lines: collapsed to a sliver of height, with the room the box needs above and below.
            var block = CodeBlock(range: r, opening: nil, closing: nil)
            let fences = span.markers
            for (i, line) in fences.enumerated() where NSMaxRange(line) <= text.length {
                let isOpening = i == 0
                var hidden = line
                if NSMaxRange(line) < text.length, text.character(at: NSMaxRange(line)) == 0x0A { hidden.length += 1 }
                // An opening fence with nothing after it is still being typed: leave it visible.
                if isOpening && hidden.length == line.length { continue }
                // Only the fence text is collapsed. Its line break stays an ordinary line break: collapsing that
                // too would run the fence line into the first line of code.
                storage.addAttribute(.typtopHidden, value: true, range: line)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: hidden)
                storage.addAttribute(.typtopFenceLine, value: true, range: hidden)
                let fence = NSMutableParagraphStyle()
                fence.minimumLineHeight = 1
                fence.maximumLineHeight = 1
                // A closed block with no code at all: its closing fence line stands in for one empty line of code,
                // so the box keeps a visible minimum height and the cursor has a line to rest on.
                let standsInForCode = !isOpening && block.opening.map { NSMaxRange($0) == line.location } == true
                if standsInForCode {
                    storage.removeAttribute(.typtopFenceLine, range: hidden)
                    storage.addAttribute(.font, value: Typography.monoFont(ofSize: bodySize * 0.85), range: hidden)
                    let code = p.mutableCopy() as! NSMutableParagraphStyle
                    code.paragraphSpacing = Self.codeBlockPaddingY + Self.codeBlockMargin * spacing
                    storage.addAttribute(.paragraphStyle, value: code, range: hidden)
                    block.closing = hidden
                    block.closingHasLineBreak = hidden.length > line.length
                    continue
                }
                if isOpening {
                    storage.addAttribute(.typtopSpaceBefore, value: paddingTop + Self.codeBlockMargin * spacing, range: hidden)
                    block.opening = hidden
                } else {
                    fence.paragraphSpacing = Self.codeBlockPaddingY + Self.codeBlockMargin * spacing
                    block.closing = hidden
                    block.closingHasLineBreak = hidden.length > line.length
                }
                storage.addAttribute(.paragraphStyle, value: fence, range: hidden)
            }
            codeBlocks.append(block)

        case .listItem:
            break

        case .definition:
            // A definition: its `: ` is hidden, the text is quieter and indented under the term.
            guard let prefix = span.markers.first, NSMaxRange(prefix) <= storage.length else { return }
            storage.addAttribute(.typtopHidden, value: true, range: prefix)
            storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)
            // The term above the first definition keeps the full text colour (what the parser styled in it, a link say, stays).
            let definitionText = storage.string as NSString
            if r.location > 0 {
                let above = definitionText.paragraphRange(for: NSRange(location: r.location - 1, length: 0))
                let isDefinition = spans.contains { $0.kind == .definition && NSIntersectionRange($0.range, above).length > 0 }
                if !isDefinition {
                    var content = above
                    while content.length > 0, [0x0A, 0x0D].contains(definitionText.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
                    storage.enumerateAttribute(.foregroundColor, in: content) { value, range, _ in
                        if (value as? NSColor) == Palette.bodyNS { storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: range) }
                    }
                }
            }
            let paragraph = (storage.string as NSString).paragraphRange(for: r)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.firstLineHeadIndent = Self.definitionIndent
            p.headIndent = Self.definitionIndent
            storage.addAttribute(.paragraphStyle, value: p, range: paragraph)

        case .details:
            guard let d = DetailsInfo(span: span) else { return }
            let text = storage.string as NSString
            guard NSMaxRange(d.closingLine) <= text.length else { return }
            /// Collapses whole lines: hidden text, one point tall (the line breaks stay, so lines don't run together).
            func collapse(_ range: NSRange) {
                guard range.length > 0 else { return }
                let sliver = NSMutableParagraphStyle()
                sliver.minimumLineHeight = 1
                sliver.maximumLineHeight = 1
                storage.setAttributes([.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: sliver], range: range)
                var start = range.location
                while start < NSMaxRange(range) {
                    var end = start
                    while end < NSMaxRange(range), text.character(at: end) != 0x0A { end += 1 }
                    if end > start { storage.addAttribute(.typtopHidden, value: true, range: NSRange(location: start, length: end - start)) }
                    start = end + 1
                }
            }
            collapse(text.lineRange(for: NSRange(location: d.openingLine.location, length: 0)))
            let closingLine = text.lineRange(for: NSRange(location: d.closingLine.location, length: 0))
            if d.isOpen {
                collapse(closingLine)
            } else {
                collapse(NSRange(location: d.bodyStart, length: NSMaxRange(closingLine) - d.bodyStart))
            }
            // The summary: its tags are hidden, its text is bold, and a chevron is drawn in the room before it.
            storage.addAttribute(.typtopHidden, value: true, range: d.openTag)
            if d.closeTag.length > 0 { storage.addAttribute(.typtopHidden, value: true, range: d.closeTag) }
            if d.summaryText.length > 0 {
                storage.addAttribute(.font, value: Typography.font(ofSize: bodySize, weight: .medium), range: d.summaryText)
                storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: d.summaryText) // (inside another toggle's body it would be dimmed)
            }
            // The details are quieter than the summary.
            if d.isOpen, d.body.length > 0, NSMaxRange(d.body) <= storage.length {
                storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: d.body)
                storage.addAttribute(.typtopToggleBody, value: true, range: d.body)
            }
            let summary = text.lineRange(for: NSRange(location: d.summaryLine.location, length: 0))
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.firstLineHeadIndent = Self.toggleIndent
            p.headIndent = Self.toggleIndent
            storage.addAttribute(.paragraphStyle, value: p, range: summary)
            let isClosingNow = toggleAnimation.map { $0.key == d.openingLine.location && $0.closing } ?? false
            storage.addAttribute(.typtopSummary, value: d.isOpen && !isClosingNow, range: summary)
            toggles.append(d)

        case .table:
            guard let model = TableModel.parse((storage.string as NSString).substring(with: r)) else { return }
            addTable(model, range: r, to: storage)

        case .thematicBreak:
            // Collapsed (see the parser); `CheckboxLayoutManager` draws a line across the page where it is. The line it
            // stands on is a sliver, so the rule sits as close to the text above and below as those lines' own spacing
            // allows: more space is made with empty lines.
            storage.addAttribute(.typtopThematicBreak, value: true, range: r)
            let paragraph = (storage.string as NSString).paragraphRange(for: r)
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 1), range: paragraph)
            let sliver = NSMutableParagraphStyle()
            sliver.minimumLineHeight = 1
            sliver.maximumLineHeight = 1
            storage.addAttribute(.paragraphStyle, value: sliver, range: paragraph)
            var contentEnd = NSMaxRange(paragraph)
            while contentEnd > paragraph.location, [0x0A, 0x0D].contains((storage.string as NSString).character(at: contentEnd - 1)) { contentEnd -= 1 }
            ruleLines.append((NSRange(location: paragraph.location, length: contentEnd - paragraph.location), paragraph))

        case .orderedMarker(let list):
            // Right-align the number within the list's number column; text and wrapped lines start after it.
            let width = (storage.string as NSString).substring(with: r).size(withAttributes: [.font: bodyFont]).width
            let column = orderedWidths[list] ?? width
            let space = (" " as NSString).size(withAttributes: [.font: bodyFont]).width
            let paragraph = (storage.string as NSString).paragraphRange(for: r)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            let shift = indentLeadingSpaces(before: r, in: storage)
            p.firstLineHeadIndent = column - width
            p.headIndent = shift + column + space
            storage.addAttribute(.paragraphStyle, value: p, range: paragraph)

        case .bulletMarker:
            // The character stays in the text but is invisible; a bullet point is drawn in its place.
            // Same footprint as a checkbox: the marker font is 6pt wide per character, kerned out to the full cell.
            storage.addAttribute(.typtopBullet, value: true, range: r)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: r)
            storage.addAttribute(.font, value: Self.markerFont, range: r)
            let charWidth = ("-" as NSString).size(withAttributes: [.font: Self.markerFont]).width
            // The gap between the symbol and the text is widened so the text lines up with numbered lists.
            let space = (" " as NSString).size(withAttributes: [.font: bodyFont]).width
            storage.addAttribute(.kern, value: listTextIndent - space - charWidth, range: r)
            let paragraph = (storage.string as NSString).paragraphRange(for: r)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.firstLineHeadIndent = 0
            p.headIndent = indentLeadingSpaces(before: r, in: storage) + listTextIndent
            storage.addAttribute(.paragraphStyle, value: p, range: paragraph)

        case .taskCheckbox(let checked):
            let box = NSRange(location: NSMaxRange(r) - 3, length: 3)
            storage.addAttribute(.typtopCheckbox, value: checked, range: box)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: box)
            // Monospaced, so " " and "x" are equally wide: toggling must not shift the text after it.
            // Sized so the three characters are exactly as wide as the drawn checkbox, which makes the
            // box start at the line's left edge, aligned with text on lines without one.
            storage.addAttribute(.font, value: Self.markerFont, range: box)

            // Hanging indent: wrapped lines align with the text after the checkbox, not with the box.
            let paragraph = (storage.string as NSString).paragraphRange(for: box)
            let space = (" " as NSString).size(withAttributes: [.font: bodyFont]).width
            let startsWithDigit = r.length > 0 && (0x30...0x39).contains((storage.string as NSString).character(at: r.location))
            if startsWithDigit {
                // A numbered item: the number (styled with the list's other numbers, which gave the paragraph its
                // indents) comes first, then the box after a space. The text starts after the box and one more space,
                // and wrapped lines hang under it.
                let existing = (storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle) ?? baseParagraph
                let p = existing.mutableCopy() as! NSMutableParagraphStyle
                p.headIndent += Self.markerSide + space
                storage.addAttribute(.paragraphStyle, value: p, range: paragraph)
            } else {
                // Widen the gap after the box so the task text lines up with bullets and numbered lists.
                storage.addAttribute(.kern, value: listTextIndent - space - Self.markerSide, range: NSRange(location: NSMaxRange(box) - 1, length: 1))
                let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
                p.firstLineHeadIndent = 0
                p.headIndent = indentLeadingSpaces(before: r, in: storage) + listTextIndent
                storage.addAttribute(.paragraphStyle, value: p, range: paragraph)
            }
        }

        // Syntax characters: dimmed when visible (and collapsed entirely when inactive, see restyle).
        if case .details = span.kind { return } // (its markers are lines and text, styled above)
        if case .definition = span.kind { return }
        for m in span.markers where m.location + m.length <= storage.length {
            storage.addAttribute(.foregroundColor, value: Palette.syntaxNS, range: m)
        }
        // A list's numbers are the page's ink, like its bullets.
        if case .orderedMarker = span.kind, NSMaxRange(r) <= storage.length {
            storage.addAttribute(.foregroundColor, value: Palette.primaryAccentNS, range: r)
        }
        // A picture inside a line: its image syntax is all marker, but the character that makes room for the picture
        // must stay invisible (it would show as a grey `)` in front of the badge).
        if case .image = span.kind, r.length > 0, storage.attribute(.typtopInlineImage, at: NSMaxRange(r) - 1, effectiveRange: nil) != nil {
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: NSMaxRange(r) - 1, length: 1))
        }
    }

    private func addTraits(_ traits: NSFontDescriptor.SymbolicTraits, in range: NSRange, of storage: NSTextStorage) {
        mapFonts(in: range, of: storage) { font in
            let d = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
            return NSFont(descriptor: d, size: font.pointSize) ?? font
        }
    }

    private func mapFonts(in range: NSRange, of storage: NSTextStorage, _ transform: (NSFont) -> NSFont) {
        storage.enumerateAttribute(.font, in: range) { value, sub, _ in
            let font = (value as? NSFont) ?? bodyFont
            storage.addAttribute(.font, value: transform(font), range: sub)
        }
    }
}

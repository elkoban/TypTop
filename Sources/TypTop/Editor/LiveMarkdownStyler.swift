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

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: style == .formatted ? bodyFont : NSFont.monospacedSystemFont(ofSize: sourceSize, weight: .regular),
            .foregroundColor: Palette.primaryNS,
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

    /// How far each level of list indentation moves a list item to the right. One level = one space typed
    /// before the bullet or number.
    static let listLevelIndent: CGFloat = 20

    /// The spaces directly before a list marker (its indentation), each widened to one level.
    /// Returns how far the item is shifted.
    private func indentLeadingSpaces(before marker: NSRange, in storage: NSTextStorage) -> CGFloat {
        let text = storage.string as NSString
        var start = marker.location
        while start > 0, text.character(at: start - 1) == 0x20 { start -= 1 }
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
        spannedLength = storage.length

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
        for span in spans { apply(span, to: storage) }
        activeSpans = active(for: selection, in: storage.string as NSString)
        for (i, span) in spans.enumerated() where span.hidesMarkers && !activeSpans.contains(i) {
            for m in span.markers where NSMaxRange(m) <= storage.length {
                storage.addAttribute(.typtopHidden, value: true, range: m)
            }
        }
        applyHeadingMarkers(storage)
        storage.endEditing()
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
    private func applyHeadingMarkers(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        for (i, span) in spans.enumerated() {
            guard case .heading(let level) = span.kind, let opening = atxOpening(of: span, in: text),
                  NSMaxRange(opening) <= storage.length else { continue }
            storage.addAttribute(.typtopHidden, value: true, range: opening)
            let labelChar = NSRange(location: NSMaxRange(opening) - 1, length: 1)
            storage.addAttribute(.typtopHeadingLabel, value: level, range: labelChar)
            if activeSpans.contains(i) {
                storage.addAttribute(.typtopHeadingActive, value: true, range: labelChar)
            } else {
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

        func onlySpaces(before index: Int) -> Bool {
            (paragraph.location..<index).allSatisfy { [0x20, 0x09].contains(text.character(at: $0)) }
        }
        var markerEnd: Int?
        for span in spans {
            let marker: NSRange
            switch span.kind {
            case .bulletMarker, .orderedMarker, .taskCheckbox: marker = span.range
            case .heading: guard includeHeadings, let opening = atxOpening(of: span, in: text) else { continue }; marker = opening
            default: continue
            }
            guard marker.length > 0, marker.location >= paragraph.location, NSMaxRange(marker) <= contentEnd,
                  onlySpaces(before: marker.location) else { continue }
            markerEnd = max(markerEnd ?? 0, NSMaxRange(marker))
        }
        guard var textStart = markerEnd else { return nil }
        while textStart < contentEnd, [0x20, 0x09].contains(text.character(at: textStart)) { textStart += 1 }
        guard location < textStart else { return nil }
        return NSRange(location: paragraph.location, length: textStart - paragraph.location)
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

    private func active(for selection: NSRange, in text: NSString) -> Set<Int> {
        var result = Set<Int>()
        guard !readOnly, !suppressReveal else { return result }
        for (i, span) in spans.enumerated() where span.hidesMarkers {
            // A checklist's `- ` stays hidden even when the selection covers it: the cursor never stops there.
            if case .taskCheckbox = span.kind { continue }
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

    // MARK: Per-element styling

    private func apply(_ span: MarkdownSpan, to storage: NSTextStorage) {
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
            storage.addAttribute(.font, value: Typography.font(ofSize: size, weight: level <= 2 ? .bold : .semibold), range: r)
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

        case .inlineCode:
            mapFonts(in: r, of: storage) { .monospacedSystemFont(ofSize: $0.pointSize * 0.9, weight: .regular) }
            storage.addAttribute(.backgroundColor, value: Palette.codeBackgroundNS, range: r)

        case .link(let destination):
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: r)
            if readOnly, let destination, !destination.isEmpty {
                storage.addAttribute(.link, value: destination, range: r)
            }

        case .image:
            storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)

        case .blockQuote:
            storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.headIndent = 18
            p.firstLineHeadIndent = 18
            storage.addAttribute(.paragraphStyle, value: p, range: r)

        case .codeBlock:
            storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: bodySize * 0.85, weight: .regular), range: r)
            storage.addAttribute(.backgroundColor, value: Palette.codeBackgroundNS, range: r)
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = 1 + 0.15 * spacing
            storage.addAttribute(.paragraphStyle, value: p, range: r)

        case .listItem:
            break

        case .thematicBreak:
            break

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
            // Widen the gap after the box so the task text lines up with bullets and numbered lists.
            storage.addAttribute(.kern, value: listTextIndent - space - Self.markerSide, range: NSRange(location: NSMaxRange(box) - 1, length: 1))
            let p = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            p.firstLineHeadIndent = 0
            p.headIndent = indentLeadingSpaces(before: r, in: storage) + listTextIndent
            storage.addAttribute(.paragraphStyle, value: p, range: paragraph)
        }

        // Syntax characters: dimmed when visible (and collapsed entirely when inactive, see restyle).
        for m in span.markers where m.location + m.length <= storage.length {
            storage.addAttribute(.foregroundColor, value: Palette.tertiaryNS, range: m)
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

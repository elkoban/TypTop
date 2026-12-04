import AppKit
import TypTopCore

/// Hides the characters marked `typtopHidden` (zero width, nothing drawn), like the document's text view does. Used by the
/// cells of a table, which show bold, italic, code, keys… formatted, with the syntax hidden.
final class HiddenSyntaxLayoutDelegate: NSObject, NSLayoutManagerDelegate {
    static let shared = HiddenSyntaxLayoutDelegate()

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = layoutManager.textStorage, charIndex < storage.length,
              storage.attribute(.typtopHidden, at: charIndex, effectiveRange: nil) != nil else { return action }
        return .zeroAdvancement
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>, font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        var modified: [NSLayoutManager.GlyphProperty]?
        for i in 0..<glyphRange.length {
            let ci = charIndexes[i]
            guard ci < storage.length, storage.attribute(.typtopHidden, at: ci, effectiveRange: nil) != nil else { continue }
            if modified == nil { modified = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
            modified![i] = .controlCharacter
        }
        guard var newProps = modified else { return 0 }
        layoutManager.setGlyphs(glyphs, properties: &newProps, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        return glyphRange.length
    }
}

/// The text of a table cell with its inline Markdown: bold, italic, strikethrough, underline, highlight, code, keys and
/// links, styled like the document's. The syntax is hidden except around the cursor.
@MainActor
enum TableCellText {
    /// A cell's text view, on the same kind of layout manager as the document's (it draws the boxes of code and keys and the
    /// highlighter's stroke), with the hidden syntax taking no room.
    static func makeTextView() -> TableCellTextView {
        let storage = NSTextStorage()
        let layoutManager = CheckboxLayoutManager()
        layoutManager.delegate = HiddenSyntaxLayoutDelegate.shared
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        return TableCellTextView(frame: .zero, textContainer: container)
    }

    static func paragraphStyle(_ alignment: NSTextAlignment) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        return p
    }

    /// Styles `storage` (a cell's text) in place. `selection` is where the cursor is: the syntax of the elements it touches
    /// is shown.
    static func style(_ storage: NSTextStorage, font: NSFont, alignment: NSTextAlignment, selection: NSRange?) {
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: Palette.bodyNS, .paragraphStyle: paragraphStyle(alignment)], range: full)
        for span in MarkdownSpanParser.spans(in: storage.string) where NSMaxRange(span.range) <= storage.length {
            let r = span.range
            switch span.kind {
            case .strong: addTraits(.bold, in: r, of: storage)
            case .emphasis: addTraits(.italic, in: r, of: storage)
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
                storage.addAttribute(.foregroundColor, value: Palette.secondaryNS, range: r)
            case .underline: storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            case .highlight: storage.addAttribute(.typtopHighlight, value: true, range: r)
            case .inlineCode, .keyboard:
                mapFonts(in: r, of: storage) { Typography.monoFont(ofSize: $0.pointSize * 0.9) }
                if span.kind == .keyboard {
                    storage.addAttribute(.typtopKeyboardBox, value: true, range: r)
                    storage.addAttribute(.foregroundColor, value: Palette.primaryNS, range: r)
                } else {
                    storage.addAttribute(.typtopInlineCodeBox, value: true, range: r)
                }
                if let open = span.markers.first, let close = span.markers.last, NSMaxRange(open) <= close.location, close.length > 0 {
                    storage.addAttribute(.kern, value: LiveMarkdownStyler.inlineCodePaddingX, range: NSRange(location: NSMaxRange(open) - 1, length: 1))
                    storage.addAttribute(.kern, value: LiveMarkdownStyler.inlineCodePaddingX, range: NSRange(location: NSMaxRange(close) - 1, length: 1))
                }
            case .link: storage.addAttribute(.foregroundColor, value: Palette.rareAccentNS, range: r)
            case .escape: break // (only its backslash, hidden below)
            default: continue // (blocks and pictures aren't read in a cell)
            }
            let shown = selection.map { span.isActive(for: $0) } ?? false
            for marker in span.markers where NSMaxRange(marker) <= storage.length {
                if shown { storage.addAttribute(.foregroundColor, value: Palette.syntaxNS, range: marker) }
                else { storage.addAttribute(.typtopHidden, value: true, range: marker) }
            }
        }
        storage.endEditing()
    }

    /// The cell's text as it measures: syntax hidden, except around `selection` (the cursor of the cell being edited).
    static func measuring(_ text: String, font: NSFont, alignment: NSTextAlignment, selection: NSRange?) -> NSAttributedString {
        let storage = NSTextStorage(string: text.isEmpty ? " " : text)
        style(storage, font: font, alignment: alignment, selection: selection)
        return storage
    }

    private static func addTraits(_ traits: NSFontDescriptor.SymbolicTraits, in range: NSRange, of storage: NSTextStorage) {
        mapFonts(in: range, of: storage) { font in
            NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)), size: font.pointSize) ?? font
        }
    }

    private static func mapFonts(in range: NSRange, of storage: NSTextStorage, _ transform: (NSFont) -> NSFont) {
        storage.enumerateAttribute(.font, in: range) { value, sub, _ in
            if let font = value as? NSFont { storage.addAttribute(.font, value: transform(font), range: sub) }
        }
    }
}

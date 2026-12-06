import AppKit
import SwiftUI
import TypTopCore

/// Typing `/` on an empty line offers to insert a block: a code block, quote, list, table, toggle, image or definition list.
extension MarkdownTextView.Coordinator {
    enum SlashItem: CaseIterable {
        case codeBlock, blockQuote, bulletList, numberedList, checklist, table, toggle, image, definitionList

        var title: String {
            switch self {
            case .codeBlock: "Code Block"
            case .blockQuote: "Block Quote"
            case .bulletList: "Bulleted List"
            case .numberedList: "Numbered List"
            case .checklist: "Checklist"
            case .table: "Table"
            case .toggle: "Toggle"
            case .image: "Image"
            case .definitionList: "Definition List"
            }
        }
        var symbol: String {
            switch self {
            case .codeBlock: "chevron.left.forwardslash.chevron.right"
            case .blockQuote: "quote.closing"
            case .bulletList: "list.bullet"
            case .numberedList: "numbers"
            case .checklist: "checkmark.square"
            case .table: "tablecells"
            case .toggle: "chevron.right"
            case .image: "photo"
            case .definitionList: "text.book.closed"
            }
        }
        /// What replaces the `/`, and where the cursor goes in it (offset from its start). `nil` for a table, which asks first.
        var snippet: (text: String, cursor: Int, fromLineStart: Bool, selecting: Int)? {
            switch self {
            case .codeBlock: ("```\n\n```", 4, true, 0)
            case .blockQuote: ("> ", 2, false, 0)
            case .bulletList: ("- ", 2, false, 0)
            case .numberedList: ("1. ", 3, false, 0)
            case .checklist: ("- [ ] ", 6, false, 0)
            case .table: nil
            case .toggle: ("<details open>\n<summary>Toggle title</summary>\nDetails\n</details>", 24, true, 12)
            case .image: ("![Alt text](image.png)", 2, false, 8)
            case .definitionList: ("Term to define\n: What the term means", 0, false, 14)
            }
        }
    }

    /// Whether a `/` typed in `range` starts a line of its own (nothing else on the line): the menu is for that case only.
    func isSlashAtEmptyLine(_ replacement: String?, in range: NSRange, of text: NSString) -> Bool {
        guard replacement == "/", range.length == 0, styler.style == .formatted, !parent.readOnly, range.location <= text.length else { return false }
        let line = text.lineRange(for: NSRange(location: range.location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        let before = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
        let after = text.substring(with: NSRange(location: range.location, length: end - range.location))
        guard before.allSatisfy({ $0 == " " || $0 == "\t" }), after.isEmpty else { return false }
        // Not inside a code block's lines.
        return !styler.codeBlocks.contains { block in
            let content = block.content
            return range.location >= content.location && range.location <= NSMaxRange(content)
        }
    }

    private func lineContentEnd(after location: Int, in text: NSString) -> Int {
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        return end
    }

    /// The native menu of blocks for the `/` at `location`: an icon and a name for each.
    func makeSlashMenu(slashAt location: Int) -> NSMenu {
        let menu = NSMenu(title: "Insert")
        menu.addItem(.sectionHeader(title: "Insert"))
        for (index, item) in SlashItem.allCases.enumerated() {
            let menuItem = NSMenuItem(title: item.title, action: #selector(chooseSlashMenuItem(_:)), keyEquivalent: "")
            menuItem.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
            // macOS 27 hides menu item images unless an item asks for its image to be shown.
            if #available(macOS 27.0, *) { menuItem.preferredImageVisibility = .visible }
            menuItem.tag = index
            menuItem.representedObject = location
            menuItem.target = self
            menu.addItem(menuItem)
        }
        return menu
    }

    /// Pops the menu up just below the `/` at `location`. The arrow keys, Return and Escape work as in any
    /// menu, and typing a name's first letters jumps to it. Escape leaves the `/` as typed.
    func showSlashMenu(at location: Int) {
        guard let textView, let lm = textView.layoutManager,
              location < (textView.string as NSString).length,
              (textView.string as NSString).character(at: location) == 0x2F else { return }
        let menu = makeSlashMenu(slashAt: location)
        let glyph = lm.glyphIndexForCharacter(at: location)
        let line = lm.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let x = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + lm.location(forGlyphAt: glyph).x
        let origin = textView.textContainerOrigin
        let point = NSPoint(x: origin.x + x - 8, y: origin.y + line.maxY + 4) // flipped: below the line
        if let present = presentSlashMenu {
            present(menu, point, textView)
        } else {
            menu.popUp(positioning: nil, at: point, in: textView)
        }
    }

    @objc func chooseSlashMenuItem(_ sender: NSMenuItem) {
        guard let location = sender.representedObject as? Int, SlashItem.allCases.indices.contains(sender.tag) else { return }
        insertSlashItem(SlashItem.allCases[sender.tag], slashAt: location)
        textView?.window?.makeFirstResponder(textView)
    }

    /// Replaces the `/` at `slashAt` with the chosen block.
    func insertSlashItem(_ item: SlashItem, slashAt location: Int) {
        guard let textView, textView.isEditable else { return }
        let text = textView.string as NSString
        guard location < text.length, text.character(at: location) == 0x2F else { return }
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        guard let snippet = item.snippet else {
            // A table: three columns, a header row and three more, left aligned.
            insertTable(columns: 3, rows: 4, alignment: .left, slashAt: location)
            return
        }
        let start = snippet.fromLineStart ? lineStart : location
        let range = NSRange(location: start, length: lineContentEnd(after: location, in: text) - start) // the `/` and what was typed after it
        textView.insertText(snippet.text, replacementRange: range)
        textView.setSelectedRange(NSRange(location: start + snippet.cursor, length: snippet.selecting))
    }

    /// Writes a new table in place of the `/` and puts the cursor in its first cell.
    func insertTable(columns: Int, rows: Int, alignment: TableModel.Alignment, slashAt location: Int) {
        guard let textView, textView.isEditable else { return }
        let text = textView.string as NSString
        guard location < text.length, text.character(at: location) == 0x2F else { return }
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        let contentEnd = lineContentEnd(after: location, in: text)
        let hasLineBreak = NSMaxRange(line) > contentEnd
        let markdown = TableModel.blank(columns: columns, rows: rows, alignment: alignment).markdown() + (hasLineBreak ? "" : "\n")
        textView.insertText(markdown, replacementRange: NSRange(location: line.location, length: contentEnd - line.location))
        // The table's view is placed once the text has been laid out.
        let start = line.location
        DispatchQueue.main.async { [weak self] in
            self?.syncTableViews(force: true)
            self?.focusTable(startingAt: start)
        }
    }
}

import AppKit
import SwiftUI
import TypTopCore

/// Typing `/` on an empty line offers to insert a block: a code block, quote, list or table.
extension MarkdownTextView.Coordinator {
    enum SlashItem: CaseIterable {
        case codeBlock, blockQuote, bulletList, numberedList, checklist, table, toggle

        var title: String {
            switch self {
            case .codeBlock: "Code Block"
            case .blockQuote: "Block Quote"
            case .bulletList: "Bulleted List"
            case .numberedList: "Numbered List"
            case .checklist: "Checklist"
            case .table: "Table"
            case .toggle: "Toggle"
            }
        }
        var symbol: String {
            switch self {
            case .codeBlock: "chevron.left.forwardslash.chevron.right"
            case .blockQuote: "text.quote"
            case .bulletList: "list.bullet"
            case .numberedList: "list.number"
            case .checklist: "checklist"
            case .table: "tablecells"
            case .toggle: "chevron.right"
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

    /// The items whose title contains what was typed after the `/`.
    static func slashItems(matching query: String) -> [SlashItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return SlashItem.allCases }
        return SlashItem.allCases.filter { $0.title.lowercased().contains(q) }
    }

    /// What was typed after the `/` on its line.
    private func slashQuery() -> String? {
        guard let textView, let start = slashStart else { return nil }
        let text = textView.string as NSString
        guard start < text.length, text.character(at: start) == 0x2F else { return nil }
        let end = lineContentEnd(after: start, in: text)
        return text.substring(with: NSRange(location: start + 1, length: end - start - 1))
    }

    private func lineContentEnd(after location: Int, in text: NSString) -> Int {
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        return end
    }

    /// Shows the list of blocks under the `/` at `location`. It is a small panel of its own, so the text view keeps
    /// the keyboard: typing after the `/` narrows the list, the arrow keys and Return choose, Escape closes it.
    func showSlashMenu(at location: Int) {
        guard let textView, location < (textView.string as NSString).length,
              (textView.string as NSString).character(at: location) == 0x2F, let window = textView.window else { return }
        dismissSlashMenu()
        slashStart = location
        let model = SlashMenuModel(items: SlashItem.allCases)
        model.onChoose = { [weak self] item in self?.chooseSlashItem(item) }
        slashModel = model
        let host = NSHostingView(rootView: SlashMenuView(model: model))
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = host
        slashPanel = panel
        window.addChildWindow(panel, ordered: .above)
        positionSlashPanel()
    }

    private func positionSlashPanel() {
        guard let textView, let panel = slashPanel, let start = slashStart, let window = textView.window else { return }
        let caret = textView.firstRect(forCharacterRange: NSRange(location: start, length: 1), actualRange: nil)
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        var origin = NSPoint(x: caret.minX, y: caret.minY - size.height - 4)
        if let screen = window.screen?.visibleFrame, origin.y < screen.minY { origin.y = caret.maxY + 4 } // no room below
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }

    func dismissSlashMenu() {
        if let panel = slashPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        slashPanel = nil
        slashModel = nil
        slashStart = nil
    }

    /// The text changed while the list is open: narrow it, or close it when the `/` is gone or nothing matches.
    func updateSlashMenu() {
        guard slashPanel != nil else { return }
        guard let query = slashQuery() else { dismissSlashMenu(); return }
        let items = Self.slashItems(matching: query)
        guard !items.isEmpty, !query.contains(" ") else { dismissSlashMenu(); return }
        slashModel?.items = items
        slashModel?.selected = min(slashModel?.selected ?? 0, items.count - 1)
        DispatchQueue.main.async { [weak self] in self?.positionSlashPanel() }
    }

    /// Keeps the list only while the cursor is on the `/` line, after the slash.
    func validateSlashMenu() {
        guard slashPanel != nil, let textView, let start = slashStart else { return }
        let text = textView.string as NSString
        let cursor = textView.selectedRange()
        guard start < text.length, cursor.length == 0, cursor.location > start,
              cursor.location <= lineContentEnd(after: start, in: text) else { dismissSlashMenu(); return }
    }

    /// Arrow keys, Return and Escape while the list is open. Returns whether it handled the key.
    func handleSlashKey(_ selector: Selector) -> Bool {
        guard slashPanel != nil, let model = slashModel else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): model.selected = (model.selected + 1) % max(model.items.count, 1)
        case #selector(NSResponder.moveUp(_:)): model.selected = (model.selected - 1 + model.items.count) % max(model.items.count, 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if model.items.indices.contains(model.selected) { chooseSlashItem(model.items[model.selected]) }
        case #selector(NSResponder.cancelOperation(_:)): dismissSlashMenu()
        default: return false
        }
        return true
    }

    private func chooseSlashItem(_ item: SlashItem) {
        guard let start = slashStart else { return }
        dismissSlashMenu()
        insertSlashItem(item, slashAt: start)
        textView?.window?.makeFirstResponder(textView)
    }

    /// Replaces the `/` at `slashAt` with the chosen block.
    func insertSlashItem(_ item: SlashItem, slashAt location: Int) {
        guard let textView, textView.isEditable else { return }
        let text = textView.string as NSString
        guard location < text.length, text.character(at: location) == 0x2F else { return }
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        guard let snippet = item.snippet else { askForTable(slashAt: location); return }
        let start = snippet.fromLineStart ? lineStart : location
        let range = NSRange(location: start, length: lineContentEnd(after: location, in: text) - start) // the `/` and what was typed after it
        textView.insertText(snippet.text, replacementRange: range)
        textView.setSelectedRange(NSRange(location: start + snippet.cursor, length: snippet.selecting))
    }

    private func askForTable(slashAt location: Int) {
        guard let textView, let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let view = TableSetupView { [weak self, weak popover] columns, rows, alignment in
            popover?.close()
            self?.insertTable(columns: columns, rows: rows, alignment: alignment, slashAt: location)
        }
        popover.contentViewController = NSHostingController(rootView: view)
        let glyph = lm.glyphIndexForCharacter(at: location)
        var rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
        let origin = textView.textContainerOrigin
        rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        popover.show(relativeTo: rect, of: textView, preferredEdge: .maxY)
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

/// The small form that asks how big the new table is and how its columns are aligned.
struct TableSetupView: View {
    var onInsert: (Int, Int, TableModel.Alignment) -> Void
    @State private var columns = 3
    @State private var rows = 3
    @State private var alignment = TableModel.Alignment.left

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Table").font(.headline)
            Stepper("Columns: \(columns)", value: $columns, in: 1...12)
            Stepper("Rows: \(rows)", value: $rows, in: 1...50)
            Picker("Alignment", selection: $alignment) {
                Image(systemName: "text.alignleft").tag(TableModel.Alignment.left)
                Image(systemName: "text.aligncenter").tag(TableModel.Alignment.center)
                Image(systemName: "text.alignright").tag(TableModel.Alignment.right)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Spacer()
                Button("Insert") { onInsert(columns, rows, alignment) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 230)
    }
}

/// What the list of blocks shows and what is chosen in it.
@MainActor
final class SlashMenuModel: ObservableObject {
    @Published var items: [MarkdownTextView.Coordinator.SlashItem]
    @Published var selected = 0
    var onChoose: ((MarkdownTextView.Coordinator.SlashItem) -> Void)?
    init(items: [MarkdownTextView.Coordinator.SlashItem]) { self.items = items }
}

/// The list: an icon and a name for each block.
struct SlashMenuView: View {
    @ObservedObject var model: SlashMenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 14))
                        .frame(width: 20)
                        .foregroundStyle(index == model.selected ? Color.white : Color.secondary)
                    Text(item.title)
                        .foregroundStyle(index == model.selected ? Color.white : Color.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(index == model.selected ? Palette.accent : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture { model.onChoose?(item) }
            }
        }
        .padding(6)
        .frame(width: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
    }
}

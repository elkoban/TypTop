import AppKit
import SwiftUI
import TypTopCore

/// Typing `:` and a letter offers emoji: a small list under the cursor that narrows as you type. Up and Down choose,
/// Return or Tab put the emoji in place of what was typed, Escape closes the list.
extension MarkdownTextView.Coordinator {
    /// The `:` that starts the shortcode being typed, and what has been typed after it, if the cursor is at the end of one.
    /// The colon must start a word (a time like `10:30` or a link's `https:` is not one) and sit outside code.
    func emojiQuery(in textView: NSTextView) -> (colon: Int, query: String)? {
        guard textView.isEditable, styler.style == .formatted, textView.selectedRange().length == 0 else { return nil }
        let text = textView.string as NSString
        let cursor = textView.selectedRange().location
        guard cursor <= text.length else { return nil }
        var i = cursor
        while i > 0, let scalar = Unicode.Scalar(text.character(at: i - 1)), "abcdefghijklmnopqrstuvwxyz0123456789_+-".unicodeScalars.contains(scalar)
                || ("A"..."Z").contains(scalar) { i -= 1 }
        guard i > 0, i < cursor, text.character(at: i - 1) == 0x3A else { return nil }
        let colon = i - 1
        // A word starts at the colon: it follows nothing, a space or an opening bracket.
        if colon > 0, let before = Unicode.Scalar(text.character(at: colon - 1)), !(before == " " || before == "\t" || before == "\n" || before == "(" || before == "[") { return nil }
        let query = text.substring(with: NSRange(location: colon + 1, length: cursor - colon - 1))
        guard query.contains(where: \.isLetter) else { return nil } // "at least one letter"
        // Not in code.
        if styler.codeBlocks.contains(where: { colon >= $0.content.location && colon <= NSMaxRange($0.content) }) { return nil }
        if styler.spansLength == text.length, styler.spans.contains(where: { $0.kind == .inlineCode && NSLocationInRange(colon, $0.range) }) { return nil }
        return (colon, query)
    }

    /// Shows, narrows or closes the list after the text changed.
    func updateEmojiSuggestions() {
        guard let textView, let (colon, query) = emojiQuery(in: textView) else { dismissEmojiSuggestions(); return }
        let matches = EmojiShortcodes.matches(for: query)
        guard !matches.isEmpty, let window = textView.window else { dismissEmojiSuggestions(); return }
        emojiColon = colon
        if let model = emojiModel {
            model.matches = matches
            model.selected = min(model.selected, matches.count - 1)
        } else {
            let model = EmojiMenuModel(matches: matches)
            model.onChoose = { [weak self] match in self?.chooseEmoji(match) }
            emojiModel = model
            let host = NSHostingView(rootView: EmojiMenuView(model: model))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.contentView = host
            emojiPanel = panel
            window.addChildWindow(panel, ordered: .above)
        }
        DispatchQueue.main.async { [weak self] in self?.positionEmojiPanel() }
    }

    private func positionEmojiPanel() {
        guard let textView, let panel = emojiPanel, let colon = emojiColon, let window = textView.window else { return }
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let caret = textView.firstRect(forCharacterRange: NSRange(location: colon, length: 1), actualRange: nil)
        var origin = NSPoint(x: caret.minX, y: caret.minY - size.height - 4)
        if let screen = window.screen?.visibleFrame, origin.y < screen.minY { origin.y = caret.maxY + 4 } // no room below
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }

    func dismissEmojiSuggestions() {
        if let panel = emojiPanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        emojiPanel = nil
        emojiModel = nil
        emojiColon = nil
    }

    /// The cursor moved off the shortcode being typed.
    func validateEmojiSuggestions() {
        guard emojiPanel != nil, let textView else { return }
        guard let (colon, _) = emojiQuery(in: textView), colon == emojiColon else { dismissEmojiSuggestions(); return }
    }

    /// Arrow keys, Return, Tab and Escape while the list is open. Returns whether it handled the key.
    func handleEmojiKey(_ selector: Selector) -> Bool {
        guard emojiPanel != nil, let model = emojiModel else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): model.selected = (model.selected + 1) % max(model.matches.count, 1)
        case #selector(NSResponder.moveUp(_:)): model.selected = (model.selected - 1 + model.matches.count) % max(model.matches.count, 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if model.matches.indices.contains(model.selected) { chooseEmoji(model.matches[model.selected]) }
        case #selector(NSResponder.cancelOperation(_:)): dismissEmojiSuggestions()
        default: return false
        }
        return true
    }

    /// Puts the emoji where the shortcode was typed.
    func chooseEmoji(_ match: EmojiShortcodes.Match) {
        guard let textView, let colon = emojiColon else { return }
        let cursor = textView.selectedRange().location
        dismissEmojiSuggestions()
        guard cursor >= colon else { return }
        textView.insertText(match.emoji, replacementRange: NSRange(location: colon, length: cursor - colon))
        textView.window?.makeFirstResponder(textView)
    }
}

/// What the list shows and what is picked in it.
@MainActor
final class EmojiMenuModel: ObservableObject {
    @Published var matches: [EmojiShortcodes.Match]
    @Published var selected = 0
    var onChoose: ((EmojiShortcodes.Match) -> Void)?
    init(matches: [EmojiShortcodes.Match]) { self.matches = matches }
}

/// The list: an emoji and its shortcode for each match.
struct EmojiMenuView: View {
    @ObservedObject var model: EmojiMenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.matches.enumerated()), id: \.offset) { index, match in
                HStack(spacing: 10) {
                    Text(match.emoji).font(.system(size: 18)).frame(width: 26)
                    Text(":" + match.name + ":")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(index == model.selected ? Palette.hoverSubtle : Color.clear)) // (a faint wash, not a solid colour)
                .contentShape(Rectangle())
                .onTapGesture { model.onChoose?(match) }
            }
        }
        .padding(6)
        .frame(width: 250)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
    }
}

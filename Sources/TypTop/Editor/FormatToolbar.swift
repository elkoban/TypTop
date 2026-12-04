import AppKit
import TypTopCore

/// A small bar of formatting buttons that floats above selected text in the formatted view: bold, italic,
/// strikethrough, code and link. A button is on when all of the selection has that format; clicking it takes the
/// format away, or gives it to all of the selection (see `InlineFormatting`). The same actions are in the Format menu.
@MainActor
final class FormatToolbar: NSObject {
    /// All the buttons, in order. `nil` is the link.
    static let allItems: [(format: InlineFormat?, symbol: String, title: String)] = [
        (.bold, "bold", "Bold (⌘B)"),
        (.italic, "italic", "Italic (⌘I)"),
        (.underline, "underline", "Underline (⌘U)"),
        (.strikethrough, "strikethrough", "Strikethrough (⇧⌘X)"),
        (.highlight, "highlighter", "Highlight (⇧⌘H)"),
        (.subscript, "textformat.subscript", "Subscript (⌃⌘-)"),
        (.superscript, "textformat.superscript", "Superscript (⌃⌘=)"),
        (.code, "chevron.left.forwardslash.chevron.right", "Code (⌘E)"),
        (nil, "link", "Link (⌘K)"),
    ]

    /// The buttons this bar has: TypTop's own syntax only while it's on.
    let items: [(format: InlineFormat?, symbol: String, title: String)]
    /// Whether the bar was made with TypTop's own syntax (it is made again when that changes).
    let hasCustomSyntax: Bool

    let panel: NSPanel
    /// One borderless icon button per item (no background of its own: the strip is the background).
    let buttons: [ToolbarButton]
    /// Called with the button that was clicked.
    var onChoose: ((InlineFormat?) -> Void)?
    private var shownState: [Bool] = []
    private var observers: [NSObjectProtocol] = []

    init(customSyntax: Bool) {
        hasCustomSyntax = customSyntax
        let items = Self.allItems.filter { customSyntax || $0.format?.isCustomSyntax != true }
        self.items = items
        let side: CGFloat = 28
        let padding: CGFloat = 5
        buttons = items.enumerated().map { i, item in
            let button = ToolbarButton(frame: NSRect(x: padding + CGFloat(i) * side, y: padding, width: side, height: side))
            button.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.title)
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.toolTip = item.title
            button.tag = i
            button.wantsLayer = true
            button.layer?.cornerRadius = side / 2 // round like the strip: a lit (on) format's tint is a circle
            return button
        }
        let size = NSSize(width: CGFloat(items.count) * side + 2 * padding, height: side + 2 * padding)
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        buttons.forEach(content.addSubview)
        let background: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: content.frame)
            glass.cornerRadius = size.height / 2
            glass.contentView = content
            background = glass
        } else {
            let effect = NSVisualEffectView(frame: content.frame)
            effect.material = .menu
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 10
            effect.addSubview(content)
            background = effect
        }
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = background
        super.init()
        for button in buttons {
            button.target = self
            button.action = #selector(clicked(_:))
        }
    }

    var isVisible: Bool { panel.parent != nil }

    /// Shows the bar at `origin` (screen coordinates) with the buttons that are on lit.
    func show(_ state: InlineFormatting.State, at origin: NSPoint, in window: NSWindow) {
        shownState = items.map { item in
            if let format = item.format { return state.active.contains(format) }
            return state.isLink
        }
        for (button, on) in zip(buttons, shownState) { button.isOn = on }
        buttons.last?.isEnabled = state.isLink || state.canLink
        panel.setFrameOrigin(origin)
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        guard let parent = panel.parent else { return }
        parent.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Keeps the bar in place while the text scrolls or the window changes, and hides it when the window is left.
    func watch(_ scrollView: NSScrollView?, window: NSWindow?, update: @escaping () -> Void) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let center = NotificationCenter.default
        if let clip = scrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in
                MainActor.assumeIsolated { update() }
            })
        }
        if let window {
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { update() }
            })
            observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            })
        }
    }

    @objc private func clicked(_ sender: NSButton) {
        guard items.indices.contains(sender.tag) else { return }
        onChoose?(items[sender.tag].format) // the selection's new state lights the buttons once the edit is made
    }

    deinit {
        let observers = observers
        MainActor.assumeIsolated { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

extension MarkdownTextView.Coordinator {
    /// Shows, moves or hides the formatting bar to match the selection. It shows only for a finished selection
    /// (not while the mouse is still dragging it) of text that can be formatted, in the editable formatted view.
    func updateFormatToolbar() {
        guard let textView, let window = textView.window, styler.style == .formatted, textView.isEditable,
              window.isKeyWindow, window.firstResponder === textView, !isMouseButtonDown(),
              textView.selectedRange().length > 0,
              let state = InlineFormatting.state(in: textView.string, selection: textView.selectedRange()) else {
            formatToolbar?.hide()
            return
        }
        let toolbar: FormatToolbar
        if let existing = formatToolbar, existing.hasCustomSyntax == MarkdownSpanParser.customSyntax {
            toolbar = existing
        } else {
            formatToolbar?.hide()
            toolbar = FormatToolbar(customSyntax: MarkdownSpanParser.customSyntax)
            toolbar.onChoose = { [weak self] format in
                if let format { self?.applyInlineFormat(format) } else { self?.toggleLinkFormat() }
            }
            formatToolbar = toolbar
        }
        guard let origin = formatToolbarOrigin() else { toolbar.hide(); return }
        if !toolbar.isVisible {
            toolbar.watch(textView.enclosingScrollView, window: window) { [weak self] in self?.updateFormatToolbar() }
        }
        toolbar.show(state, at: origin, in: window)
    }

    /// Where the bar goes (screen coordinates): centred above the selection's first line, or below its last line when
    /// there is no room above. `nil` when the selection is scrolled out of view.
    func formatToolbarOrigin() -> NSPoint? {
        guard let textView, let window = textView.window, let scrollView = textView.enclosingScrollView else { return nil }
        guard let size = formatToolbar?.panel.frame.size else { return nil }
        let selection = textView.selectedRange()
        let first = textView.firstRect(forCharacterRange: NSRange(location: selection.location, length: selection.length), actualRange: nil)
        let lastChar = NSRange(location: max(NSMaxRange(selection) - 1, selection.location), length: 1)
        let last = textView.firstRect(forCharacterRange: lastChar, actualRange: nil)
        // The part of the text that is visible, below the toolbar of the window.
        let clip = scrollView.contentView
        var visible = window.convertToScreen(clip.convert(clip.bounds, to: nil))
        visible.size.height -= scrollView.contentInsets.top
        let gap: CGFloat = 6
        var origin = NSPoint(x: first.midX - size.width / 2, y: first.maxY + gap)
        if origin.y + size.height > visible.maxY {
            origin.y = last.minY - gap - size.height
            if origin.y < visible.minY { return nil }
        }
        if first.maxY < visible.minY { return nil }
        let frame = window.frame
        origin.x = min(max(origin.x, frame.minX + 8), frame.maxX - size.width - 8)
        return origin
    }

    // MARK: Applying

    /// Toggles `format` on the selection (see `InlineFormatting`). With nothing selected it acts on the word the
    /// cursor is in; outside a word it does nothing.
    func applyInlineFormat(_ format: InlineFormat) {
        guard let range = formattingRange() else { NSSound.beep(); return }
        let caret = textView?.selectedRange()
        guard !format.isCustomSyntax || MarkdownSpanParser.customSyntax,
              let textView, let edit = InlineFormatting.toggle(format, in: textView.string, selection: range) else { NSSound.beep(); return }
        let name = switch format {
        case .bold: "Bold"; case .italic: "Italic"; case .strikethrough: "Strikethrough"; case .code: "Code"
        case .highlight: "Highlight"; case .underline: "Underline"
        case .subscript: "Subscript"; case .superscript: "Superscript"
        }
        apply(edit, named: name)
        // A word formatted from a plain cursor keeps the cursor where it was in the word.
        if let caret, caret.length == 0 {
            let offset = caret.location - range.location
            textView.setSelectedRange(NSRange(location: min(edit.selection.location + offset, NSMaxRange(edit.selection)), length: 0))
        }
    }

    /// Adds a link around the selection (the cursor goes where the address is typed), or removes the link it is in.
    func toggleLinkFormat() {
        guard let textView, let range = formattingRange(),
              let edit = InlineFormatting.toggleLink(in: textView.string, selection: range) else { NSSound.beep(); return }
        apply(edit, named: "Link")
    }

    /// The selection, or the word the cursor is in.
    private func formattingRange() -> NSRange? {
        guard let textView, textView.isEditable, styler.style == .formatted else { return nil }
        let selection = textView.selectedRange()
        if selection.length > 0 { return selection }
        let word = textView.selectionRange(forProposedRange: selection, granularity: .selectByWord)
        let text = (textView.string as NSString).substring(with: word)
        guard word.length > 0, word.location < selection.location || NSMaxRange(word) > selection.location,
              text.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return word
    }

    private func apply(_ edit: InlineFormatting.Edit, named name: String) {
        guard let textView, let storage = textView.textStorage,
              textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.didChangeText()
        textView.undoManager?.setActionName(name)
        textView.setSelectedRange(edit.selection)
        updateFormatToolbar()
    }
}

/// The Format menu's actions; they reach the text view through the responder chain.
extension LiveTextView {
    private var formatting: MarkdownTextView.Coordinator? { delegate as? MarkdownTextView.Coordinator }

    @objc func formatBold(_ sender: Any?) { formatting?.applyInlineFormat(.bold) }
    @objc func formatItalic(_ sender: Any?) { formatting?.applyInlineFormat(.italic) }
    @objc func formatStrikethrough(_ sender: Any?) { formatting?.applyInlineFormat(.strikethrough) }
    @objc func formatCode(_ sender: Any?) { formatting?.applyInlineFormat(.code) }
    @objc func formatHighlight(_ sender: Any?) { formatting?.applyInlineFormat(.highlight) }
    @objc func formatUnderline(_ sender: Any?) { formatting?.applyInlineFormat(.underline) }
    @objc func formatSubscript(_ sender: Any?) { formatting?.applyInlineFormat(.subscript) }
    @objc func formatSuperscript(_ sender: Any?) { formatting?.applyInlineFormat(.superscript) }
    @objc func formatLink(_ sender: Any?) { formatting?.toggleLinkFormat() }
}

/// A button of the formatting bar: just its icon, a round tint when its format is on (selection-wash) or under the
/// pointer (hover-subtle).
final class ToolbarButton: NSButton {
    var isOn = false { didSet { refresh() } }
    private var isHovering = false { didSet { refresh() } }
    override var isEnabled: Bool { didSet { refresh() } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    private func refresh() {
        let hover = isHovering && isEnabled
        layer?.backgroundColor = hover ? Palette.hoverSubtleNS.cgColor : isOn ? Palette.selectionWashNS.cgColor : nil
        contentTintColor = isOn || hover ? Palette.primaryNS : Palette.secondaryNS
    }
}

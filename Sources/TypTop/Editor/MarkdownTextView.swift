import AppKit
import SwiftUI

/// The editor used for both the live "Formatted" view and the plain "Source" view.
/// Built on TextKit 1 (NSTextView + NSLayoutManager) because it lets us collapse syntax
/// characters to zero-width glyphs without changing the underlying text.
struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    var style: LiveMarkdownStyler.Style
    /// Identifies the open file; when it changes we reset scroll position and undo history.
    var documentID: AnyHashable
    var topInset: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.delegate = c
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = LiveTextView(frame: .zero, textContainer: container)
        textView.delegate = c
        textView.onMouseUp = { [weak c] in c?.revealForSelection() }
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .controlAccentColor
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.documentView = textView
        // We position content below the toolbar ourselves; it still scrolls under the glass.
        scrollView.automaticallyAdjustsContentInsets = false

        c.textView = textView
        c.styler.style = style
        c.load(text, documentID: documentID)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self

        if scrollView.contentInsets.top != topInset {
            scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            if c.needsScrollToTop { c.scrollToTop(scrollView) }
        }

        if documentID != c.documentID || text != c.lastSyncedText {
            c.load(text, documentID: documentID)
            c.scrollToTop(scrollView)
        } else if style != c.styler.style {
            c.styler.style = style
            c.restyle()
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
        var parent: MarkdownTextView
        let styler = LiveMarkdownStyler()
        weak var textView: LiveTextView?
        var lastSyncedText = ""
        var documentID: AnyHashable?
        var needsScrollToTop = true
        /// True between "text will change" and "text did change"; selection updates wait until then.
        private var isEditingText = false
        /// True while `load` swaps in new text; selection notifications are ignored until restyled.
        private var isLoadingText = false

        init(_ parent: MarkdownTextView) { self.parent = parent }

        func load(_ text: String, documentID: AnyHashable) {
            guard let textView else { return }
            let isNewDocument = documentID != self.documentID
            self.documentID = documentID
            styler.style = parent.style
            lastSyncedText = text
            let selection = isNewDocument ? NSRange(location: 0, length: 0) : textView.selectedRange()
            // Replacing the text posts a selection change while the styler still holds the old
            // text's spans; don't let that apply stale ranges (restyle() below re-parses).
            styler.reset()
            isLoadingText = true
            textView.string = text
            isLoadingText = false
            if isNewDocument { textView.undoManager?.removeAllActions() }
            let clamped = NSRange(location: min(selection.location, (text as NSString).length), length: 0)
            textView.setSelectedRange(clamped)
            restyle()
            needsScrollToTop = isNewDocument
        }

        func restyle() {
            guard let textView, let storage = textView.textStorage else { return }
            styler.restyle(storage, selection: textView.selectedRange())
            textView.typingAttributes = styler.baseAttributes
        }

        func scrollToTop(_ scrollView: NSScrollView) {
            guard needsScrollToTop else { return }
            needsScrollToTop = false
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: -scrollView.contentInsets.top))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        /// Reveal markers of the element under the cursor, collapse the ones it left.
        func revealForSelection() {
            guard !isEditingText, !isLoadingText, let textView, let storage = textView.textStorage else { return }
            // While the mouse is still dragging a selection, wait for mouse-up so text doesn't shift under it.
            if NSEvent.pressedMouseButtons & 1 != 0 { return }
            styler.selectionChanged(storage, selection: textView.selectedRange())
        }

        // NSTextViewDelegate

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            isEditingText = true
            return true
        }

        func textDidChange(_ notification: Notification) {
            isEditingText = false
            guard let textView else { return }
            restyle()
            lastSyncedText = textView.string
            parent.text = lastSyncedText
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            revealForSelection()
        }

        // NSLayoutManagerDelegate: collapse hidden markers to null (zero-width, undrawn) glyphs.

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                           properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                           characterIndexes charIndexes: UnsafePointer<Int>,
                           font aFont: NSFont,
                           forGlyphRange glyphRange: NSRange) -> Int {
            guard let storage = layoutManager.textStorage else { return 0 }
            var modified: [NSLayoutManager.GlyphProperty]?
            for i in 0..<glyphRange.length {
                let ci = charIndexes[i]
                guard ci < storage.length,
                      storage.attribute(.typtopHidden, at: ci, effectiveRange: nil) != nil else { continue }
                if modified == nil { modified = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
                modified![i] = .null
            }
            guard var newProps = modified else { return 0 }
            layoutManager.setGlyphs(glyphs, properties: &newProps, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
            return glyphRange.length
        }
    }
}

/// NSTextView with a centred, readable text column and a mouse-up hook.
final class LiveTextView: NSTextView {
    var onMouseUp: (() -> Void)?
    var maxColumnWidth: CGFloat = 760

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event) // returns when the mouse button is released
        onMouseUp?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = max(28, (newSize.width - maxColumnWidth) / 2)
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: 28)
        }
    }
}

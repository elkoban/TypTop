import AppKit
import TypTopCore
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
    /// Preview mode: looks exactly like Formatted, but can't be edited and never reveals syntax.
    var readOnly = false
    /// Folder of the document, for resolving relative links clicked in Preview.
    var baseURL: URL? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator

        let storage = NSTextStorage()
        let layoutManager = CheckboxLayoutManager()
        // Lay out only what is needed (what is visible, or asked about): a change near the top of a long document then
        // doesn't lay out everything below it again.
        layoutManager.allowsNonContiguousLayout = true
        layoutManager.delegate = c
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = LiveTextView(frame: .zero, textContainer: container)
        textView.delegate = c
        textView.onMouseUp = { [weak c] in
            c?.revealForSelection(userInitiated: true)
            c?.updateFormatToolbar()
        }
        textView.onPasteCodeBlock = { [weak c, weak textView] text in
            guard let c, let textView else { return false }
            return c.insertCodeBlock(text, in: textView)
        }
        textView.dropHostForCodeBlock = { [weak c] text, location, move in c?.codeBlockDropHost(text, at: location, moveFromSelection: move) }
        textView.dropLineAfterElement = { [weak c] location in c?.dropLine(afterElementAt: location) }
        textView.onDropCodeBlock = { [weak c] text, location, move in c?.dropCodeBlock(text, at: location, moveFromSelection: move) ?? false }
        textView.onInsertText = { [weak c, weak textView] string, _ in
            guard let c, let textView else { return false }
            return c.typeInEmptyBlock(string, in: textView)
        }
        textView.onSelectCodeBlock = { [weak c] location in c?.selectCodeBlock(location: location) }
        textView.onChangeCodeLanguage = { [weak c] location, language in c?.setCodeLanguage(blockLocation: location, to: language) }
        textView.onChangeHeadingLevel = { [weak c] labelCharacter, level in c?.setHeadingLevel(labelCharacter: labelCharacter, to: level) }
        textView.checkboxRects = { [weak c] in c?.checkboxHitAreas().map(\.rect) ?? [] }
        textView.onCheckboxClick = { [weak c] point in c?.toggleCheckbox(at: point) ?? false }
        textView.summaryRects = { [weak c] in c?.summaryRects().map(\.rect) ?? [] }
        textView.linkHits = { [weak c] in c?.linkHits() ?? [] }
        textView.onOpenLink = { [weak c] destination in c?.openLink(destination) }
        textView.onEditLink = { [weak c] hit in c?.editLink(hit) }
        textView.tablePointer = { [weak c, weak textView] point in
            guard let c, let textView else { return false }
            return c.tableViews.contains { $0.isOverAlignmentBar($0.convert(point, from: textView)) }
        }
        textView.summaryHover = { [weak c] point in c?.summaryHover(at: point) }
        textView.ruleRects = { [weak c] in c?.ruleRects() ?? [] }
        textView.onSelectRule = { [weak c] location in c?.selectRule(at: location) }
        textView.quoteEdge = { [weak c] point in c?.quoteEdge(at: point) }
        textView.quoteEdgeRects = { [weak c] in c?.quoteEdgeRects() ?? [] }
        textView.onSummaryClick = { [weak c] point in c?.toggleDetails(atPoint: point) ?? false }
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isEditable = !readOnly
        // Links (only clickable in Preview) look like they do in Formatted: link colour, no underline.
        textView.linkTextAttributes = [.foregroundColor: Palette.rareAccentNS, .cursor: NSCursor.pointingHand]
        textView.drawsBackground = true
        textView.backgroundColor = Palette.canvasNS
        textView.insertionPointColor = Palette.rareAccentNS
        textView.selectedTextAttributes = [.backgroundColor: Palette.textSelectionNS]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Palette.canvasNS
        scrollView.documentView = textView
        // We position content below the toolbar ourselves; it still scrolls under the glass.
        scrollView.automaticallyAdjustsContentInsets = false

        c.textView = textView
        c.styler.style = style
        c.styler.readOnly = readOnly
        c.load(text, documentID: documentID)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self

        if scrollView.contentInsets.top != topInset {
            scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            c.scrollToTop(scrollView)
        }

        if documentID != c.documentID || text != c.lastSyncedText {
            c.load(text, documentID: documentID)
            c.scrollToTop(scrollView)
        } else if style != c.styler.style || readOnly != c.styler.readOnly {
            // The modes lay lines out at different heights: keep the same source line on top.
            let anchor = c.anchorLine(in: scrollView)
            c.styler.style = style
            c.styler.readOnly = readOnly
            c.textView?.isEditable = !readOnly
            c.restyle()
            if let anchor { c.scroll(toAnchorLine: anchor, in: scrollView) }
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
        var parent: MarkdownTextView
        let styler = LiveMarkdownStyler()
        weak var textView: LiveTextView? {
            // A new width moves and resizes the tables (their views don't follow by themselves).
            didSet {
                textView?.onHoveredLinkChange = { [weak self] span in self?.makeRoomForLinkIcon(span) }
                textView?.onWidthChange = { [weak self] in self?.tablesFollowWidth() }
                // Drawing text where tables are waiting to be placed (scrolled into view), or where a table shown isn't
                // where its line is now: place them.
                textView?.onDraw = { [weak self] in
                    guard let self, self.tablesAwaitingPlacement || self.tablesNeedPlacing() else { return }
                    self.tablesAwaitingPlacement = false
                    RunLoop.main.perform(inModes: [.common]) { [weak self] in
                        MainActor.assumeIsolated { self?.syncTableViews(force: false) }
                    }
                }
            }
        }
        var lastSyncedText = ""
        var documentID: AnyHashable?
        var needsScrollToTop = true
        /// True between "text will change" and "text did change"; selection updates wait until then.
        private var isEditingText = false
        /// True while `load` swaps in new text; selection notifications are ignored until restyled.
        private var isLoadingText = false
        /// Ordered lists as they were just before the current edit, and the edit itself (see ListRenumbering).
        var pendingEdit: PendingEdit?
        /// True while text is put into an empty code block on its behalf (so the typing hook doesn't handle it again).
        var isInsertingInEmptyBlock = false
        /// True while the cursor is put just after inline syntax on purpose (before a line break), where it normally never rests.
        var isMovingPastSyntax = false
        var isRenumbering = false
        /// The table views over the tables of the text (in the order of `styler.tables`), and the cell that should get the
        /// cursor once the text has been rewritten after a structural change.
        var tableViews: [TableBlockView] = []
        var pendingTableFocus: (table: Int, row: Int, column: Int)?
        var isSyncingTables = false
        /// The edit since the last restyle (the new text's changed range, and how much longer the text got).
        var styleEdit: (range: NSRange, delta: Int)?
        var styleEditIsUnknown = false
        /// After typing pauses, the whole text is read once to check that restyling just the edited part missed nothing.
        private var fullCheck: Timer?
        /// How many full checks found a difference (and restyled everything). For tests.
        private(set) var fullCheckCorrections = 0

        func scheduleFullCheck() {
            fullCheck?.invalidate()
            let timer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runFullCheck() }
            }
            RunLoop.main.add(timer, forMode: .common)
            fullCheck = timer
        }

        /// Reads the whole text and restyles everything if that gives other elements than the partial restyles did.
        func runFullCheck() {
            fullCheck?.invalidate()
            fullCheck = nil
            guard let textView, let storage = textView.textStorage, styler.style == .formatted,
                  styler.spansLength == storage.length else { return }
            let fresh = MarkdownSpanParser.spans(in: storage.string)
            guard !Self.sameElements(fresh, styler.spans) else { return }
            fullCheckCorrections += 1
            restyle(normalizeCursor: false, rebuildTables: false)
        }

        /// The same elements, in whatever order.
        static func sameElements(_ a: [MarkdownSpan], _ b: [MarkdownSpan]) -> Bool {
            guard a.count == b.count else { return false }
            func key(_ s: MarkdownSpan) -> String { "\(s.range.location) \(s.range.length) \(s.kind) \(s.markers.map { "\($0.location),\($0.length)" })" }
            return a.map(key).sorted() == b.map(key).sorted()
        }

        /// The room made after a hovered link for its edit icon: the glyphs moved aside, how far along (0…1), and the
        /// animation getting there.
        var linkRoomRange: NSRange?
        var linkRoomProgress: CGFloat = 0
        var linkRoomTimer: Timer?
        /// The element a dragged table would go after (its lines), while one is shown with a line under it.
        var tableDropHostShown: NSRange?
        /// Some tables weren't placed (they were below the visible text, or not laid out yet): placed when drawn.
        var tablesAwaitingPlacement = false
        /// A table's text as it was when a column border started being dragged.
        var columnDragOriginal: String?
        /// While a gap line gets the cursor on purpose (see `backspaceAcrossGap`): it isn't moved off it.
        var isPlacingCursorOnGap = false
        /// Typing in a table cell that is still one undo step, and how many times the text has changed (see `applyTableEdit`).
        var cellTyping: CellTypingSession?
        var textChanges = 0
        /// Where a `/` was just typed on an empty line (the slash menu opens once the text has changed).
        var slashTrigger: Int?
        /// The emoji suggestions while they are shown: their panel, the list in it, and where the `:` is.
        var emojiPanel: NSPanel?
        var emojiModel: EmojiMenuModel?
        var emojiColon: Int?
        /// Runs while a toggle opens or closes (see `toggleDetails`).
        var toggleAnimationTimer: Timer?
        /// The formatting bar shown over selected text (see `FormatToolbar`).
        var formatToolbar: FormatToolbar?
        /// The open link editor (see `editLink`), and what tells it was closed.
        var linkEditor: LinkEditorModel?
        var linkPopoverDelegate: LinkPopoverDelegate?
        /// Closes the link editor: like Done (`apply`, with the link, or nil for Remove Link) or Cancel.
        var finishLinkEditor: ((_ apply: Bool, _ link: LinkMarkup?) -> Void)?
        /// Shows the link editor instead of popping it up (tests).
        var presentLinkEditor: ((NSPopover, NSRect, NSView) -> Void)?
        /// Shows the slash menu instead of popping it up (tests: popping up waits for a choice).
        var presentSlashMenu: ((NSMenu, NSPoint, NSView) -> Void)?
        /// The cursor position a newly opened document started with; moving off it ends the suppression.
        private var loadSelection = NSRange(location: 0, length: 0)

        private var observers: [NSObjectProtocol] = []
        /// Whether the left mouse button is down (a selection may still be dragged). Replaceable, so tests
        /// don't depend on what the real mouse is doing.
        var isMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

        init(_ parent: MarkdownTextView) {
            self.parent = parent
            super.init()
            // A new theme or font: restyle with it and redraw.
            styler.imageKey = { [weak self] destination in
                guard let self, let url = Self.resolve(destination, relativeTo: self.parent.baseURL) else { return nil }
                return EditorImages.shared.image(for: url)?.key
            }
            // The outline panel asks to show a place in the text (userInfo "location": a UTF-16 offset).
            let goTo = NotificationCenter.default.addObserver(forName: .typtopGoToLocation, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if let location = note.userInfo?["location"] as? Int { self?.scrollToLocation(location) }
                }
            }
            observers = [goTo] + [Notification.Name.typtopThemeChanged, .typtopTypographyChanged, .typtopImageLoaded, .typtopSyntaxChanged].map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.textView?.insertionPointColor = Palette.rareAccentNS
                        self?.textView?.selectedTextAttributes = [.backgroundColor: Palette.textSelectionNS]
                        self?.textView?.linkTextAttributes = [.foregroundColor: Palette.rareAccentNS, .cursor: NSCursor.pointingHand]
                        self?.textView?.backgroundColor = Palette.canvasNS
                        self?.textView?.enclosingScrollView?.backgroundColor = Palette.canvasNS
                        // A new font or spacing changes the layout: keep the same line at the top of the window.
                        let scrollView = self?.textView?.enclosingScrollView
                        let anchor = scrollView.flatMap { self?.anchorLine(in: $0) }
                        self?.restyle()
                        if let scrollView, let anchor { self?.scroll(toAnchorLine: anchor, in: scrollView) }
                        self?.textView?.needsDisplay = true
                    }
                }
            }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        func load(_ text: String, documentID: AnyHashable) {
            guard let textView else { return }
            let isNewDocument = documentID != self.documentID
            self.documentID = documentID
            styler.style = parent.style
            styler.readOnly = parent.readOnly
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
            isLoadingText = true
            textView.setSelectedRange(clamped)
            isLoadingText = false
            // A freshly opened file shows its first line formatted until the user puts the cursor somewhere.
            if isNewDocument { styler.suppressReveal = true; loadSelection = clamped }
            restyle()
            // A file starting with a heading or list: the cursor starts where the text begins, not before `#`.
            if textView.isEditable, let prefix = styler.linePrefix(containing: textView.selectedRange().location, in: textView.string as NSString) {
                let start = NSRange(location: NSMaxRange(prefix), length: 0)
                isLoadingText = true
                textView.setSelectedRange(start)
                isLoadingText = false
                if isNewDocument { loadSelection = start }
            }
            needsScrollToTop = isNewDocument
        }

        /// `normalizeCursor`: also move a cursor that ended up on a collapsed code fence line (loading, style changes).
        /// `rebuildTables`: also when their contents didn't change (a new font or theme). Typing doesn't need it.
        /// `edit`: where the text just changed, so only the part around it needs restyling (see `LiveMarkdownStyler`).
        func restyle(normalizeCursor: Bool = true, rebuildTables: Bool = true, edit: (range: NSRange, delta: Int)? = nil) {
            guard let textView, let storage = textView.textStorage else { return }
            makeRoomForLinkIcon(nil, animated: false) // (the restyle may change the elements; the next pointer move makes room again)
            textView.forgetHoveredLink()
            let anchor = visibleAnchor()
            styler.restyle(storage, selection: textView.selectedRange(), edit: edit)
            if styler.lastRestyleWasPartial { scheduleFullCheck() }
            textView.typingAttributes = styler.typingAttributes
            textView.headingLabelsEnabled = !parent.readOnly && styler.style == .formatted
            textView.codeBlockControlsEnabled = styler.style == .formatted
            textView.needsDisplay = true
            textView.refreshSummaryHover()
            textView.updateTrackingAreas() // checkboxes may have moved
            if normalizeCursor { moveCursorOutOfCodeFence(allowAddingLine: false); moveCursorOutOfTable(allowAddingLine: false); moveCursorOutOfDetails(allowAddingLine: false) }
            // Restyling the whole text makes the layout manager start its layout over: for a moment it guesses the
            // text's height (often far shorter), the view is pushed up to fit, and comes back only roughly where it was.
            // (Each key press in a table did this, and now and then the view ended up somewhere else.) The line at the
            // top of the window is put back where it was.
            if !styler.lastRestyleWasPartial, let anchor { restore(anchor) }
            syncTableViews(force: rebuildTables)
        }

        /// The character at the top of the visible text, and how far above the top of the window its line starts.
        /// Only reads layout that is there already (the visible text is laid out).
        private func visibleAnchor() -> (character: Int, offset: CGFloat)? {
            guard let textView, let scrollView = textView.enclosingScrollView, textView.window != nil,
                  let lm = textView.layoutManager, let tc = textView.textContainer,
                  let length = textView.textStorage?.length, length > 0 else { return nil }
            let origin = textView.textContainerOrigin
            let top = scrollView.contentView.bounds.minY + scrollView.contentInsets.top - textView.frame.minY
            guard top > origin.y else { return nil } // at the very top: nothing to keep
            let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: top - origin.y), in: tc)
            guard glyph < lm.numberOfGlyphs else { return nil }
            // The line's first character: any other may lie elsewhere (a table is one tall line over the slivers
            // its other lines are collapsed to).
            var glyphs = NSRange()
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs, withoutAdditionalLayout: true)
            guard line.height > 0 else { return nil }
            return (lm.characterIndexForGlyph(at: glyphs.location), top - (origin.y + line.minY))
        }

        /// Scrolls so the anchor's line is where it was (the text above it laid out first, so it's where it really is).
        private func restore(_ anchor: (character: Int, offset: CGFloat)) {
            guard let textView, let scrollView = textView.enclosingScrollView, let lm = textView.layoutManager,
                  let length = textView.textStorage?.length, anchor.character < length else { return }
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: anchor.character + 1))
            let line = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: anchor.character), effectiveRange: nil)
            let clip = scrollView.contentView
            let wanted = textView.textContainerOrigin.y + line.minY + anchor.offset - scrollView.contentInsets.top + textView.frame.minY
            let top = Self.topScrollY(scrollView)
            let bottom = max(top, textView.frame.maxY - clip.bounds.height)
            let y = min(max(wanted, top), bottom)
            guard abs(clip.bounds.minY - y) > 0.5 else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scrollView.reflectScrolledClipView(clip)
        }

        func scrollToTop(_ scrollView: NSScrollView) {
            guard needsScrollToTop else { return }
            needsScrollToTop = false
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: Self.topScrollY(scrollView)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            // Opened from a link to one of its headings (`notes.md#setup`): go there.
            if let fragment = Self.pendingFragment {
                Self.pendingFragment = nil
                scrollToHeading(fragment)
            }
        }

        /// Clip view position that shows the very top of the text (top margin included) just below
        /// the toolbar. The text view's frame doesn't necessarily start at 0 (in the real window it
        /// sits above the clip origin), so this is measured from its frame, not assumed.
        static func topScrollY(_ scrollView: NSScrollView) -> CGFloat {
            (scrollView.documentView?.frame.minY ?? 0) - scrollView.contentInsets.top
        }

        // MARK: Reading position (kept when switching modes)

        /// The fractional source line at the top of the visible area (just below the toolbar).
        /// Negative values are the blank margin above the first line: -1 is scrolled all the way up.
        func anchorLine(in scrollView: NSScrollView) -> Double? {
            guard let textView, let lm = textView.layoutManager, let tc = textView.textContainer else { return nil }
            let text = textView.string as NSString
            guard text.length > 0 else { return -1 }
            lm.ensureLayout(for: tc)
            let margin = textView.textContainerOrigin.y
            // Top of the visible area (just below the toolbar), in the text view's own coordinates.
            let visibleTop = scrollView.contentView.bounds.minY + scrollView.contentInsets.top - textView.frame.minY
            let y = visibleTop - margin
            guard y > 0 else { return margin > 0 ? max(-1, Double(y / margin)) : -1 }
            let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: y), in: tc)
            let char = min(lm.characterIndexForGlyph(at: glyph), text.length - 1)
            let paragraph = text.paragraphRange(for: NSRange(location: char, length: 0))
            let rect = paragraphRect(paragraph, lm)
            let fraction = rect.height > 0 ? min(max((y - rect.minY) / rect.height, 0), 1) : 0
            return Double(Self.lineNumber(at: paragraph.location, in: text)) + Double(fraction)
        }

        func scroll(toAnchorLine line: Double, in scrollView: NSScrollView) {
            guard let textView, let lm = textView.layoutManager, let tc = textView.textContainer else { return }
            let text = textView.string as NSString
            lm.ensureLayout(for: tc)
            textView.sizeToFit() // so the height used for clamping matches the new layout
            let whole = line.rounded(.down)
            var y: CGFloat = 0
            if line < 0 {
                y = CGFloat(max(line, -1)) * textView.textContainerOrigin.y // in the top margin (-1 = very top)
            } else if let start = Self.offset(ofLine: Int(whole), in: text), start < text.length {
                let rect = paragraphRect(text.paragraphRange(for: NSRange(location: start, length: 0)), lm)
                y = rect.minY + CGFloat(line - whole) * rect.height
            } else {
                y = lm.usedRect(for: tc).maxY // past the last line: the end of the document
            }
            let clip = scrollView.contentView
            let top = Self.topScrollY(scrollView)
            let bottom = max(top, textView.frame.maxY - clip.bounds.height)
            let target = min(max(y + textView.textContainerOrigin.y + top, top), bottom)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scrollView.reflectScrolledClipView(clip)
        }

        /// Vertical extent of a paragraph's line fragments, in text container coordinates.
        private func paragraphRect(_ paragraph: NSRange, _ lm: NSLayoutManager) -> CGRect {
            let glyphs = lm.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return .zero }
            let first = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = lm.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            return CGRect(x: 0, y: first.minY, width: first.width, height: last.maxY - first.minY)
        }

        /// 0-based line number (count of "\n" before `offset`).
        static func lineNumber(at offset: Int, in text: NSString) -> Int {
            var count = 0, index = 0
            while index < offset {
                let r = text.range(of: "\n", options: .literal, range: NSRange(location: index, length: offset - index))
                if r.location == NSNotFound { break }
                count += 1
                index = r.location + 1
            }
            return count
        }

        /// UTF-16 offset where 0-based `line` starts, or `nil` if the text has fewer lines.
        static func offset(ofLine line: Int, in text: NSString) -> Int? {
            var index = 0
            for _ in 0..<max(0, line) {
                let r = text.range(of: "\n", options: .literal, range: NSRange(location: index, length: text.length - index))
                if r.location == NSNotFound { return nil }
                index = r.location + 1
            }
            return index
        }

        /// Reveal markers of the element under the cursor, collapse the ones it left.
        func revealForSelection(userInitiated: Bool = false) {
            guard !isEditingText, !isLoadingText, let textView, let storage = textView.textStorage else { return }
            if styler.suppressReveal {
                // Only a click, typing or a moved cursor makes the element under the cursor show its syntax.
                guard userInitiated || textView.selectedRange() != loadSelection else { return }
                styler.suppressReveal = false
            }
            // While the mouse is still dragging a selection, wait for mouse-up so text doesn't shift under it.
            if isMouseButtonDown() { return }
            styler.selectionChanged(storage, selection: textView.selectedRange())
            textView.needsDisplay = true // heading labels are drawn in the margin, outside the changed glyphs
        }

        /// Where each task checkbox can be clicked, in text view coordinates (empty when editing is off).
        func checkboxHitAreas() -> [(box: NSRange, checked: Bool, rect: NSRect)] {
            guard !parent.readOnly, styler.style == .formatted,
                  let textView, let lm = textView.layoutManager, let tc = textView.textContainer,
                  let storage = textView.textStorage else { return [] }
            let origin = textView.textContainerOrigin
            return styler.spans.compactMap { span in
                guard case .taskCheckbox(let checked) = span.kind, NSMaxRange(span.range) <= storage.length else { return nil }
                let box = NSRange(location: NSMaxRange(span.range) - 3, length: 3)
                let glyphs = lm.glyphRange(forCharacterRange: box, actualCharacterRange: nil)
                let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc).insetBy(dx: -4, dy: 0).offsetBy(dx: origin.x, dy: origin.y)
                return (box, checked, rect)
            }
        }

        /// Clicking a task checkbox flips `[ ]` ↔ `[x]` in the text (an ordinary, undoable edit).
        /// `point` is in text view coordinates. Returns whether the click hit a checkbox.
        func toggleCheckbox(at point: NSPoint) -> Bool {
            guard let textView, let storage = textView.textStorage,
                  let hit = checkboxHitAreas().first(where: { $0.rect.contains(point) }) else { return false }
            let mark = NSRange(location: hit.box.location + 1, length: 1)
            let replacement = hit.checked ? " " : "x"
            if textView.shouldChangeText(in: mark, replacementString: replacement) {
                storage.replaceCharacters(in: mark, with: replacement)
                textView.didChangeText()
            }
            return true
        }

        // NSTextViewDelegate

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            isEditingText = true
            slashTrigger = isSlashAtEmptyLine(replacementString, in: range, of: textView.string as NSString) ? range.location : nil
            if !isRenumbering { pendingEdit = capturePendingEdit(range: range, replacement: replacementString) }
            // Where the text changes, so the restyle after it can redo just the part around it. Two changes before
            // one restyle: not worth working out, the restyle does everything.
            if let replacementString {
                let newLength = (replacementString as NSString).length
                if styleEdit != nil { styleEditIsUnknown = true }
                styleEdit = (NSRange(location: range.location, length: newLength), newLength - range.length)
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            textChanges += 1
            isEditingText = false
            styler.suppressReveal = false
            guard let textView else { return }
            let edit = styleEditIsUnknown ? nil : styleEdit
            styleEdit = nil
            styleEditIsUnknown = false
            restyle(normalizeCursor: false, rebuildTables: false, edit: edit)
            if !isRenumbering, renumberListsAfterEdit() { restyle(normalizeCursor: false, rebuildTables: false) }
            moveCursorOutOfCodeFence(allowAddingLine: true) // e.g. after typing a closing fence
            moveCursorOutOfTable(allowAddingLine: true)
            moveCursorOutOfDetails(allowAddingLine: true)
            lastSyncedText = textView.string
            parent.text = lastSyncedText
            if let slash = slashTrigger {
                slashTrigger = nil
                DispatchQueue.main.async { [weak self] in self?.showSlashMenu(at: slash) }
            }
            updateEmojiSuggestions()
        }

        // MARK: Headings: the label's menu changes the level

        /// Changes the heading whose label character is `labelCharacter` to `level` (1...6), or to a plain
        /// paragraph (0). Only the `## ` at the start of the line changes, so the whole line follows.
        func setHeadingLevel(labelCharacter: Int, to level: Int) {
            guard let textView, textView.isEditable, let storage = textView.textStorage else { return }
            let text = storage.string as NSString
            guard labelCharacter < text.length else { return }
            let paragraph = text.paragraphRange(for: NSRange(location: labelCharacter, length: 0))
            var i = paragraph.location
            while i < text.length, text.character(at: i) == 0x20 { i += 1 }
            let start = i
            while i < text.length, text.character(at: i) == 0x23 { i += 1 }
            let hashes = i - start
            while i < text.length, text.character(at: i) == 0x20 { i += 1 }
            guard hashes > 0, i == labelCharacter + 1 else { return } // not an ATX heading's opening
            let opening = NSRange(location: start, length: i - start)
            let replacement = level == 0 ? "" : String(repeating: "#", count: min(level, 6)) + " "

            var selection = textView.selectedRange()
            guard textView.shouldChangeText(in: opening, replacementString: replacement) else { return }
            storage.replaceCharacters(in: opening, with: replacement)
            textView.didChangeText()
            let delta = replacement.utf16.count - opening.length
            if selection.location >= NSMaxRange(opening) { selection.location += delta }
            else if selection.location > opening.location { selection.location = opening.location + replacement.utf16.count }
            textView.setSelectedRange(selection)
            textView.window?.makeFirstResponder(textView)
        }

        // MARK: Lists: Tab and Shift-Tab change the indentation

        /// Tab moves the list item(s) the cursor or selection is in one level deeper; Shift-Tab one level out (at the
        /// outermost level the item becomes plain text). Works the same inside a block quote. The cursor keeps its
        /// place in the text. Returns whether the key was handled (false: not on a list item).
        private func indentListLines(in textView: NSTextView, by direction: Int) -> Bool {
            guard textView.isEditable else { return false }
            let text = textView.string as NSString
            let selection = textView.selectedRange()
            // The lines the selection touches (an empty selection: the cursor's line).
            var lineStarts: [Int] = []
            var location = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let end = max(NSMaxRange(selection), selection.location)
            repeat {
                lineStarts.append(location)
                let line = text.lineRange(for: NSRange(location: location, length: 0))
                location = NSMaxRange(line)
            } while location < end && location < text.length
            let listLines = lineStarts.filter { Self.listItem(onLineAt: $0, in: text) != nil }
            guard !listLines.isEmpty else { return false } // plain text: Tab behaves as usual

            var newSelection = selection
            for start in listLines.reversed() { // last first: earlier positions stay valid
                guard let m = Self.listItem(onLineAt: start, in: text) else { continue }
                let removed: NSRange, inserted: String
                if let target = Self.levelIndent(for: m, deeper: direction > 0, in: text) {
                    removed = m.range(at: 2)
                    inserted = String(repeating: " ", count: target)
                } else if direction < 0 {
                    // At the outermost level the item becomes plain text (a quote keeps its `>`).
                    removed = NSRange(location: m.range(at: 2).location, length: NSMaxRange(m.range) - m.range(at: 2).location)
                    inserted = ""
                } else { continue } // nothing above to nest under
                textView.insertText(inserted, replacementRange: removed)
                let delta = inserted.utf16.count - removed.length
                func shifted(_ p: Int) -> Int { p >= NSMaxRange(removed) ? p + delta : min(p, removed.location + inserted.utf16.count) }
                let newEnd = shifted(NSMaxRange(newSelection))
                newSelection.location = shifted(newSelection.location)
                newSelection.length = newEnd - newSelection.location
            }
            textView.setSelectedRange(newSelection)
            return true
        }

        /// A list item line, after any block quote markers. Groups: 1 the quote markers, 2 the indentation,
        /// 3 the bullet or number, 4 the space after it, 5 a checkbox.
        private static let quotedListPrefix = try! NSRegularExpression(
            pattern: #"^((?: {0,3}> ?)*)([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+)(\[[ xX]\][ \t]+)?"#)

        private static func listItem(onLineAt start: Int, in text: NSString) -> NSTextCheckingResult? {
            quotedListPrefix.firstMatch(in: text as String, range: text.lineRange(for: NSRange(location: start, length: 0)))
        }

        /// The indentation that moves list item `item` one level: deeper puts it under the item before it at its level
        /// (indented to that item's text, which is what Markdown nests by); out puts it level with its parent. Only
        /// items in the same quote count. nil when there is no such level (no item before it; already outermost).
        private static func levelIndent(for item: NSTextCheckingResult, deeper: Bool, in text: NSString) -> Int? {
            let quote = text.substring(with: item.range(at: 1))
            let indent = item.range(at: 2).length
            var probe = item.range.location
            while probe > 0 {
                let above = text.lineRange(for: NSRange(location: probe - 1, length: 0))
                probe = above.location
                if let m = quotedListPrefix.firstMatch(in: text as String, range: above) {
                    guard text.substring(with: m.range(at: 1)) == quote else { break } // another quote
                    let aboveIndent = m.range(at: 2).length
                    if deeper, aboveIndent <= indent {
                        let column = NSMaxRange(m.range(at: 4)) - m.range(at: 2).location
                        return column > indent ? column : nil
                    }
                    if !deeper, aboveIndent < indent { return aboveIndent }
                } else {
                    let line = text.substring(with: above)
                    let content = line.dropFirst(quote.count) // shortcut: assumes the line has the same quote markers
                    guard line.hasPrefix(quote), content.first.map({ $0 == " " || $0 == "\t" || $0.isNewline }) ?? true else {
                        break // a paragraph that isn't part of the list
                    }
                }
            }
            return deeper || indent == 0 ? nil : 0
        }

        // MARK: Lists and headings: Backspace at the start of the text removes the syntax

        /// Backspace right where a list item's or heading's text begins removes the whole opening syntax at once
        /// (indentation, `-` / `1.` / `- [ ]` / `##` and the space after it), leaving a plain line. Returns whether it did.
        private func deleteListPrefix(in textView: NSTextView) -> Bool {
            let selection = textView.selectedRange()
            guard textView.isEditable, selection.length == 0, selection.location > 0,
                  let prefix = styler.linePrefix(containing: selection.location - 1, in: textView.string as NSString),
                  NSMaxRange(prefix) == selection.location else { return false }
            // A checklist item: the checkbox goes first, leaving the number or bullet (`1. [ ] a` becomes `1. a`);
            // the next Backspace then removes that.
            if let task = styler.spans.first(where: {
                if case .taskCheckbox = $0.kind { return $0.range.location >= prefix.location && NSMaxRange($0.range) <= selection.location }
                return false
            }) {
                let box = NSMaxRange(task.range) - 3
                if box > prefix.location {
                    textView.insertText("", replacementRange: NSRange(location: box, length: selection.location - box))
                    return true
                }
            }
            // In a quote the list marker or heading goes first; the next Backspace takes the quote's `>`.
            if let quoteEnd = styler.quotePrefixEnd(ofParagraphContaining: selection.location - 1, in: textView.string as NSString),
               quoteEnd > prefix.location, quoteEnd < prefix.location + prefix.length {
                textView.insertText("", replacementRange: NSRange(location: quoteEnd, length: NSMaxRange(prefix) - quoteEnd))
                return true
            }
            textView.insertText("", replacementRange: prefix)
            return true
        }

        // MARK: Headings: Return at the start moves the whole heading down

        /// Return right where a heading's text begins (the cursor never rests before its hidden `## `): the line break
        /// goes in front of the `##`, so the whole heading moves down a line, instead of the `##` staying behind as an
        /// empty heading. The cursor stays at the start of the title.
        func returnAtHeadingStart(in textView: NSTextView) -> Bool {
            guard textView.isEditable, styler.style == .formatted else { return false }
            let selection = textView.selectedRange()
            let text = textView.string as NSString
            guard selection.length == 0, selection.location > 0,
                  let prefix = styler.linePrefix(containing: selection.location - 1, in: text),
                  NSMaxRange(prefix) == selection.location,
                  text.substring(with: prefix).trimmingCharacters(in: .whitespaces).hasPrefix("#") else { return false }
            textView.insertText("\n\n", replacementRange: NSRange(location: prefix.location, length: 0)) // (a new paragraph above it)
            textView.setSelectedRange(NSRange(location: selection.location + 2, length: 0))
            return true
        }

        // MARK: Lists: Return continues the list

        private static let listPrefix = try! NSRegularExpression(
            pattern: #"^([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+)(\[[ xX]\][ \t]+)?"#)

        /// Return on a list item starts the next item (`-`, `1.`, `- [ ]`). Return on an empty item
        /// ends the list. Anywhere else it behaves as usual.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if handleEmojiKey(selector) { return true }
            let lineBreaks = [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
                              #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))]
            if lineBreaks.contains(selector) { movePastClosingSyntaxForLineBreak(in: textView) }
            if selector == #selector(NSResponder.deleteBackward(_:)), backspaceOnEmptyParagraph(in: textView) || backspaceAcrossGap(in: textView) { return true }
            if selector == #selector(NSResponder.deleteForward(_:)), forwardDeleteAcrossGap(in: textView) { return true }
            if selector == #selector(NSResponder.deleteBackward(_:)), backspaceAroundCodeBlock(in: textView) || backspaceAroundTable(in: textView) || backspaceAroundDetails(in: textView) { return true }
            if selector == #selector(NSResponder.deleteForward(_:)), forwardDeleteAroundTable(in: textView) || forwardDeleteAroundDetails(in: textView) { return true }
            if selector == #selector(NSResponder.deleteForward(_:)), forwardDeleteAroundCodeBlock(in: textView) { return true }
            if selector == #selector(NSResponder.insertNewline(_:)), returnAtHeadingStart(in: textView) { return true }
            if selector == #selector(NSResponder.insertNewline(_:)), returnInEmptyBlock(in: textView) || exitCodeBlockOnReturn(in: textView) { return true }
            if selector == #selector(NSResponder.insertNewline(_:)), returnInSummary(in: textView) || returnInDefinition(in: textView) { return true }
            if selector == #selector(NSResponder.deleteBackward(_:)), deleteAroundInlineSyntax(in: textView, forward: false) { return true }
            if selector == #selector(NSResponder.deleteForward(_:)), deleteAroundInlineSyntax(in: textView, forward: true) { return true }
            if selector == #selector(NSResponder.deleteBackward(_:)) { return deleteListPrefix(in: textView) }
            if selector == #selector(NSResponder.insertTab(_:)) { return indentListLines(in: textView, by: +1) }
            if selector == #selector(NSResponder.insertBacktab(_:)) { return indentListLines(in: textView, by: -1) }
            guard selector == #selector(NSResponder.insertNewline(_:)), textView.isEditable,
                  textView.selectedRange().length == 0 else { return false }
            let text = textView.string as NSString
            let cursor = textView.selectedRange().location
            let lineRange = text.lineRange(for: NSRange(location: cursor, length: 0))
            var contentEnd = NSMaxRange(lineRange)
            while contentEnd > lineRange.location, [0x0A, 0x0D].contains(text.character(at: contentEnd - 1)) { contentEnd -= 1 }
            var line = NSRange(location: lineRange.location, length: contentEnd - lineRange.location)
            // A line in a block quote: Return continues the quote (and a list inside it); on an empty one it leaves the quote.
            var quote = ""
            if let quoteEnd = styler.quotePrefixEnd(ofParagraphContaining: cursor, in: text), quoteEnd <= contentEnd {
                guard cursor >= quoteEnd else { return false }
                quote = text.substring(with: NSRange(location: line.location, length: quoteEnd - line.location))
                let inner = NSRange(location: quoteEnd, length: contentEnd - quoteEnd)
                if Self.listPrefix.firstMatch(in: text as String, range: inner) == nil {
                    if text.substring(with: inner).trimmingCharacters(in: .whitespaces).isEmpty {
                        textView.insertText("", replacementRange: line) // the empty quote line stops being a quote
                    } else {
                        textView.insertText("\n" + quote, replacementRange: textView.selectedRange())
                    }
                    return true
                }
                line = inner
            }
            guard let m = Self.listPrefix.firstMatch(in: text as String, range: line) else { return returnStartsParagraph(in: textView) }
            let prefixEnd = NSMaxRange(m.range)
            guard cursor >= prefixEnd else { return false } // cursor inside the bullet itself

            let rest = text.substring(with: NSRange(location: prefixEnd, length: contentEnd - prefixEnd))
            if rest.trimmingCharacters(in: .whitespaces).isEmpty {
                // Empty nested item: Return moves it out one level, as Shift-Tab does.
                if m.range(at: 1).length > 0 { return indentListLines(in: textView, by: -1) }
                // Empty item: Return removes the bullet and leaves a blank line (in a quote: a blank quote line).
                textView.insertText("", replacementRange: line)
                return true
            }
            func group(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : text.substring(with: m.range(at: i)) }
            var marker = group(2)
            if let digits = Int(marker.dropLast()), let delimiter = marker.last { marker = "\(digits + 1)\(delimiter)" }
            let box = m.range(at: 4).location == NSNotFound ? "" : "[ ] "
            textView.insertText("\n" + quote + group(1) + marker + group(3) + box, replacementRange: textView.selectedRange())
            return true
        }

        /// In the formatted view the cursor never stops inside a list item's or heading's opening syntax
        /// (indentation, `-` / `1.` / `[ ]` / `##` and the spaces after it): it goes to where the text begins.
        /// Moving left from there skips the whole prefix to the end of the line above.
        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                      toCharacterRange new: NSRange) -> NSRange {
            // A selection never holds half of a code block's syntax: reaching into one takes the whole block.
            if new.length > 0, !isLoadingText {
                let snapped = snapSelectionToCodeBlocks(new, textLength: (textView.string as NSString).length)
                if snapped != new { return snapped }
                // Likewise a table: it is selected as a whole.
                let tableSnapped = snapSelectionToTables(new, textLength: (textView.string as NSString).length)
                if tableSnapped != new { return tableSnapped }
                let toggleSnapped = snapSelectionToToggles(new, from: old, textLength: (textView.string as NSString).length)
                if toggleSnapped != new { return toggleSnapped }
            }
            // Nor in a toggle's hidden tags or a closed toggle's body.
            if new.length == 0, !isLoadingText, !isEditingText,
               let target = detailsCursorTarget(for: new.location, movingBackward: new.location < old.location,
                                                flaggedBackward: (textView as? LiveTextView)?.isMovingBackward == true && new.location < old.location,
                                                textLength: (textView.string as NSString).length) {
                return NSRange(location: target, length: 0)
            }
            // The cursor never rests in a table's collapsed lines.
            if new.length == 0, !isLoadingText, !isEditingText,
               let target = tableCursorTarget(for: new.location, movingBackward: new.location < old.location, textLength: (textView.string as NSString).length) {
                return NSRange(location: target, length: 0)
            }
            // Nor on a gap between paragraphs.
            if new.length == 0, !isLoadingText, !isEditingText,
               let target = blankLineCursorTarget(for: new.location, movingBackward: new.location < old.location, textLength: (textView.string as NSString).length) {
                return NSRange(location: target, length: 0)
            }
            // Nor does a selection start or end inside the collapsed syntax of bold, italic and inline code, and the
            // cursor skips it.
            if !isLoadingText, !isEditingText, !isMovingPastSyntax {
                let length = (textView.string as NSString).length
                if new.length > 0 {
                    let snapped = snapSelectionToInlineSyntax(new, textLength: length)
                    if snapped != new { return snapped }
                } else if let target = inlineSyntaxTarget(for: new.location, from: old.location, in: textView.string as NSString) {
                    return NSRange(location: target, length: 0)
                }
            }
            // The cursor never rests on a collapsed code fence line.
            if new.length == 0, !isLoadingText, !isEditingText,
               let target = fenceCursorTarget(for: new.location, movingBackward: new.location < old.location, textLength: (textView.string as NSString).length) {
                return NSRange(location: target, length: 0)
            }
            guard new.length == 0, !isLoadingText, !isEditingText, textView.isEditable,
                  let prefix = styler.linePrefix(containing: new.location, in: textView.string as NSString) else { return new }
            let textStart = NSMaxRange(prefix)
            if (textView as? LiveTextView)?.isMovingBackward == true, new.location < old.location, prefix.location > 0 {
                return NSRange(location: prefix.location - 1, length: 0)
            }
            return NSRange(location: textStart, length: 0)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            validateEmojiSuggestions()
            revealForSelection()
            syncTableSelection()
            updateFormatToolbar()
        }

        /// Links are only clickable in Preview. Other Markdown files open in TypTop, the rest in their app.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let destination = (link as? String) ?? (link as? URL)?.absoluteString else { return true }
            openLink(destination)
            return true
        }

        /// Absolute URLs as they are; relative paths against the document's folder. In-page anchors: nil.
        static func resolve(_ destination: String, relativeTo base: URL?) -> URL? {
            if destination.hasPrefix("#") { return nil }
            if let url = URL(string: destination), url.scheme != nil { return url }
            let path = destination.split(separator: "#", maxSplits: 1).first.map(String.init) ?? destination
            let decoded = path.removingPercentEncoding ?? path
            if decoded.hasPrefix("/") { return URL(fileURLWithPath: decoded) }
            if decoded.hasPrefix("~") { return URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath) }
            guard let base else { return nil }
            return base.appendingPathComponent(decoded).standardizedFileURL
        }

        private static func containsEmoji(_ text: NSString, in range: NSRange) -> Bool {
            guard NSMaxRange(range) <= text.length else { return false }
            var found = false
            (text.substring(with: range)).unicodeScalars.forEach { if $0.properties.isEmojiPresentation || $0.value == 0xFE0F { found = true } }
            return found
        }

        /// Shapes each line fragment:
        /// 1. a heading's first line gets the space above the heading, whether or not its `#` is collapsed;
        /// 2. the line's "used" rectangle is fitted to the text (ascender to descender). The caret, the
        ///    selection highlight and the inline-code background are all drawn from it, so they hug the text
        ///    instead of filling the whole line, which has extra space above from the line-height multiple.
        ///    The distance between lines is unchanged.
        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                           lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                           baselineOffset: UnsafeMutablePointer<CGFloat>,
                           in textContainer: NSTextContainer,
                           forGlyphRange glyphRange: NSRange) -> Bool {
            guard let storage = layoutManager.textStorage, glyphRange.length > 0 else { return false }
            var changed = false
            let ci = layoutManager.characterIndexForGlyph(at: glyphRange.location)
            guard ci < storage.length else { return false }

            // A blank line between blocks: a paragraph gap, or a sliver (see `LiveMarkdownStyler.BlankLine`).
            if let raw = storage.attribute(.typtopBlankLine, at: ci, effectiveRange: nil) as? Int,
               let kind = LiveMarkdownStyler.BlankLine(rawValue: raw), kind != .empty {
                let height = kind == .gap ? styler.paragraphGap : 1
                lineFragmentRect.pointee.size.height = height
                lineFragmentUsedRect.pointee = NSRect(x: lineFragmentRect.pointee.minX, y: lineFragmentRect.pointee.minY, width: 1, height: height)
                baselineOffset.pointee = height
                return true
            }

            // A picture on a line of its own: the line makes room for it (below the line's text, when that is shown).
            if let key = storage.attribute(.typtopImageLine, at: ci, effectiveRange: nil) as? String,
               let image = EditorImages.shared.image(forKey: key),
               ci == (storage.string as NSString).paragraphRange(for: NSRange(location: ci, length: 0)).location
                   || storage.attribute(.typtopHidden, at: ci, effectiveRange: nil) != nil {
                let layout = storage.attribute(.typtopImageLayout, at: ci, effectiveRange: nil) as? ImageLayout
                let room = ImageMetrics.blockHeight(of: image, width: tableGridWidth(in: textContainer), layout: layout)
                let hidden = storage.attribute(.typtopHidden, at: ci, effectiveRange: nil) != nil
                if hidden {
                    let textHeight = min(lineFragmentUsedRect.pointee.height, room)
                    lineFragmentRect.pointee.size.height = room
                    lineFragmentUsedRect.pointee = NSRect(x: lineFragmentRect.pointee.minX, y: lineFragmentRect.pointee.minY, width: 1, height: textHeight)
                } else {
                    lineFragmentRect.pointee.size.height += room
                }
                return true
            }
            if let index = storage.attribute(.typtopTableLine, at: ci, effectiveRange: nil) as? Int, index < styler.tables.count {
                let height = TableMetrics.totalHeight(styler.tables[index].model, width: tableGridWidth(for: styler.tables[index].model, in: textContainer), bodySize: styler.bodySize,
                                                      editing: index < tableViews.count ? tableViews[index].currentEditing : nil)
                lineFragmentRect.pointee.size.height = height
                lineFragmentUsedRect.pointee = NSRect(x: lineFragmentRect.pointee.minX, y: lineFragmentRect.pointee.minY, width: 1, height: height)
                baselineOffset.pointee = height * 0.8
                return true
            }

            // An emoji is drawn in a font of its own, taller than the text's, which would make its line taller: the line stays as
            // tall as it is without the emoji.
            let lineChars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            var biggest: NSFont? // (the line's text font: not the small one of a list's bullet)
            storage.enumerateAttribute(.font, in: lineChars) { value, _, _ in
                if let f = value as? NSFont, f.pointSize > (biggest?.pointSize ?? 0) { biggest = f }
            }
            if let font = biggest, Self.containsEmoji(storage.string as NSString, in: lineChars), let emoji = NSFont(name: "AppleColorEmoji", size: font.pointSize) {
                let text = font.ascender - font.descender + font.leading
                let withEmoji = emoji.ascender - emoji.descender + emoji.leading
                if withEmoji > text {
                    let scale = text / withEmoji
                    lineFragmentRect.pointee.size.height *= scale
                    baselineOffset.pointee *= scale
                    changed = true
                }
            }

            let start = (storage.string as NSString).paragraphRange(for: NSRange(location: ci, length: 0)).location
            // The paragraph's first line. Collapsed leading markers (`## `) can end up in the previous
            // line fragment, so this line may start a few characters into the paragraph.
            if start > 0, let space = storage.attribute(.typtopSpaceBefore, at: start, effectiveRange: nil) as? CGFloat {
                var i = start
                while i < ci, storage.attribute(.typtopHidden, at: i, effectiveRange: nil) != nil { i += 1 }
                if i == ci {
                    lineFragmentRect.pointee.size.height += space
                    baselineOffset.pointee += space
                    changed = true
                }
            }

            let chars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            // An empty line (just its line break): the text system puts its baseline at the very bottom of the line,
            // where a line with text keeps room under the baseline for descenders. Without this the caret on an empty
            // line sits a few points lower than on a line with text, and jumps up when you type.
            let lineBreaks: Set<unichar> = [0x0A, 0x0D]
            let nsText = storage.string as NSString
            if chars.length > 0, (0..<chars.length).allSatisfy({ lineBreaks.contains(nsText.character(at: chars.location + $0)) }),
               let font = storage.attribute(.font, at: chars.location, effectiveRange: nil) as? NSFont {
                baselineOffset.pointee -= abs(font.descender)
                changed = true
            }
            // Lowered text (subscript) makes room under the baseline, which a fixed line height takes from above: the
            // baseline moves back down by that room, so the line's text sits where it does on any other line.
            var below: CGFloat = 0, belowLowered: CGFloat = 0
            storage.enumerateAttributes(in: chars) { attributes, _, _ in
                guard let font = attributes[.font] as? NSFont else { return }
                let offset = attributes[.baselineOffset] as? CGFloat ?? 0
                // (below the baseline as the text system rounds it)
                let descent = layoutManager.defaultLineHeight(for: font) - layoutManager.defaultBaselineOffset(for: font)
                if offset < 0 { belowLowered = max(belowLowered, descent - offset) } else { below = max(below, descent) }
            }
            if belowLowered > below {
                baselineOffset.pointee += belowLowered - below
                changed = true
            }
            // Fit the used rect to the tallest ascender and deepest descender of the fonts on this line.
            var ascender: CGFloat = 0, descender: CGFloat = 0
            storage.enumerateAttribute(.font, in: chars) { value, _, _ in
                guard let font = value as? NSFont else { return }
                ascender = max(ascender, font.ascender)
                descender = max(descender, -font.descender + font.leading)
            }
            if ascender > 0 {
                let top = min(max(baselineOffset.pointee - ascender, 0), lineFragmentRect.pointee.height)
                let height = min(ascender + descender, lineFragmentRect.pointee.height - top)
                lineFragmentUsedRect.pointee.origin.y = lineFragmentRect.pointee.minY + top
                lineFragmentUsedRect.pointee.size.height = height
                changed = true
            }
            return changed
        }

        /// A table's first line is as tall as the whole table, which is drawn over it by a table view.
        func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
            // Whenever more of the text is laid out (not only when all of it is: with layout done only where needed,
            // that rarely happens), the tables may have moved; their views follow.
            guard !styler.tables.isEmpty else { return }
            syncTableViews(force: false, layoutIsDone: true)
        }

        /// Collapsed markers are control-character glyphs with zero advance. (Null glyphs get absorbed
        /// into the line above when a paragraph starts with them, which changes its height.)
        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldUse action: NSLayoutManager.ControlCharacterAction,
                           forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
            guard let storage = layoutManager.textStorage, charIndex < storage.length else { return action }
            // Between lines of pictures (a row of badges): a space, so they sit on one line.
            if storage.attribute(.typtopSoftBreak, at: charIndex, effectiveRange: nil) != nil { return .whitespace }
            guard storage.attribute(.typtopHidden, at: charIndex, effectiveRange: nil) != nil else { return action }
            return .zeroAdvancement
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
                modified![i] = .controlCharacter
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
    /// The least space left and right of the text, which is what the margin is when the window is narrow.
    static let minimumSideMargin: CGFloat = 34

    /// Lets the coordinator take a code block that is dropped or pasted (return `true` when it did): a block
    /// goes on lines of its own, even when it lands in the middle of a line.
    var onPasteCodeBlock: ((String) -> Bool)?

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == .string, let text = pboard.string(forType: .string), onPasteCodeBlock?(text) == true { return true }
        return super.readSelection(from: pboard, type: type)
    }

    /// A code block dropped at a text position (the drop point). Called with the text, the position and whether
    /// the dragged selection is to be moved (rather than copied). Returns whether it handled the drop.
    var onDropCodeBlock: ((String, Int, Bool) -> Bool)?

    // Dropping text is the text view's own business, which put a dropped block right after the text at the drop
    // point. A code block is handled here instead, so it can go on lines of its own.
    // While a code block is dragged over another one, a line under that block shows where it will land (the
    // text view's own caret would point into the middle of the other block's code).

    /// The code block (by where it starts) the dragged block will land under, if it is over a block.
    private(set) var dropIndicatorBlock: Int?
    /// Asks which block a dragged code block would be dropped inside: the text, the drop position, and whether the
    /// selection is being moved. `nil`: none, so the text view's caret is fine.
    var dropHostForCodeBlock: ((String, Int, Bool) -> Int?)?

    func updateDropIndicator(text: String?, location: Int, moveFromSelection: Bool) {
        let host = text.flatMap { dropHostForCodeBlock?($0, location, moveFromSelection) }
        guard host != dropIndicatorBlock else { return }
        dropIndicatorBlock = host
        labelOverlay.needsDisplay = true
        needsDisplay = true
    }

    /// A drag from this text view, or from one of its tables (a table dragged by its edge).
    private func isFromHere(_ sender: NSDraggingInfo) -> Bool {
        (sender.draggingSource as AnyObject?) === self || (sender.draggingSource as? TableBlockView)?.host === self
    }

    private func updateDropIndicator(for sender: NSDraggingInfo) {
        let location = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        let isLocal = isFromHere(sender)
        updateDropIndicator(text: sender.draggingPasteboard.string(forType: .string), location: location,
                            moveFromSelection: isLocal && !NSEvent.modifierFlags.contains(.option))
    }

    func clearDropIndicator() { updateDropIndicator(text: nil, location: 0, moveFromSelection: false) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingUpdated(sender)
        updateDropIndicator(for: sender)
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        clearDropIndicator()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        clearDropIndicator()
    }

    // The text view marks the drop spot with its caret; with the line under a block showing, it stays hidden.
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        if dropIndicatorBlock != nil { return }
        super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
    }

    /// The line under a block that shows where a dragged block will land (text view coordinates).
    /// The line under an element a dragged table will go after (not a code block): text view coordinates.
    var dropLineAfterElement: ((Int) -> NSRect?)?

    func dropIndicatorRect() -> NSRect? {
        guard let host = dropIndicatorBlock else { return nil }
        guard let block = codeBlockGeometries().first(where: { $0.range.location == host }) else { return dropLineAfterElement?(host) }
        let gap = LiveMarkdownStyler.codeBlockMargin
        return NSRect(x: block.box.minX, y: block.box.maxY + gap / 2 - 1.5, width: block.box.width, height: 3)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        clearDropIndicator()
        if let text = sender.draggingPasteboard.string(forType: .string), (text.contains("\n") || text.hasPrefix(">")) {
            let location = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            let isLocal = isFromHere(sender)
            let copying = NSEvent.modifierFlags.contains(.option)
            if onDropCodeBlock?(text, location, isLocal && !copying) == true { return true }
        }
        return super.performDragOperation(sender)
    }

    /// Lets the coordinator take typed text (return `true` when it did).
    var onInsertText: ((Any, NSRange) -> Bool)?

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if onInsertText?(string, replacementRange) == true { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    /// Called with the click position (text view coordinates); return `true` to swallow the click.
    var onCheckboxClick: ((NSPoint) -> Bool)?
    /// The lines of toggle summaries (the whole width), and what a click on one does (return `true` when it did something).
    var summaryRects: (() -> [NSRect])?
    var onSummaryClick: ((NSPoint) -> Bool)?
    /// The click areas of horizontal rules (the rule's line, a little taller than it is) and what clicking one does: it selects the rule.
    var ruleRects: (() -> [(location: Int, rect: NSRect)])?
    var onSelectRule: ((Int) -> Void)?
    /// The lines of the block quote whose edge is under a point (a click there selects it, a drag moves it), and the
    /// strips that make up those edges.
    var quoteEdge: ((NSPoint) -> NSRange?)?
    var quoteEdgeRects: (() -> [NSRect])?
    /// The summary under the point: where its line starts and its text. While the pointer is over it, it is accent-coloured.
    var summaryHover: ((NSPoint) -> (line: Int, text: NSRange)?)?
    private var hoveredSummary: (line: Int, text: NSRange)?

    /// Lights up (or stops lighting up) the summary under the pointer.
    func updateSummaryHover(at point: NSPoint?) {
        let next = point.flatMap { summaryHover?($0) }
        guard next?.line != hoveredSummary?.line || next?.text != hoveredSummary?.text else { return }
        if let old = hoveredSummary, let lm = layoutManager {
            let length = (string as NSString).length
            if NSMaxRange(old.text) <= length { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old.text) }
        }
        hoveredSummary = next
        (layoutManager as? CheckboxLayoutManager)?.hoveredSummaryLine = next?.line
        if let next, let lm = layoutManager, NSMaxRange(next.text) <= (string as NSString).length {
            lm.addTemporaryAttribute(.foregroundColor, value: Palette.hoverStrongNS, forCharacterRange: next.text)
        }
        needsDisplay = true
    }

    /// After the text was restyled: the summary under the pointer may have moved or gone.
    func refreshSummaryHover() {
        guard hoveredSummary != nil else { return }
        layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: (string as NSString).length))
        hoveredSummary = nil
        (layoutManager as? CheckboxLayoutManager)?.hoveredSummaryLine = nil
        if let window { updateSummaryHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }
    /// Whether the point is on a table's alignment buttons, where the pointer is the plain arrow.
    var tablePointer: ((NSPoint) -> Bool)?
    /// The clickable links, the pointer is over one (index into the list) and what clicking does.
    var linkHits: (() -> [MarkdownTextView.Coordinator.LinkHit])?
    var onOpenLink: ((String) -> Void)?
    var onEditLink: ((MarkdownTextView.Coordinator.LinkHit) -> Void)?
    private(set) var hoveredLinkSpan: Int? {
        didSet { if oldValue != hoveredLinkSpan { onHoveredLinkChange?(hoveredLinkSpan) } }
    }
    /// The pointer moved onto a link (its span) or off it (nil): room is made for its edit icon.
    var onHoveredLinkChange: ((Int?) -> Void)?

    /// How visible the hovered link's edit icon is: it fades in as the text after the link slides aside.
    var linkIconOpacity: CGFloat = 1 {
        didSet { if oldValue != linkIconOpacity { labelOverlay.needsDisplay = true } }
    }

    /// Forgets the link under the pointer (after a restyle, the elements may have changed); the next move finds it.
    func forgetHoveredLink() { hoveredLinkSpan = nil }

    /// Set while a "move left" key command runs, so the cursor can skip a list or heading prefix
    /// backwards (to the line above) instead of being put back where the text begins.
    private(set) var isMovingBackward = false

    private func movingBackward(_ move: () -> Void) {
        isMovingBackward = true
        defer { isMovingBackward = false }
        move()
    }

    override func moveLeft(_ sender: Any?) { movingBackward { super.moveLeft(sender) } }
    override func moveBackward(_ sender: Any?) { movingBackward { super.moveBackward(sender) } }
    override func moveWordLeft(_ sender: Any?) { movingBackward { super.moveWordLeft(sender) } }
    override func moveWordBackward(_ sender: Any?) { movingBackward { super.moveWordBackward(sender) } }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let pill = pillUnder(point) { showHeadingMenu(for: pill); return }
        if let block = copyButtonUnder(point) { copyCode(ofBlockAt: block.range.location); return }
        if let label = codeLanguageLabel(at: point) { showCodeLanguageMenu(blockLocation: label.blockLocation, language: label.language, labelRect: label.rect); return }
        // A click on the padding around a block's code (not on a line of code) selects the block.
        if let block = codeBlock(at: point), isOnCodeBlockEdge(point, of: block) {
            window?.makeFirstResponder(self)
            onSelectCodeBlock?(block.range.location)
            trackBlockEdgePress(from: event)
            return
        }
        if let lines = quoteEdge?(point) {
            window?.makeFirstResponder(self)
            setSelectedRange(lines)
            trackBlockEdgePress(from: event)
            return
        }
        if let rule = ruleRects?().first(where: { $0.rect.contains(point) }) {
            window?.makeFirstResponder(self)
            onSelectRule?(rule.location)
            trackBlockEdgePress(from: event)
            return
        }
        if onCheckboxClick?(point) == true { return }
        if onSummaryClick?(point) == true { return }
        if let hits = linkHits?() {
            if let hit = hits.first(where: { $0.iconRect?.insetBy(dx: -2, dy: -2).contains(point) == true && $0.span == hoveredLinkSpan }) {
                onEditLink?(hit); return
            }
            if let hit = hits.first(where: { $0.textRects.contains { $0.contains(point) } }) { onOpenLink?(hit.destination); return }
        }
        super.mouseDown(with: event) // returns when the mouse button is released
        onMouseUp?()
    }

    // The text view draws nothing outside its text container, so the heading labels, which sit in the
    // margin to its left, are painted by a transparent view laid over it.
    private lazy var labelOverlay = HeadingLabelOverlay(textView: self)

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        labelOverlay.frame = bounds
        labelOverlay.autoresizingMask = [.width, .height]
        addSubview(labelOverlay)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            if newValue { labelOverlay.needsDisplay = true }
        }
    }

    // MARK: Heading labels: shown while the cursor is on a heading or the pointer is over it; click for a menu

    struct HeadingPill {
        var rect: NSRect
        var level: Int
        /// Index of the character the label belongs to (the last one of the collapsed `## `).
        var labelCharacter: Int
    }

    /// Labels (and their clicks) only exist in the editable Formatted view.
    var headingLabelsEnabled = false
    /// The heading label the pointer is over the heading line of, if any.
    private(set) var hoveredPillCharacter: Int?
    /// Whether the pointer is over the pill itself (it lights up).
    private(set) var isPointerOverPill = false
    /// Whether the pointer is over the edit icon of the hovered link (it lights up).
    private(set) var isPointerOverLinkIcon = false
    /// The task checkbox under the pointer (its outline or fill lights up).
    private(set) var hoveredCheckboxRect: NSRect?
    private var hoverTrackingArea: NSTrackingArea?
    /// Called with a label character and a level (0 = paragraph) when one is picked from the menu.
    var onChangeHeadingLevel: ((Int, Int) -> Void)?
    private var menuLabelCharacter = 0

    /// The pills to paint: headings the cursor is on, plus the one the pointer is over.
    func visibleHeadingPills(in dirtyRect: NSRect? = nil) -> [HeadingPill] {
        guard headingLabelsEnabled, let storage = textStorage, let lm = layoutManager, let container = textContainer, storage.length > 0 else { return [] }
        let origin = textContainerOrigin
        var chars = NSRange(location: 0, length: storage.length)
        if let dirtyRect {
            let visible = lm.glyphRange(forBoundingRect: dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
            chars = lm.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
        }
        var pills: [HeadingPill] = []
        storage.enumerateAttribute(.typtopHeadingLabel, in: chars) { value, range, _ in
            guard let level = value as? Int else { return }
            let isActive = storage.attribute(.typtopHeadingActive, at: range.location, effectiveRange: nil) != nil
            guard isActive || range.location == hoveredPillCharacter else { return }
            let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let line = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let baseline = line.minY + lm.location(forGlyphAt: glyphs.location).y
            let headingFont = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 16)
            let textWidth = NSAttributedString(string: "H\(level)", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold)]).size().width
            let size = NSSize(width: (textWidth + 8).rounded(), height: 16)
            // Right edge just left of the text column; centred on the middle of the capital letters.
            let centreY = origin.y + baseline - headingFont.capHeight / 2
            pills.append(HeadingPill(rect: NSRect(x: origin.x - 4 - size.width, y: centreY - size.height / 2, width: size.width, height: size.height),
                                     level: level, labelCharacter: range.location))
        }
        return pills
    }

    /// The label character of the heading whose line the point is on. The margin counts as part of the line.
    func headingLabelCharacter(at point: NSPoint) -> Int? {
        guard headingLabelsEnabled, let storage = textStorage, let lm = layoutManager, let container = textContainer, storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let p = NSPoint(x: max(point.x - origin.x, 0), y: point.y - origin.y)
        guard p.y >= 0 else { return nil }
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard p.y >= line.minY, p.y <= line.maxY else { return nil }
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: lm.characterIndexForGlyph(at: glyph), length: 0))
        var found: Int?
        storage.enumerateAttribute(.typtopHeadingLabel, in: paragraph) { value, range, stop in
            if value != nil { found = range.location; stop.pointee = true }
        }
        return found
    }

    /// Follows the pointer: shows the label of the heading it is over, and lights it up when over the pill.
    func updateHover(at point: NSPoint) {
        updateSummaryHover(at: point)
        let overLink = linkHits?().first { hit in
            hit.textRects.contains { $0.insetBy(dx: -1, dy: -1).contains(point) }
                || (hit.span == hoveredLinkSpan && hit.iconRect?.insetBy(dx: -4, dy: -4).contains(point) == true)
        }?.span
        let overIcon = overLink.flatMap { span in linkHits?().first { $0.span == span }?.iconRect }?.insetBy(dx: -2, dy: -2).contains(point) ?? false
        if overLink != hoveredLinkSpan || overIcon != isPointerOverLinkIcon {
            hoveredLinkSpan = overLink
            isPointerOverLinkIcon = overIcon
            labelOverlay.needsDisplay = true
        }
        let box = checkboxRects?().first { $0.contains(point) }
        if box != hoveredCheckboxRect {
            for rect in [hoveredCheckboxRect, box].compactMap({ $0 }) { setNeedsDisplay(rect.insetBy(dx: -2, dy: -2)) }
            hoveredCheckboxRect = box
        }
        let block = codeBlock(at: point)?.range.location
        let overButton = copyButtonUnder(point) != nil
        if block != hoveredCodeBlock || overButton != isPointerOverCopyButton {
            hoveredCodeBlock = block
            isPointerOverCopyButton = overButton
            labelOverlay.needsDisplay = true
        }
        let label = headingLabelCharacter(at: point)
        let overPill = pillUnder(point) != nil
        guard label != hoveredPillCharacter || overPill != isPointerOverPill else { return }
        hoveredPillCharacter = label
        isPointerOverPill = overPill
        labelOverlay.needsDisplay = true
    }

    func pillUnder(_ point: NSPoint) -> HeadingPill? {
        visibleHeadingPills().first { $0.rect.insetBy(dx: -3, dy: -3).contains(point) }
    }

    /// The menu for a heading label: Heading 1 to 6 and Paragraph, the current one ticked.
    func makeHeadingMenu(current: Int) -> NSMenu {
        let menu = NSMenu(title: "Heading Level")
        for level in 1...6 {
            let item = NSMenuItem(title: "Heading \(level)", action: #selector(chooseHeadingLevel(_:)), keyEquivalent: "")
            item.tag = level
            item.target = self
            item.state = level == current ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let paragraph = NSMenuItem(title: "Paragraph", action: #selector(chooseHeadingLevel(_:)), keyEquivalent: "")
        paragraph.tag = 0
        paragraph.target = self
        menu.addItem(paragraph)
        return menu
    }

    @objc private func chooseHeadingLevel(_ sender: NSMenuItem) {
        onChangeHeadingLevel?(menuLabelCharacter, sender.tag)
    }

    private func showHeadingMenu(for pill: HeadingPill) {
        menuLabelCharacter = pill.labelCharacter
        let menu = makeHeadingMenu(current: pill.level)
        menu.popUp(positioning: nil, at: NSPoint(x: pill.rect.minX, y: pill.rect.maxY + 4), in: self)
        updateHover(at: convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))
    }

    /// Rectangles (text view coordinates) over task checkboxes: the pointer is a pointing hand there.
    var checkboxRects: (() -> [NSRect])?
    private var checkboxTrackingAreas: [NSTrackingArea] = []

    // NSTextView sets its own I-beam, and overlapping cursor rects don't reliably beat it. Instead each
    // checkbox gets a tracking area that asks for a cursor update, which we answer with a pointing hand.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        checkboxTrackingAreas.forEach(removeTrackingArea)
        checkboxTrackingAreas = ((checkboxRects?() ?? []) + (summaryRects?() ?? []) + (ruleRects?().map(\.rect) ?? []) + linkRects() + codeLanguageLabelRects() + copyButtonRects() + codeBlockEdgeRects() + (quoteEdgeRects?() ?? [])).map {
            NSTrackingArea(rect: $0, options: [.cursorUpdate, .mouseMoved, .activeInKeyWindow], owner: self, userInfo: nil)
        }
        checkboxTrackingAreas.forEach(addTrackingArea)
        // The whole view, margin included: follows the pointer for the heading labels.
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let hover = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(hover)
        hoverTrackingArea = hover
    }

    override func cursorUpdate(with event: NSEvent) {
        if let cursor = pointerOverride(at: convert(event.locationInWindow, from: nil)) { cursor.set() } else { super.cursorUpdate(with: event) }
    }

    // The text view sets its I-beam on every mouse move. Setting the hand after it made the pointer flicker
    // between the two, so over a checkbox or heading label the text view doesn't see the move at all.
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // Over a table the table view sets the pointer (a resize arrow on column borders); the text view's I-beam
        // would fight it.
        if subviews.contains(where: { $0 is TableBlockView && $0.hitTest(point) != nil }) { return }
        updateHover(at: point)
        if let cursor = pointerOverride(at: point) {
            cursor.set()
        } else {
            super.mouseMoved(with: event)
        }
    }

    /// The pointer to show instead of the text view's own I-beam: the hand over things that are clicked, the
    /// plain arrow over the edge of a code block (a click there selects the block instead of placing the cursor).
    /// `nil` over text, where the I-beam stays.
    func pointerOverride(at point: NSPoint) -> NSCursor? {
        if tablePointer?(point) == true { return .arrow } // the alignment buttons of a table
        if wantsPointingHand(at: point) { return .pointingHand }
        if let block = codeBlock(at: point), isOnCodeBlockEdge(point, of: block) { return Self.moveCursor }
        if ruleRects?().contains(where: { $0.rect.contains(point) }) == true { return Self.moveCursor } // a click selects the rule
        if quoteEdge?(point) != nil { return Self.moveCursor } // a click selects the quote, a drag moves it
        return nil
    }

    /// The four-way "move" pointer, shown over a code block's edge (a click selects the block, a drag moves it).
    /// macOS has no public cursor for it, so it is drawn from the SF Symbol, with a white outline to show on any background.
    static let moveCursor: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        func symbol(_ color: NSColor) -> NSImage? {
            let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .bold).applying(.init(paletteColors: [color]))
            return NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        }
        let image = NSImage(size: size, flipped: false) { rect in
            guard let white = symbol(.white), let black = symbol(.black) else { return false }
            let glyph = black.size
            let centre = NSRect(x: (rect.width - glyph.width) / 2, y: (rect.height - glyph.height) / 2, width: glyph.width, height: glyph.height)
            for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0), (-1.0, -1.0), (1.0, 1.0), (-1.0, 1.0), (1.0, -1.0)] {
                white.draw(in: centre.offsetBy(dx: dx, dy: dy))
            }
            black.draw(in: centre)
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    // MARK: Dragging a block by its edge

    /// Supplies the next drag or mouse-up event while a click on a block's edge is tracked. `nil`: use the window's
    /// event queue. (Replaceable, so tests can script a click or a drag.)
    var trackingEventSource: (() -> NSEvent?)?
    /// Starts dragging the selection (the whole block) somewhere else. `nil`: the text view's own drag of the selection.
    var startSelectionDrag: ((NSEvent) -> Void)?

    private func nextTrackingEvent() -> NSEvent? {
        if let trackingEventSource { return trackingEventSource() }
        return window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true)
    }

    /// A press on a block's edge has selected the block. A click ends there; moving the mouse on picks the block up:
    /// the selection is dragged like any selected text, and dropping it elsewhere moves it.
    private func trackBlockEdgePress(from event: NSEvent) {
        let start = event.locationInWindow
        while let next = nextTrackingEvent() {
            if next.type == .leftMouseUp { return }
            let moved = hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y)
            guard moved > 4 else { continue }
            if let startSelectionDrag { startSelectionDrag(next) } else { _ = dragSelection(with: next, offset: .zero, slideBack: true) }
            return
        }
    }

    /// The four strips of a block's box that make up its edge (for the pointer's tracking areas).
    func codeBlockEdgeRects() -> [NSRect] {
        codeBlockGeometries().flatMap { block -> [NSRect] in
            let box = block.box
            let top = block.language == nil ? LiveMarkdownStyler.codeBlockPaddingY : LiveMarkdownStyler.codeBlockLanguagePaddingTop
            let bottom = LiveMarkdownStyler.codeBlockPaddingY, side = LiveMarkdownStyler.codeBlockPaddingX
            return [
                NSRect(x: box.minX, y: box.minY, width: box.width, height: top),
                NSRect(x: box.minX, y: box.maxY - bottom, width: box.width, height: bottom),
                NSRect(x: box.minX, y: box.minY + top, width: side, height: box.height - top - bottom),
                NSRect(x: box.maxX - side, y: box.minY + top, width: side, height: box.height - top - bottom),
            ]
        }
    }

    // MARK: Code blocks: click the edges to select the block, a copy button on hover

    /// Set while the view shows formatted text (editable or locked): code blocks can be selected and copied.
    var codeBlockControlsEnabled = false
    /// The code block (by where it starts) the pointer is over.
    private(set) var hoveredCodeBlock: Int?
    /// Whether the pointer is over the copy button itself (it lights up like a heading label).
    private(set) var isPointerOverCopyButton = false
    /// The block whose code was just copied (its button shows a check for a moment).
    private(set) var copiedCodeBlock: Int?
    private var copiedTimer: Timer?
    /// Where copied code goes (replaceable, so tests don't touch the real clipboard).
    var codePasteboard: NSPasteboard = .general
    /// Called with a block's location when its edge is clicked.
    var onSelectCodeBlock: ((Int) -> Void)?

    static let copyButtonSize: CGFloat = 24
    static let copyButtonInset: CGFloat = 4

    /// The code blocks' boxes, in text view coordinates.
    func codeBlockGeometries() -> [CheckboxLayoutManager.CodeBoxGeometry] {
        guard codeBlockControlsEnabled, let manager = layoutManager as? CheckboxLayoutManager else { return [] }
        let origin = textContainerOrigin
        return manager.codeBoxes().map { block in
            var moved = block
            moved.box = block.box.offsetBy(dx: origin.x, dy: origin.y)
            moved.labelRect = block.labelRect?.offsetBy(dx: origin.x, dy: origin.y)
            return moved
        }
    }

    /// The copy button of a block: top right inside its box.
    func copyButtonRect(for block: CheckboxLayoutManager.CodeBoxGeometry) -> NSRect {
        NSRect(x: block.box.maxX - Self.copyButtonInset - Self.copyButtonSize, y: block.box.minY + Self.copyButtonInset,
               width: Self.copyButtonSize, height: Self.copyButtonSize)
    }

    /// The block whose box the point is in.
    func codeBlock(at point: NSPoint) -> CheckboxLayoutManager.CodeBoxGeometry? {
        let radius = LiveMarkdownStyler.codeBlockCornerRadius
        // The rounded shape, not its bounding rectangle: the cut-off corners are outside the block.
        return codeBlockGeometries().first { $0.box.contains(point) && NSBezierPath(roundedRect: $0.box, xRadius: radius, yRadius: radius).contains(point) }
    }

    /// The copy button under the point, shown only for the block the pointer is over.
    func copyButtonUnder(_ point: NSPoint) -> CheckboxLayoutManager.CodeBoxGeometry? {
        guard let hovered = hoveredCodeBlock else { return nil }
        return codeBlockGeometries().first { $0.range.location == hovered && copyButtonRect(for: $0).insetBy(dx: -2, dy: -2).contains(point) }
    }

    /// Whether the point is in the margin-like edge of a code block's box (its padding, not its lines of code).
    func isOnCodeBlockEdge(_ point: NSPoint, of block: CheckboxLayoutManager.CodeBoxGeometry) -> Bool {
        guard block.box.contains(point) else { return false }
        let padTop = block.language == nil ? LiveMarkdownStyler.codeBlockPaddingY : LiveMarkdownStyler.codeBlockLanguagePaddingTop
        let inner = NSRect(x: block.box.minX + LiveMarkdownStyler.codeBlockPaddingX, y: block.box.minY + padTop,
                           width: block.box.width - 2 * LiveMarkdownStyler.codeBlockPaddingX,
                           height: block.box.height - padTop - LiveMarkdownStyler.codeBlockPaddingY)
        return !inner.contains(point)
    }

    /// Puts a block's code (without its fences) on the clipboard and shows a check on its button for a moment.
    func copyCode(ofBlockAt location: Int) {
        guard let block = codeBlockGeometries().first(where: { $0.range.location == location }), let storage = textStorage else { return }
        var code = block.content.length > 0 ? (storage.string as NSString).substring(with: block.content) : ""
        if code.hasSuffix("\n") { code.removeLast() }   // the line break that ends the last line isn't part of the code
        codePasteboard.clearContents()
        codePasteboard.setString(code, forType: .string)
        copiedCodeBlock = location
        labelOverlay.needsDisplay = true
        copiedTimer?.invalidate()
        copiedTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.copiedCodeBlock = nil
                self?.labelOverlay.needsDisplay = true
            }
        }
    }

    /// Where the copy buttons are (for the pointer): every block's, since the pointer reveals the button by entering the block.
    func copyButtonRects() -> [NSRect] {
        codeBlockGeometries().map { copyButtonRect(for: $0).insetBy(dx: -2, dy: -2) }
    }

    // MARK: Code language labels: click for a menu of languages

    /// Languages offered by the menu: the identifier written after the fence, and its name.
    static let codeLanguages: [(id: String, title: String)] = [
        ("bash", "Bash"), ("c", "C"), ("cpp", "C++"), ("csharp", "C#"), ("css", "CSS"), ("diff", "Diff"), ("go", "Go"),
        ("html", "HTML"), ("java", "Java"), ("javascript", "JavaScript"), ("json", "JSON"), ("kotlin", "Kotlin"),
        ("markdown", "Markdown"), ("objc", "Objective-C"), ("php", "PHP"), ("python", "Python"), ("ruby", "Ruby"),
        ("rust", "Rust"), ("shell", "Shell"), ("sql", "SQL"), ("swift", "Swift"), ("typescript", "TypeScript"),
        ("xml", "XML"), ("yaml", "YAML"),
    ]

    /// Called with a code block's location and the language picked from the menu (`nil`: none).
    var onChangeCodeLanguage: ((Int, String?) -> Void)?
    private var menuCodeBlockLocation = 0

    /// Language label rectangles (text view coordinates) of the code blocks that have one.
    func codeLanguageLabelRects() -> [NSRect] {
        guard headingLabelsEnabled, let manager = layoutManager as? CheckboxLayoutManager else { return [] }
        let origin = textContainerOrigin
        return manager.codeBoxes().compactMap { $0.labelRect?.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -4, dy: -3) }
    }

    /// The language label under a point, with the block it belongs to.
    func codeLanguageLabel(at point: NSPoint) -> (blockLocation: Int, language: String, rect: NSRect)? {
        guard headingLabelsEnabled, let manager = layoutManager as? CheckboxLayoutManager else { return nil }
        let origin = textContainerOrigin
        for block in manager.codeBoxes() {
            guard let language = block.language, let label = block.labelRect else { continue }
            let rect = label.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -4, dy: -3)
            if rect.contains(point) { return (block.range.location, language, rect) }
        }
        return nil
    }

    /// The menu of languages, the current one ticked. "None" removes the language.
    func makeCodeLanguageMenu(current: String?) -> NSMenu {
        let menu = NSMenu(title: "Language")
        func add(_ title: String, id: String, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: #selector(chooseCodeLanguage(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            item.state = id.lowercased() == (current ?? "").lowercased() ? .on : .off
            menu.addItem(item)
        }
        add("None", id: "", to: menu)
        menu.items[0].state = (current ?? "").isEmpty ? .on : .off
        menu.addItem(.separator())
        // A language that isn't in the list (typed by hand) is shown too, ticked.
        if let current, !current.isEmpty, !Self.codeLanguages.contains(where: { $0.id == current.lowercased() }) {
            add(current, id: current, to: menu)
        }
        for language in Self.codeLanguages { add(language.title, id: language.id, to: menu) }
        return menu
    }

    @objc private func chooseCodeLanguage(_ sender: NSMenuItem) {
        let id = (sender.representedObject as? String) ?? ""
        onChangeCodeLanguage?(menuCodeBlockLocation, id.isEmpty ? nil : id)
    }

    /// Right-clicking a code block selects it (so it is clear which block the menu is about) and offers its language,
    /// which is the way to give a block that has none a language, and a copy of its code. On the edge of the block
    /// the menu is just those; over its code they come first in the usual text menu. A selection of some of the code
    /// is left alone, so the usual Copy still copies it.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard codeBlockControlsEnabled, let block = codeBlock(at: point) else { return super.menu(for: event) }
        let onEdge = isOnCodeBlockEdge(point, of: block)
        let selection = selectedRange()
        let keepsCodeSelection = !onEdge && selection.length > 0 && selection.location >= block.content.location && NSMaxRange(selection) <= NSMaxRange(block.content)
        if !keepsCodeSelection { onSelectCodeBlock?(block.range.location) }

        menuCodeBlockLocation = block.range.location
        var items: [NSMenuItem] = []
        if headingLabelsEnabled { // (the language can be changed only where the text can be edited)
            let language = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
            language.submenu = makeCodeLanguageMenu(current: block.language)
            items.append(language)
        }
        let copy = NSMenuItem(title: "Copy Block", action: #selector(copyBlockFromMenu(_:)), keyEquivalent: "")
        copy.target = self
        items.append(copy)

        let menu: NSMenu
        if onEdge {
            menu = NSMenu()
            items.forEach(menu.addItem)
        } else {
            menu = super.menu(for: event) ?? NSMenu()
            menu.insertItem(.separator(), at: 0)
            for item in items.reversed() { menu.insertItem(item, at: 0) }
        }
        return menu
    }

    @objc private func copyBlockFromMenu(_ sender: NSMenuItem) {
        copyBlock(at: menuCodeBlockLocation)
    }

    /// Puts the whole block on the clipboard, fences included, as Markdown: pasting it (here or elsewhere) gives a
    /// code block again. (The copy button on the block copies just the code.)
    func copyBlock(at location: Int) {
        guard let block = codeBlockGeometries().first(where: { $0.range.location == location }), let storage = textStorage else { return }
        var range = block.range
        let text = storage.string as NSString
        if NSMaxRange(range) < text.length, text.character(at: NSMaxRange(range)) == 0x0A { range.length += 1 } // the closing fence's line break
        codePasteboard.clearContents()
        codePasteboard.setString(text.substring(with: range), forType: .string)
    }

    private func showCodeLanguageMenu(blockLocation: Int, language: String, labelRect: NSRect) {
        menuCodeBlockLocation = blockLocation
        makeCodeLanguageMenu(current: language).popUp(positioning: nil, at: NSPoint(x: labelRect.minX, y: labelRect.maxY + 2), in: self)
    }

    /// Over a task checkbox, a heading label or a code language label: things that are clicked, not typed into.
    /// Where the pointer is a hand: the text of the links, and the edit icon of the one under the pointer.
    func linkRects() -> [NSRect] {
        (linkHits?() ?? []).flatMap { hit in hit.textRects + (hit.span == hoveredLinkSpan ? [hit.iconRect].compactMap { $0 } : []) }
    }

    func wantsPointingHand(at point: NSPoint) -> Bool {
        (checkboxRects?() ?? []).contains { $0.contains(point) } || (summaryRects?() ?? []).contains { $0.contains(point) } || linkRects().contains { $0.contains(point) } || pillUnder(point) != nil || codeLanguageLabel(at: point) != nil || copyButtonUnder(point) != nil
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateSummaryHover(at: nil)
        if hoveredLinkSpan != nil { hoveredLinkSpan = nil; labelOverlay.needsDisplay = true }
        if hoveredPillCharacter != nil || isPointerOverPill || hoveredCodeBlock != nil || isPointerOverLinkIcon {
            hoveredPillCharacter = nil
            isPointerOverPill = false
            hoveredCodeBlock = nil
            isPointerOverCopyButton = false
            isPointerOverLinkIcon = false
            labelOverlay.needsDisplay = true
        }
        if let box = hoveredCheckboxRect {
            hoveredCheckboxRect = nil
            setNeedsDisplay(box.insetBy(dx: -2, dy: -2))
        }
    }

    /// Where the text starts. The text view works this out from the extent of the laid-out text, which changes as
    /// lines are added (and while the last empty line has no text), so the whole page moved a few points up and down
    /// as you pressed Return and typed. Here it comes only from the first line: the page starts where the first
    /// line's text starts, `textContainerInset.height` from the top, always.
    override var textContainerOrigin: NSPoint {
        var origin = super.textContainerOrigin
        guard let lm = layoutManager as? CheckboxLayoutManager else { return origin }
        // (Only once the text has been laid out: asking sooner would force a layout before the text is styled.)
        // Whether there is text is asked of the storage, not `numberOfGlyphs`: that makes the layout manager generate the
        // glyphs of the whole document, and this is asked over and over while a long text is laid out.
        let firstLineTop: CGFloat
        if (textStorage?.length ?? 0) > 0 {
            guard lm.firstUnlaidGlyphIndex() > 0 else { return origin }
            // Only read if already laid out: with layout done where needed, asking could start a layout, which asks for
            // the container's origin again: endless recursion.
            let first = lm.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil, withoutAdditionalLayout: true)
            guard first.height > 0 else { return origin }
            firstLineTop = first.minY
        } else {
            guard lm.extraLineFragmentRect.height > 0 else { return origin }
            firstLineTop = lm.extraLineFragmentUsedRect.minY
        }
        origin.y = textContainerInset.height - firstLineTop
        return origin
    }

    /// Called after the text view draws (tables waiting to be placed are placed then).
    var onDraw: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        onDraw?()
    }

    /// Called (once the change has settled) when the width changes: the column, and with it tables, moved or resized.
    var onWidthChange: (() -> Void)?
    private var widthChangePending = false

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        updateTrackingAreas()
        let side = max(Self.minimumSideMargin, (newSize.width - maxColumnWidth) / 2)
        if textContainerInset.width != side {
            // Top margin to the first line's glyphs: the text view measures it from the top of the fitted line
            // rectangle, which no longer includes the extra space above the text, so it is a bit larger.
            textContainerInset = NSSize(width: side, height: 34)
        }
        // Tables are views over the text: they don't follow a new width by themselves. (They used to be put right
        // when the whole text had been laid out again; with layout done only where needed, that no longer happens.)
        if widthChanged, onWidthChange != nil, !widthChangePending {
            widthChangePending = true
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.widthChangePending = false
                    self.onWidthChange?()
                }
            }
        }
    }
}

/// Paints a real checkbox over the (invisible) `[ ]` / `[x]` characters of task list items.
final class CheckboxLayoutManager: NSLayoutManager {
    /// The empty last line of the text (after a final line break) is laid out as a rectangle the height of a whole line,
    /// so the caret on it was taller and higher than on a line with text, and the text got shorter by a few points when
    /// you typed there. Its used rectangle is fitted to the text like every other line: as tall as the font, at the
    /// bottom of the line.
    override func setExtraLineFragmentRect(_ fragmentRect: NSRect, usedRect: NSRect, textContainer container: NSTextContainer) {
        var used = usedRect
        // The font of the text before the empty line (its line break); with no text at all, the one typing starts with.
        var font = firstTextView?.typingAttributes[.font] as? NSFont
        if let storage = textStorage, storage.length > 0, let last = storage.attribute(.font, at: storage.length - 1, effectiveRange: nil) as? NSFont {
            font = last
        }
        if let font {
            let natural = font.ascender - font.descender + font.leading
            if fragmentRect.height > natural {
                used.origin.y = fragmentRect.maxY - natural
                used.size.height = natural
            }
        }
        super.setExtraLineFragmentRect(fragmentRect, usedRect: used, textContainer: container)
    }

    /// With an empty last line the text system reports the used area as starting at the very top of the container,
    /// while with text on the last line it starts where the first line's text starts (a few points lower, since the
    /// lines are fitted to their text). The text view positions all the text from that top, so the whole page moved
    /// up or down by those points when you typed on the empty last line. The area always starts at the first line's text.
    override func usedRect(for container: NSTextContainer) -> NSRect {
        var rect = super.usedRect(for: container)
        guard extraLineFragmentRect.height > 0 else { return rect }
        let top = numberOfGlyphs > 0 ? lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil).minY : extraLineFragmentUsedRect.minY
        if rect.minY < top {
            rect.size.height -= top - rect.minY
            rect.origin.y = top
        }
        return rect
    }

    /// The boxes behind inline code and code blocks. They are painted before the rest of the background, so the
    /// selection highlight is drawn over them.
    /// Glyphs drawn moved to the right without being laid out again: the rest of a line after a hovered link, so its
    /// edit icon doesn't cover the next word. The line keeps its layout (nothing wraps or moves below); what follows
    /// the link is only drawn further right, into the margin if need be.
    var shiftedGlyphs: (range: NSRange, dx: CGFloat)? {
        didSet {
            for change in [oldValue, shiftedGlyphs].compactMap({ $0 }) { invalidateDisplay(forGlyphRange: change.range) }
        }
    }

    /// Draws `glyphsToShow` in pieces: the shifted ones moved right, the others where they are.
    /// The characters of the glyphs being drawn, kept within the text. AppKit can draw while the glyphs are a step
    /// behind a change to the text (they then reach past its end), and reading attributes past the end throws, which
    /// crashed the app. Nil when nothing of them is left.
    func drawnCharacters(forGlyphRange glyphs: NSRange) -> NSRange? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let chars = NSIntersectionRange(characterRange(forGlyphRange: glyphs, actualGlyphRange: nil),
                                        NSRange(location: 0, length: storage.length))
        return chars.length > 0 ? chars : nil
    }

    private func drawInPieces(_ glyphsToShow: NSRange, at origin: NSPoint, _ draw: (NSRange, NSPoint) -> Void) {
        guard let shift = shiftedGlyphs, NSIntersectionRange(shift.range, glyphsToShow).length > 0 else {
            draw(glyphsToShow, origin)
            return
        }
        let moved = NSIntersectionRange(shift.range, glyphsToShow)
        let before = NSRange(location: glyphsToShow.location, length: moved.location - glyphsToShow.location)
        let after = NSRange(location: NSMaxRange(moved), length: NSMaxRange(glyphsToShow) - NSMaxRange(moved))
        if before.length > 0 { draw(before, origin) }
        draw(moved, NSPoint(x: origin.x + shift.dx, y: origin.y))
        if after.length > 0 { draw(after, origin) }
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawInPieces(glyphsToShow, at: origin) { drawBackgroundPiece(forGlyphRange: $0, at: $1) }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawInPieces(glyphsToShow, at: origin) { drawGlyphsPiece(forGlyphRange: $0, at: $1) }
    }

    private func drawBackgroundPiece(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawCodeBackgrounds(forGlyphRange: glyphsToShow, at: origin)
        drawSummaryChevrons(forGlyphRange: glyphsToShow, at: origin)
        drawImages(forGlyphRange: glyphsToShow, at: origin)
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    /// A code block's box, in text container coordinates.
    struct CodeBoxGeometry {
        /// The whole block, fences included.
        var range: NSRange
        var box: NSRect
        var language: String?
        /// Where the language label is drawn (top left of the box), if there is a language.
        var labelRect: NSRect?
        /// The lines of code, without the fences.
        var content: NSRange
    }

    static func languageLabel(_ language: String) -> NSAttributedString {
        NSAttributedString(string: language, attributes: [
            .font: NSFont.systemFont(ofSize: LiveMarkdownStyler.codeBlockLanguageFontSize, weight: .medium),
            .foregroundColor: Palette.tertiaryNS,
        ])
    }

    /// The boxes of all code blocks, in text container coordinates.
    func codeBoxes() -> [CodeBoxGeometry] {
        guard let storage = textStorage, storage.length > 0 else { return [] }
        var boxes: [CodeBoxGeometry] = []
        storage.enumerateAttribute(.typtopCodeBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            // The lines of code: the block without its collapsed fence lines.
            var content = range
            while content.length > 0, storage.attribute(.typtopFenceLine, at: content.location, effectiveRange: nil) != nil {
                content.location += 1; content.length -= 1
            }
            while content.length > 0, storage.attribute(.typtopFenceLine, at: NSMaxRange(content) - 1, effectiveRange: nil) != nil { content.length -= 1 }

            let language = storage.attribute(.typtopCodeLanguage, at: range.location, effectiveRange: nil) as? String
            let padTop = language == nil ? LiveMarkdownStyler.codeBlockPaddingY : LiveMarkdownStyler.codeBlockLanguagePaddingTop
            let padBottom = LiveMarkdownStyler.codeBlockPaddingY
            var top: CGFloat, bottom: CGFloat, left: CGFloat, width: CGFloat
            let glyphs = content.length > 0 ? glyphRange(forCharacterRange: content, actualCharacterRange: nil) : NSRange(location: 0, length: 0)
            if glyphs.length > 0 {
                let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                let last = lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
                // A line's rectangle includes the space after its paragraph; the box stops before it.
                let lastChar = characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)
                let spaceAfter = (storage.attribute(.paragraphStyle, at: min(lastChar, storage.length - 1), effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
                top = first.minY - padTop
                bottom = last.maxY - spaceAfter + padBottom
                left = first.minX
                width = first.width
            } else {
                // A block that was never closed and has no code yet: the empty last line of the text is its line.
                let extra = extraLineFragmentRect
                guard extra.height > 0, NSMaxRange(range) >= storage.length - 1 else { return }
                top = extra.minY - padTop
                bottom = extra.maxY + padBottom
                left = extra.minX
                width = extra.width
            }
            let box = NSRect(x: left, y: top, width: width, height: bottom - top)
            var labelRect: NSRect?
            if let language {
                let size = Self.languageLabel(language).size()
                labelRect = NSRect(x: box.minX + LiveMarkdownStyler.codeBlockPaddingX, y: box.minY + (padTop - size.height) / 2 + 1,
                                   width: size.width, height: size.height)
            }
            boxes.append(CodeBoxGeometry(range: range, box: box, language: language, labelRect: labelRect, content: content))
        }
        return boxes
    }

    /// The bar left of block quote lines, one per level of nesting, in sand. A bar runs unbroken through the
    /// consecutive lines of a quote.
    /// The pictures standing alone on their lines, at the bottom of those lines.
    private func drawImages(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let chars = drawnCharacters(forGlyphRange: glyphsToShow) else { return }
        storage.enumerateAttribute(.typtopImageLine, in: NSRange(location: max(chars.location - 1, 0), length: min(chars.length + 1, storage.length - max(chars.location - 1, 0)))) { value, range, _ in
            guard let key = value as? String, let image = EditorImages.shared.image(forKey: key),
                  let rect = blockImageRect(atLine: range.location, origin: origin) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: ImageMetrics.cornerRadius, yRadius: ImageMetrics.cornerRadius).addClip()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        // Pictures inside a line (badges): in the room their last character makes, centred on the line.
        storage.enumerateAttribute(.typtopInlineImage, in: chars) { value, range, _ in
            guard let key = value as? String, let image = EditorImages.shared.image(forKey: key),
                  let rect = inlineImageRect(at: range.location, origin: origin, image: image) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).addClip()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Where the picture of the picture line starting at `location` is drawn (`origin`: the text container's origin).
    @MainActor
    func blockImageRect(atLine location: Int, origin: NSPoint) -> NSRect? {
        guard let storage = textStorage, let container = textContainers.first, location < storage.length,
              let key = storage.attribute(.typtopImageLine, at: location, effectiveRange: nil) as? String,
              let image = EditorImages.shared.image(forKey: key) else { return nil }
        let glyph = glyphIndexForCharacter(at: location)
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let width = max(container.size.width - 2 * container.lineFragmentPadding, 120)
        let layout = storage.attribute(.typtopImageLayout, at: location, effectiveRange: nil) as? ImageLayout
        let size = ImageMetrics.displaySize(of: image, width: width, layout: layout)
        // A picture in a centred (or right-aligned) HTML paragraph sits in the middle (or at the right).
        let shift: CGFloat = switch layout?.alignment { case .center: (width - size.width) / 2; case .right: width - size.width; default: 0 }
        return NSRect(x: origin.x + line.minX + container.lineFragmentPadding + shift.rounded(),
                      y: origin.y + line.maxY - ImageMetrics.bottomMargin - size.height, width: size.width, height: size.height)
    }

    /// Where a picture inside a line is drawn: `location` is the character that makes room for it.
    @MainActor
    func inlineImageRect(at charIndex: Int, origin: NSPoint, image: NSImage? = nil) -> NSRect? {
        guard let storage = textStorage, charIndex < storage.length else { return nil }
        guard let image = image ?? (storage.attribute(.typtopInlineImage, at: charIndex, effectiveRange: nil) as? String)
            .flatMap({ EditorImages.shared.image(forKey: $0) }) else { return nil }
        let glyph = glyphIndexForCharacter(at: charIndex)
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let lineHeight = (layoutManagerDelegate?.inlineImageHeight) ?? 20
        let size = ImageMetrics.inlineSize(of: image, lineHeight: lineHeight)
        let x = line.minX + location(forGlyphAt: glyph).x + ImageMetrics.inlineGap
        return NSRect(x: origin.x + x, y: (origin.y + used.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    @MainActor private var layoutManagerDelegate: LiveMarkdownStyler? { (delegate as? MarkdownTextView.Coordinator)?.styler }

    /// The summary line (where it starts) the pointer is over: its chevron is accent-coloured too.
    var hoveredSummaryLine: Int?

    /// Where a toggle's chevron is, for the summary line that starts at `character`: in the room before the text.
    func chevronRect(forSummaryAt character: Int) -> NSRect? {
        guard let container = textContainers.first, numberOfGlyphs > 0 else { return nil }
        let glyph = glyphIndexForCharacter(at: character)
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        return NSRect(x: line.minX + container.lineFragmentPadding + 2, y: used.midY - 8, width: 16, height: 16)
    }

    /// The chevron left of a toggle's summary: pointing right when it is closed, down when it is open.
    private func drawSummaryChevrons(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let chars = drawnCharacters(forGlyphRange: glyphsToShow) else { return }
        storage.enumerateAttribute(.typtopSummary, in: chars) { value, range, _ in
            guard let isOpen = value as? Bool, let cell = chevronRect(forSummaryAt: range.location) else { return }
            let box = cell.offsetBy(dx: origin.x, dy: origin.y)
            let c = NSPoint(x: box.midX, y: box.midY)
            let path = NSBezierPath()
            if isOpen {
                path.move(to: NSPoint(x: c.x - 4.5, y: c.y - 2.5)); path.line(to: NSPoint(x: c.x, y: c.y + 2.5)); path.line(to: NSPoint(x: c.x + 4.5, y: c.y - 2.5))
            } else {
                path.move(to: NSPoint(x: c.x - 2.5, y: c.y - 4.5)); path.line(to: NSPoint(x: c.x + 2.5, y: c.y)); path.line(to: NSPoint(x: c.x - 2.5, y: c.y + 4.5))
            }
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            (range.location == hoveredSummaryLine ? Palette.hoverStrongNS : Palette.primaryNS).setStroke()
            path.stroke()
        }
    }

    /// How far a quote's tinted box reaches above its first line and below its last, and how round its corners are.
    static let quotePaddingY: CGFloat = 4
    static let quoteCornerRadius: CGFloat = 0 // square corners

    /// A thin line beside the details of an open toggle, under the middle of its chevron.
    private func drawToggleLines(storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint) {
        // (From the start of the paragraph in view: a toggle's details that begin above still get their line.)
        let text = storage.string as NSString
        let from = text.paragraphRange(for: NSRange(location: chars.location, length: 0)).location
        let range = NSRange(location: from, length: NSMaxRange(chars) - from)
        Palette.borderNS.setFill()
        storage.enumerateAttribute(.typtopToggleBody, in: range) { value, body, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: body, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let style = storage.attribute(.paragraphStyle, at: body.location, effectiveRange: nil) as? NSParagraphStyle
            let indent = max((style?.headIndent ?? LiveMarkdownStyler.toggleIndent) - LiveMarkdownStyler.toggleIndent, 0)
            let x = origin.x + first.minX + container.lineFragmentPadding + indent + 10 // (the chevron's middle, see `chevronRect`)
            NSRect(x: (x - 0.5).rounded(), y: origin.y + first.minY, width: 1, height: max(last.maxY - first.minY, 1)).fill()
        }
    }

    // MARK: Callouts (`> [!NOTE]`)

    /// A callout's colour (its bar, icon and title): red for a warning or caution, the quote's own for the others.
    static func calloutColor(_ type: String?) -> NSColor {
        type == "warning" || type == "caution" ? Palette.rareAccentNS : Palette.secondaryAccentNS
    }

    /// A callout's box: tinted with red for a warning or caution, the quote's own tint for the others.
    static func calloutBackground(_ type: String?) -> NSColor {
        type == "warning" || type == "caution" ? Palette.fade(Palette.rareAccentNS, 0.08) : Palette.subtleBackgroundNS
    }

    static let calloutTitles: [String: (name: String, symbol: String)] = [
        "note": ("Note", "info.circle"), "tip": ("Tip", "lightbulb"), "important": ("Important", "exclamationmark.bubble"),
        "warning": ("Warning", "exclamationmark.triangle"), "caution": ("Caution", "exclamationmark.octagon"),
    ]

    /// The title of each callout whose `[!NOTE]` is hidden (the cursor elsewhere): its icon and name, in its colour,
    /// where the text of that first line would start.
    private func drawCalloutTitles(storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint) {
        let text = storage.string as NSString
        let from = text.paragraphRange(for: NSRange(location: chars.location, length: 0)).location
        storage.enumerateAttribute(.typtopCalloutTitle, in: NSRange(location: from, length: NSMaxRange(chars) - from)) { value, range, _ in
            guard let type = value as? String, let title = Self.calloutTitles[type],
                  storage.attribute(.typtopHidden, at: range.location, effectiveRange: nil) != nil else { return }
            let glyph = glyphIndexForCharacter(at: range.location)
            let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let style = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 16)
            let color = Self.calloutColor(type)
            var x = origin.x + line.minX + container.lineFragmentPadding + (style?.firstLineHeadIndent ?? 0)
            let midY = origin.y + used.midY
            let config = NSImage.SymbolConfiguration(pointSize: font.pointSize * 0.9, weight: .semibold).applying(.init(paletteColors: [color]))
            if let icon = NSImage(systemSymbolName: title.symbol, accessibilityDescription: title.name)?.withSymbolConfiguration(config) {
                icon.draw(in: NSRect(x: x, y: midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                x += icon.size.width + 6
            }
            let label = NSAttributedString(string: title.name, attributes: [
                .font: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), .foregroundColor: color,
            ])
            label.draw(at: NSPoint(x: x, y: midY - label.size().height / 2))
        }
    }

    private func drawQuoteBars(storage: NSTextStorage, container: NSTextContainer, chars: NSRange, origin: NSPoint) {
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        // Paragraphs in view, with their level and where they sit.
        struct Row { var level: Int; var top: CGFloat; var bottom: CGFloat; var fullBottom: CGFloat; var callout: String? = nil; var topGap: CGFloat = 0 }
        var rows: [Row] = []
        var location = text.paragraphRange(for: NSRange(location: min(chars.location, text.length - 1), length: 0)).location
        let end = min(NSMaxRange(chars), text.length)
        while location < end {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(paragraph) }
            guard let level = storage.attribute(.typtopQuoteLevel, at: location, effectiveRange: nil) as? Int, level > 0 else {
                rows.append(Row(level: 0, top: 0, bottom: 0, fullBottom: 0)); continue
            }
            let glyphs = glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            guard glyphs.length > 0 else { rows.append(Row(level: 0, top: 0, bottom: 0, fullBottom: 0)); continue }
            let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let lastGlyph = NSMaxRange(glyphs) - 1
            let last = lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            let used = lineFragmentUsedRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            // The room above the text inside the box (the line's own space above it, and the padding): the box gets as
            // much below the text.
            let firstUsed = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            rows.append(Row(level: level, top: first.minY, bottom: used.maxY, fullBottom: last.maxY,
                            callout: storage.attribute(.typtopCallout, at: location, effectiveRange: nil) as? String,
                            topGap: firstUsed.minY - first.minY + Self.quotePaddingY))
        }
        let maxLevel = rows.map(\.level).max() ?? 0
        guard maxLevel > 0 else { return }
        let width: CGFloat = 3
        // The quote's background: one tinted box over its lines (all levels), the bar along its left edge. A callout's
        // box and bar take its colour (see `calloutColor`).
        var boxes: [(first: Int, last: Int, rect: NSRect)] = []
        var start = 0
        while start < rows.count {
            guard rows[start].level > 0 else { start += 1; continue }
            var end = start
            while end + 1 < rows.count, rows[end + 1].level > 0 { end += 1 }
            let x = origin.x + container.lineFragmentPadding
            let gap = rows[start].topGap
            let rect = NSRect(x: x, y: origin.y + rows[start].top - Self.quotePaddingY,
                              width: container.size.width - 2 * container.lineFragmentPadding,
                              height: rows[end].bottom + gap - (rows[start].top - Self.quotePaddingY))
            let box = NSBezierPath(roundedRect: rect, xRadius: Self.quoteCornerRadius, yRadius: Self.quoteCornerRadius)
            Self.calloutBackground(rows[start].callout).setFill()
            box.fill()
            // The bar along the left edge: as tall as the box, with flat ends (cut to the box's rounded corners).
            NSGraphicsContext.saveGraphicsState()
            box.addClip()
            Self.calloutColor(rows[start].callout).setFill()
            NSRect(x: rect.minX, y: rect.minY, width: width, height: rect.height).fill()
            NSGraphicsContext.restoreGraphicsState()
            boxes.append((start, end, rect))
            start = end + 1
        }
        // Nested quotes: a bar for each deeper level, as tall as the lines it holds, flat ends.
        guard maxLevel > 1 else { return }
        for k in 2...maxLevel {
            var i = 0
            while i < rows.count {
                guard rows[i].level >= k else { i += 1; continue }
                var j = i
                while j + 1 < rows.count, rows[j + 1].level >= k { j += 1 }
                let gap = boxes.first { $0.first <= i && i <= $0.last }.map { rows[$0.first].topGap } ?? Self.quotePaddingY
                let top = rows[i].top - Self.quotePaddingY, bottom = max(rows[j].bottom + gap, top + 1)
                let x = origin.x + container.lineFragmentPadding + CGFloat(k - 1) * LiveMarkdownStyler.quoteIndent
                Palette.secondaryAccentNS.setFill()
                NSRect(x: x, y: origin.y + top, width: width, height: bottom - top).fill()
                i = j + 1
            }
        }
    }

    private func drawCodeBackgrounds(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let container = textContainers.first else { return }
        let selection = firstTextView?.selectedRange() ?? NSRange(location: 0, length: 0)

        // Code blocks: one rounded box around all the lines of code, with room above and below inside it.
        for block in codeBoxes() {
            let box = block.box.offsetBy(dx: origin.x, dy: origin.y)
            Palette.subtleBackgroundNS.setFill()
            NSBezierPath(roundedRect: box, xRadius: LiveMarkdownStyler.codeBlockCornerRadius, yRadius: LiveMarkdownStyler.codeBlockCornerRadius).fill()
            if let language = block.language, let labelRect = block.labelRect {
                Self.languageLabel(language).draw(at: NSPoint(x: labelRect.minX + origin.x, y: labelRect.minY + origin.y))
            }
            // A block that is entirely selected (Backspace below it selects it) gets an outline.
            if selection.length > 0, selection.location <= block.range.location, NSMaxRange(selection) >= NSMaxRange(block.range) {
                let outline = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: LiveMarkdownStyler.codeBlockCornerRadius - 1, yRadius: LiveMarkdownStyler.codeBlockCornerRadius - 1)
                outline.lineWidth = 2
                Palette.selectionBorderNS.setStroke()
                outline.stroke()
            }
        }
        Palette.subtleBackgroundNS.setFill()
        // (Worked out after the code boxes, which can lay text out, and kept within the text: reading attributes
        // past its end throws, which crashed the app here.)
        guard let chars = drawnCharacters(forGlyphRange: glyphsToShow) else { return }

        // Horizontal rules: a line from one edge of the page to the other, in sand.
        storage.enumerateAttribute(.typtopThematicBreak, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let used = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            // A rule that is selected (a click on it) is drawn in the accent colour and thicker, like a selected block.
            let selected = selection.length > 0 && selection.location <= range.location && NSMaxRange(selection) >= NSMaxRange(range)
            (selected ? Palette.selectionBorderNS : Palette.borderNS).setFill()
            // (On a whole point, so the 1 pt line is crisp, not smeared over two rows of pixels.)
            let height: CGFloat = selected ? 3 : 1
            NSRect(x: origin.x + line.minX, y: (origin.y + used.midY - height / 2).rounded(), width: line.width, height: height).fill()
        }

        drawQuoteBars(storage: storage, container: container, chars: chars, origin: origin)
        drawCalloutTitles(storage: storage, container: container, chars: chars, origin: origin)
        drawToggleLines(storage: storage, container: container, chars: chars, origin: origin)

        // Inline code: rounded, with a little padding above and below (the padding left and right is real
        // space in the text, see `LiveMarkdownStyler.inlineCodePaddingX`). (The fill is set here: the rules and quote bars
        // drawn above left theirs as the current one.)
        Palette.subtleBackgroundNS.setFill()
        storage.enumerateAttribute(.typtopInlineCodeBox, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let box = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0, dy: -LiveMarkdownStyler.inlineCodePaddingY)
                NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            }
        }
        // Highlights (`==text==`): a highlighter stroke, a little taller than the letters.
        Palette.highlightNS.setFill()
        storage.enumerateAttribute(.typtopHighlight, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                guard rect.width > 0.5 else { return } // (only collapsed syntax on this line)
                let box = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: -1)
                NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            }
        }
        // Keys (`<kbd>`): the same box, outlined. (Inset half a point so the 1 pt line falls on whole pixels' worth.)
        Palette.fade(Palette.secondaryAccentNS, 0.6).setStroke()
        storage.enumerateAttribute(.typtopKeyboardBox, in: chars) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let box = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0.5, dy: -LiveMarkdownStyler.inlineCodePaddingY + 0.5)
                let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
                path.lineWidth = 1
                // A subtle shadow: the outline once more, a point lower, faint black, drawn first.
                let shadow = NSBezierPath(roundedRect: box.offsetBy(dx: 0, dy: 1), xRadius: 3, yRadius: 3)
                shadow.lineWidth = 1
                NSColor.black.withAlphaComponent(0.12).setStroke()
                shadow.stroke()
                Palette.fade(Palette.secondaryAccentNS, 0.6).setStroke()
                path.stroke()
            }
        }
    }

    private func drawGlyphsPiece(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first,
              let chars = drawnCharacters(forGlyphRange: glyphsToShow) else { return }
        // Bullet points: a dot centred in the same 18pt cell a checkbox uses.
        storage.enumerateAttribute(.typtopBullet, in: chars) { value, range, _ in
            guard value != nil, let cell = markerCell(for: range, origin: origin, in: container, storage: storage) else { return }
            let d = (cell.width * 0.3).rounded()
            Palette.primaryAccentNS.setFill()
            NSBezierPath(ovalIn: NSRect(x: cell.midX - d / 2, y: cell.midY - d / 2, width: d, height: d)).fill()
        }
        storage.enumerateAttribute(.typtopCheckbox, in: chars) { value, range, _ in
            guard let checked = value as? Bool else { return }
            guard let box = markerCell(for: range, origin: origin, in: container, storage: storage) else { return }
            let hovered = (firstTextView as? LiveTextView)?.hoveredCheckboxRect.map { $0.intersects(box) } ?? false
            Self.drawCheckbox(in: box, checked: checked, hovered: hovered)
        }
    }

    /// The square cell (`markerSide`) a list symbol is drawn in: at the marker's left edge, vertically
    /// centred on the middle of the lowercase letters of the text that follows it.
    private func markerCell(for range: NSRange, origin: NSPoint, in container: NSTextContainer, storage: NSTextStorage) -> NSRect? {
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        let bounds = boundingRect(forGlyphRange: glyphs, in: container)
        let side = LiveMarkdownStyler.markerSide
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let textFont = storage.attribute(.font, at: min(NSMaxRange(range), storage.length - 1), effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 16)
        let centreAboveBaseline = (textFont.xHeight + textFont.capHeight) / 4
        let baseline = line.minY + location(forGlyphAt: glyphs.location).y
        return NSRect(x: origin.x + bounds.minX, y: origin.y + baseline - centreAboveBaseline - side / 2, width: side, height: side)
    }

    private static func drawCheckbox(in rect: NSRect, checked: Bool, hovered: Bool) {
        let body = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: rect.width * 0.25, yRadius: rect.width * 0.25)
        if checked {
            (hovered ? Palette.hoverStrongNS : Palette.primaryAccentNS).setFill()
            body.fill()
            let tick = NSBezierPath()
            // The text view is flipped: y grows downward.
            tick.move(to: NSPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.50))
            tick.line(to: NSPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.70))
            tick.line(to: NSPoint(x: rect.minX + rect.width * 0.75, y: rect.minY + rect.height * 0.30))
            tick.lineWidth = max(1.5, rect.width * 0.12)
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            Palette.onAccentNS.setStroke()
            tick.stroke()
        } else {
            Palette.canvasNS.setFill()
            body.fill()
            body.lineWidth = 1
            // (Stronger than the palette's default-border at 50%, which left it barely visible on the page.)
            (hovered ? Palette.selectionBorderNS : Palette.fade(Palette.secondaryAccentNS, 0.6)).setStroke()
            body.stroke()
        }
    }
}

/// Paints small "H2" pills in the left margin, next to a heading while the cursor is on it or the pointer is
/// over it. It sits over the text view, never takes clicks, and has the same coordinates as the text view.
final class HeadingLabelOverlay: NSView {
    private weak var textView: LiveTextView?

    init(textView: LiveTextView) {
        self.textView = textView
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView else { return }
        for pill in textView.visibleHeadingPills(in: dirtyRect) {
            let highlighted = pill.labelCharacter == textView.hoveredPillCharacter && textView.isPointerOverPill
            (highlighted ? Palette.raisedNS : Palette.subtleBackgroundNS).setFill()
            NSBezierPath(roundedRect: pill.rect, xRadius: 4, yRadius: 4).fill()
            if highlighted { // (white on white: an outline keeps its shape)
                Palette.borderNS.setStroke()
                NSBezierPath(roundedRect: pill.rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
            }
            let label = NSAttributedString(string: "H\(pill.level)", attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: highlighted ? Palette.rareAccentNS : Palette.secondaryNS,
            ])
            let size = label.size()
            label.draw(at: NSPoint(x: pill.rect.minX + (pill.rect.width - size.width) / 2, y: pill.rect.minY + (pill.rect.height - size.height) / 2))
        }
        // The edit icon next to the link the pointer is over.
        if let span = textView.hoveredLinkSpan, let hit = textView.linkHits?().first(where: { $0.span == span }), let rect = hit.iconRect, rect.intersects(dirtyRect),
           textView.linkIconOpacity > 0 {
            NSGraphicsContext.current?.cgContext.setAlpha(textView.linkIconOpacity)
            defer { NSGraphicsContext.current?.cgContext.setAlpha(1) }
            let lit = textView.isPointerOverLinkIcon
            (lit ? Palette.hoverSubtleNS : Palette.subtleBackgroundNS).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [lit ? Palette.rareAccentNS : Palette.primaryNS]))
            if let image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit link")?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        // Where a dragged code block will land: a line under the block it is over.
        if let line = textView.dropIndicatorRect(), line.intersects(dirtyRect) {
            Palette.selectionBorderNS.setFill()
            NSBezierPath(roundedRect: line, xRadius: 1.5, yRadius: 1.5).fill()
        }
        // The copy button of the code block the pointer is over (or that was just copied).
        for block in textView.codeBlockGeometries() where block.range.location == textView.hoveredCodeBlock || block.range.location == textView.copiedCodeBlock {
            let rect = textView.copyButtonRect(for: block)
            guard rect.intersects(dirtyRect) else { continue }
            let copied = block.range.location == textView.copiedCodeBlock
            // A white circle (nearly opaque: code scrolled under it stays out of the way), tinted under the pointer;
            // just the tick once copied.
            let lit = block.range.location == textView.hoveredCodeBlock && textView.isPointerOverCopyButton
            if !copied {
                Palette.fade(Palette.raisedNS, 0.92).setFill()
                NSBezierPath(ovalIn: rect).fill()
                if lit {
                    Palette.hoverSubtleNS.setFill()
                    NSBezierPath(ovalIn: rect).fill()
                }
            }
            let tint = copied ? Palette.primaryAccentNS : Palette.secondaryNS
            let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium).applying(.init(paletteColors: [tint]))
            if let image = NSImage(systemSymbolName: copied ? "checkmark" : "square.on.square", accessibilityDescription: copied ? "Copied" : "Copy code")?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
    }
}

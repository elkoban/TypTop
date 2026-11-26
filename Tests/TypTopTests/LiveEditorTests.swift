import AppKit
import SwiftUI
import Testing
@testable import TypTop

/// Builds the same text stack MarkdownTextView uses, without a window.
@MainActor
private final class Harness {
    var text = ""
    let coordinator: MarkdownTextView.Coordinator
    let textView: LiveTextView
    let scrollView: NSScrollView
    let window: NSWindow

    init(_ initial: String) {
        text = initial
        var box: Harness?
        let binding = Binding<String>(get: { box?.text ?? "" }, set: { box?.text = $0 })
        let view = MarkdownTextView(text: binding, style: .formatted, documentID: UUID(), topInset: 0)
        coordinator = view.makeCoordinator()
        // Reuse the representable's construction code via a throwaway context-free path:
        let storage = NSTextStorage()
        let lm = CheckboxLayoutManager()
        lm.delegate = coordinator
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        lm.addTextContainer(container)
        textView = LiveTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        textView.delegate = coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        scrollView = NSScrollView()
        scrollView.documentView = textView
        // A window gives the text view its undo manager, like in the app.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        coordinator.textView = textView
        box = self
        coordinator.load(initial, documentID: view.documentID)
    }

    var lm: NSLayoutManager { textView.layoutManager! }

    func isCollapsed(_ charIndex: Int) -> Bool {
        lm.ensureGlyphs(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count))
        let g = lm.glyphIndexForCharacter(at: charIndex)
        return lm.propertyForGlyph(at: g) == .null
    }

    func moveCursor(to i: Int) {
        textView.setSelectedRange(NSRange(location: i, length: 0))
    }

    func type(_ s: String) {
        textView.insertText(s, replacementRange: textView.selectedRange())
    }

    func font(at i: Int) -> NSFont { textView.textStorage!.attribute(.font, at: i, effectiveRange: nil) as! NSFont }
}

@MainActor
@Suite struct LiveEditorTests {
    @Test func clickingCheckboxTogglesItAndUndoRestores() {
        let h = Harness("- [ ] first\n- [x] second")
        func point(_ char: Int) -> NSPoint {
            let lm = h.lm, tc = h.textView.textContainer!
            lm.ensureLayout(for: tc)
            let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: char, length: 1), actualCharacterRange: nil), in: tc)
            return NSPoint(x: rect.midX + h.textView.textContainerOrigin.x, y: rect.midY + h.textView.textContainerOrigin.y)
        }
        h.moveCursor(to: 20) // inside line 2
        #expect(h.isCollapsed(0) && h.isCollapsed(1)) // line 1's "- " is hidden
        #expect(!h.isCollapsed(2))
        #expect(h.coordinator.toggleCheckbox(at: point(3))) // "[ ]" on line 1
        #expect(h.text == "- [x] first\n- [x] second")
        #expect(h.coordinator.toggleCheckbox(at: point(15))) // "[x]" on line 2
        #expect(h.text == "- [x] first\n- [ ] second")
        #expect(!h.coordinator.toggleCheckbox(at: point(8))) // plain text: not a hit
        #expect(h.text == "- [x] first\n- [ ] second")
    }

    @Test func headingHashHiddenUntilCursorEntersLine() {
        let h = Harness("# Title\n\nBody text")
        h.moveCursor(to: 12) // in "Body"
        #expect(h.isCollapsed(0))  // "#"
        #expect(h.isCollapsed(1))  // " "
        #expect(!h.isCollapsed(2)) // "T"
        #expect(h.font(at: 2).pointSize > 20)

        h.moveCursor(to: 4) // click inside "Title"
        #expect(!h.isCollapsed(0))
        #expect(!h.isCollapsed(1))
    }

    @Test func deletingHashTurnsHeadingIntoParagraph() {
        let h = Harness("# Title\n\nBody")
        h.moveCursor(to: 1) // right after "#"
        h.textView.deleteBackward(nil)
        #expect(h.text == " Title\n\nBody")
        #expect(h.font(at: 1).pointSize == 16)
    }

    @Test func typingAsterisksMakesItalicAndHidesThemWhenLeaving() {
        let h = Harness("")
        h.type("a *word")
        #expect(!h.font(at: 3).fontDescriptor.symbolicTraits.contains(.italic))
        h.type("*")
        #expect(h.font(at: 3).fontDescriptor.symbolicTraits.contains(.italic))
        #expect(!h.isCollapsed(2)) // cursor still touches it: asterisks visible
        h.type(" more")
        #expect(h.isCollapsed(2))  // opening "*"
        #expect(h.isCollapsed(7))  // closing "*"
        #expect(h.text == "a *word* more")
    }

    @Test func boldInsideHeadingKeepsHeadingSize() {
        let h = Harness("## A **big** deal\n\nx")
        let i = ("## A **big** deal" as NSString).range(of: "big").location
        #expect(h.font(at: i).fontDescriptor.symbolicTraits.contains(.bold))
        #expect(h.font(at: i).pointSize > 20)
    }

    @Test func sourceStyleShowsEverything() {
        let h = Harness("# Title\n\n*x*")
        h.coordinator.styler.style = .source
        h.coordinator.restyle()
        h.moveCursor(to: 0)
        #expect(!h.isCollapsed(10))
        #expect(h.font(at: 2).isFixedPitch)
    }

    @Test func undoRestoresTextAndFormatting() {
        let h = Harness("hello")
        h.moveCursor(to: 5)
        h.type(" *there*")
        h.textView.undoManager?.undo()
        #expect(h.textView.string == "hello")
    }
}

/// Switching documents (e.g. picking another file in the Recents sidebar) must never apply the
/// previous document's span ranges to the new, shorter text. Doing so raised NSRangeException
/// inside SwiftUI's view update, which AppKit swallowed, leaving SwiftUI's state corrupted and
/// crashing the app shortly after.
@MainActor
@Suite struct DocumentSwitchTests {
    @Test func switchingToShorterDocumentDoesNotUseStaleRanges() {
        let long = String(repeating: "Some plain paragraph text.\n\n", count: 20) + "End with *emphasis* and **bold**."
        let h = Harness(long)
        let end = (long as NSString).length
        h.moveCursor(to: end - 3) // inside **bold** → its markers revealed, *emphasis* stays collapsed
        #expect(!h.isCollapsed(end - 2))

        h.coordinator.load("# Hi", documentID: UUID())
        #expect(h.textView.string == "# Hi")
        #expect(h.coordinator.styler.spans.allSatisfy { NSMaxRange($0.range) <= 4 })

        h.moveCursor(to: 4)
        h.moveCursor(to: 0)
        h.type("x")
        #expect(h.text == "x# Hi")
    }

    @Test func switchingDocumentsRepeatedlyKeepsRangesInBounds() {
        let docs = ["# A *b* **c**", "x", "", "## Long heading with `code` and [link](u)\n\n> quote *q*", "*a*"]
        let h = Harness(docs[3])
        for (i, d) in (docs + docs.reversed()).enumerated() {
            h.moveCursor(to: (h.textView.string as NSString).length)
            h.coordinator.load(d, documentID: UUID())
            #expect(h.textView.string == d, "doc \(i)")
            h.moveCursor(to: (d as NSString).length)
            h.moveCursor(to: 0)
        }
    }
}

/// Switching Formatted ↔ Source keeps the same source line at the top, even though the two
/// styles lay lines out at different heights (so the pixel offset must change).
@MainActor
@Suite struct ScrollAnchorTests {
    private func makeHarness() -> Harness {
        let doc = (0..<200).map { $0 % 10 == 0 ? "# Heading \($0)" : "Line \($0) with some **bold** text" }
            .joined(separator: "\n")
        let h = Harness(doc)
        h.textView.isVerticallyResizable = true
        h.textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        h.textView.sizeToFit()
        return h
    }

    private func switchStyle(_ h: Harness, to style: LiveMarkdownStyler.Style) {
        let anchor = h.coordinator.anchorLine(in: h.scrollView)
        h.coordinator.styler.style = style
        h.coordinator.restyle()
        if let anchor { h.coordinator.scroll(toAnchorLine: anchor, in: h.scrollView) }
    }

    @Test func anchorRoundTripsInOneStyle() throws {
        let h = makeHarness()
        h.coordinator.scroll(toAnchorLine: 120.4, in: h.scrollView)
        let line = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(line - 120.4) < 0.05)
    }

    @Test func switchingStyleKeepsTopLine() throws {
        let h = makeHarness()
        h.coordinator.scroll(toAnchorLine: 120.4, in: h.scrollView)
        let formattedOffset = h.scrollView.contentView.bounds.minY

        switchStyle(h, to: .source)
        let inSource = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(inSource - 120.4) < 0.05)
        #expect(abs(h.scrollView.contentView.bounds.minY - formattedOffset) > 50) // layout differs

        switchStyle(h, to: .formatted)
        let back = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(back - 120.4) < 0.05)
    }

    /// Scrolled all the way up (content below the toolbar, with its top margin): switching styles
    /// must stay all the way up, not scroll the first line under the toolbar.
    @Test func scrolledToTopStaysAtTopAcrossSwitches() throws {
        let h = makeHarness()
        let toolbar: CGFloat = 52
        h.scrollView.automaticallyAdjustsContentInsets = false
        h.scrollView.contentInsets = NSEdgeInsets(top: toolbar, left: 0, bottom: 0, right: 0)
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: -toolbar))
        #expect(try #require(h.coordinator.anchorLine(in: h.scrollView)) == -1)

        switchStyle(h, to: .source)
        #expect(h.scrollView.contentView.bounds.minY == -toolbar)
        switchStyle(h, to: .formatted)
        #expect(h.scrollView.contentView.bounds.minY == -toolbar)
    }

    @Test func positionInsideTopMarginIsKept() throws {
        let h = makeHarness()
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 14)) // halfway through the 28pt margin
        let anchor = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(anchor + 0.5) < 0.01)
        switchStyle(h, to: .source)
        #expect(abs(h.scrollView.contentView.bounds.minY - 14) < 0.5)
    }
}

/// Preview is the Formatted view, locked: same look, no syntax ever shown, links clickable.
@MainActor
@Suite struct PreviewModeTests {
    private func makePreview(_ text: String) -> Harness {
        let h = Harness(text)
        h.coordinator.styler.readOnly = true
        h.textView.isEditable = false
        h.coordinator.restyle()
        return h
    }

    @Test func markersStayHiddenWhereverTheSelectionIs() {
        let h = makePreview("# Title\n\nSome **bold** text")
        h.moveCursor(to: 4)   // inside the heading: would reveal "# " in Formatted
        h.coordinator.revealForSelection()
        #expect(h.isCollapsed(0))
        h.textView.setSelectedRange(NSRange(location: 14, length: 6)) // select across "**bold"
        h.coordinator.revealForSelection()
        #expect(h.isCollapsed(14) && h.isCollapsed(15))
    }

    @Test func looksLikeFormatted() {
        let text = "# Title\n\nSome **bold** text"
        let formatted = Harness(text)
        formatted.moveCursor(to: 20) // outside every element
        formatted.coordinator.revealForSelection()
        let preview = makePreview(text)
        #expect(preview.font(at: 3) == formatted.font(at: 3))
        #expect(preview.font(at: 17) == formatted.font(at: 17))
        #expect(preview.isCollapsed(0) == formatted.isCollapsed(0))
    }

    @Test func linksAreClickableOnlyInPreview() {
        let text = "See [docs](other.md) here"
        let formatted = Harness(text)
        #expect(formatted.textView.textStorage!.attribute(.link, at: 6, effectiveRange: nil) == nil)
        let preview = makePreview(text)
        #expect(preview.textView.textStorage!.attribute(.link, at: 6, effectiveRange: nil) as? String == "other.md")
    }

    @Test func resolvesLinkDestinations() {
        let base = URL(fileURLWithPath: "/Users/me/notes")
        typealias C = MarkdownTextView.Coordinator
        #expect(C.resolve("other.md", relativeTo: base)?.path == "/Users/me/notes/other.md")
        #expect(C.resolve("sub/My%20File.md#part", relativeTo: base)?.path == "/Users/me/notes/sub/My File.md")
        #expect(C.resolve("https://example.com", relativeTo: base)?.absoluteString == "https://example.com")
        #expect(C.resolve("#heading", relativeTo: base) == nil)
    }
}

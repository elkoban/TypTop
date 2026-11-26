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
        let lm = NSLayoutManager()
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

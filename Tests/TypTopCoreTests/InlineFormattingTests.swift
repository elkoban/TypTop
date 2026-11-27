import Foundation
import Testing
@testable import TypTopCore

@Suite struct InlineFormattingTests {
    /// Toggles `format` on the first occurrence of `selected` in `text` (or the `occurrence`th) and returns the new text
    /// and what is selected afterwards.
    private func toggle(_ format: InlineFormat, _ text: String, _ selected: String, occurrence: Int = 1) -> (String, String)? {
        let ns = text as NSString
        var range = NSRange(location: 0, length: 0)
        var from = 0
        for _ in 0..<occurrence {
            range = ns.range(of: selected, range: NSRange(location: from, length: ns.length - from))
            from = NSMaxRange(range)
        }
        guard let edit = InlineFormatting.toggle(format, in: text, selection: range) else { return nil }
        let result = ns.replacingCharacters(in: edit.range, with: edit.replacement)
        return (result, (result as NSString).substring(with: edit.selection))
    }

    private func state(_ text: String, _ selected: String) -> Set<InlineFormat>? {
        InlineFormatting.state(in: text, selection: (text as NSString).range(of: selected))?.active
    }

    @Test func addsFormatting() {
        #expect(toggle(.bold, "Make this bold.", "this")?.0 == "Make **this** bold.")
        #expect(toggle(.italic, "Make this tilted.", "this")?.0 == "Make *this* tilted.")
        #expect(toggle(.strikethrough, "Cross this out.", "this")?.0 == "Cross ~~this~~ out.")
        #expect(toggle(.code, "Call run now.", "run")?.0 == "Call `run` now.")
        #expect(toggle(.bold, "Make this bold.", "this")?.1 == "this") // the same text stays selected
    }

    @Test func spacesAtTheEdgesStayOutside() {
        #expect(toggle(.bold, "one two three", " two ")?.0 == "one **two** three")
    }

    @Test func showsWhatTheWholeSelectionHas() {
        #expect(state("**all bold** here", "all bold") == [.bold])
        #expect(state("**half** not", "half** not") == [])          // only part of it: off
        #expect(state("***both***", "both") == [.bold, .italic])
        #expect(state("**bold `code`**", "bold `code`") == [.bold])
        #expect(state("plain", "plain") == [])
    }

    @Test func removesFormattingFromAllOfIt() {
        #expect(toggle(.bold, "Some **bold** text", "bold")?.0 == "Some bold text")
        #expect(toggle(.italic, "***both***", "both")?.0 == "**both**")
    }

    @Test func removingFromPartSplitsTheElement() {
        #expect(toggle(.bold, "**This is bold**", "is", occurrence: 2)?.0 == "**This** is **bold**")
        #expect(toggle(.bold, "**bold** end", "bo")?.0 == "bo**ld** end")
    }

    @Test func aMixedSelectionGetsTheFormatEverywhere() {
        #expect(toggle(.bold, "a **b** c", "a **b** c")?.0 == "**a b c**")
        #expect(toggle(.bold, "**a**b", "b")?.0 == "**ab**") // touching: one element, not `****`
        #expect(toggle(.italic, "**bold** and more", "bold** and")?.0 == "***bold** and* more")
    }

    @Test func lineSyntaxIsNeverFormatted() {
        #expect(toggle(.bold, "- one\n- two", "- one\n- two")?.0 == "- **one**\n- **two**")
        #expect(toggle(.bold, "# Title", "# Title")?.0 == "# **Title**")
    }

    @Test func codeIsInnermostAndCanHoldBackticks() {
        #expect(toggle(.bold, "use `x` here", "`x`")?.0 == "use **`x`** here")
        #expect(toggle(.code, "a `b` c", "a `b` c")?.0 == "`a b c`")
        #expect(toggle(.code, "say a`b", "a`b")?.0 == "say ``a`b``")
    }

    @Test func blocksWithoutInlineFormattingAreLeftAlone() {
        #expect(InlineFormatting.state(in: "```\ncode\n```", selection: NSRange(location: 4, length: 4)) == nil)
        #expect(InlineFormatting.state(in: "text", selection: NSRange(location: 1, length: 0)) == nil)
    }

    @Test func links() throws {
        let text = "see the docs now"
        let docs = (text as NSString).range(of: "docs")
        let add = try #require(InlineFormatting.toggleLink(in: text, selection: docs))
        let linked = (text as NSString).replacingCharacters(in: add.range, with: add.replacement)
        #expect(linked == "see the [docs]() now")
        #expect(add.selection == NSRange(location: (linked as NSString).range(of: "()").location + 1, length: 0))
        let withURL = "see the [docs](https://x.y) now"
        #expect(InlineFormatting.state(in: withURL, selection: (withURL as NSString).range(of: "docs"))?.isLink == true)
        let remove = try #require(InlineFormatting.toggleLink(in: withURL, selection: (withURL as NSString).range(of: "docs")))
        let unlinked = (withURL as NSString).replacingCharacters(in: remove.range, with: remove.replacement)
        #expect(unlinked == "see the docs now")
        #expect((unlinked as NSString).substring(with: remove.selection) == "docs")
    }
}

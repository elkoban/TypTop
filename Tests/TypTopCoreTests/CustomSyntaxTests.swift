import Foundation
import Testing
@testable import TypTopCore

/// TypTop's own syntax: `==highlight==` and `~underline~`, read only while it's on (`MarkdownSpanParser.customSyntax`).
@Suite(.serialized) struct CustomSyntaxTests {
    private func kinds(_ text: String, custom: Bool) -> [String] {
        let saved = MarkdownSpanParser.customSyntax
        MarkdownSpanParser.customSyntax = custom
        defer { MarkdownSpanParser.customSyntax = saved }
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).compactMap { span in
            switch span.kind {
            case .highlight: "highlight \(ns.substring(with: span.range))"
            case .underline: "underline \(ns.substring(with: span.range))"
            case .strikethrough: "strike \(ns.substring(with: span.range))"
            default: nil
            }
        }
    }

    @Test func readsHighlightAndUnderlineWhenOn() {
        #expect(kinds("a ==marked== b ~under~ c ~~gone~~ d", custom: true)
                == ["highlight ==marked==", "underline ~under~", "strike ~~gone~~"])
        #expect(kinds("==a==", custom: true) == ["highlight ==a=="])
    }

    @Test func standardMarkdownWhenOff() {
        // GitHub reads one tilde as strikethrough too; `==` is plain text.
        #expect(kinds("a ==marked== b ~under~ c ~~gone~~ d", custom: false) == ["strike ~under~", "strike ~~gone~~"])
    }

    @Test func notAHighlight() {
        #expect(kinds("a == b == c", custom: true).isEmpty)     // spaces right inside
        #expect(kinds("Title\n=====", custom: true).isEmpty)    // a heading's underline
        #expect(kinds("`==code==`", custom: true).isEmpty)      // in code
        #expect(kinds("```\n==code==\n```", custom: true).isEmpty)
        #expect(kinds("==one\nline==", custom: true).isEmpty)   // over a line break
        #expect(kinds("a ===x=== b", custom: true).isEmpty)
    }

    @Test func theFormattingBarAddsAndRemovesThem() throws {
        let saved = MarkdownSpanParser.customSyntax
        MarkdownSpanParser.customSyntax = true
        defer { MarkdownSpanParser.customSyntax = saved }
        func apply(_ edit: InlineFormatting.Edit?, to text: String) throws -> String {
            let e = try #require(edit)
            return (text as NSString).replacingCharacters(in: e.range, with: e.replacement)
        }
        let text = "Some important words here"
        let word = (text as NSString).range(of: "important")
        let highlighted = try apply(InlineFormatting.toggle(.highlight, in: text, selection: word), to: text)
        #expect(highlighted == "Some ==important== words here")
        let underlined = try apply(InlineFormatting.toggle(.underline, in: text, selection: word), to: text)
        #expect(underlined == "Some ~important~ words here")
        // On: the state says so, and toggling again takes it away.
        let inside = (highlighted as NSString).range(of: "important")
        #expect(InlineFormatting.state(in: highlighted, selection: inside)?.active.contains(.highlight) == true)
        #expect(try apply(InlineFormatting.toggle(.highlight, in: highlighted, selection: inside), to: highlighted) == text)
        // Bold and highlighted together.
        let both = try apply(InlineFormatting.toggle(.bold, in: highlighted, selection: inside), to: highlighted)
        let again = (both as NSString).range(of: "important")
        #expect(InlineFormatting.state(in: both, selection: again)?.active == [.bold, .highlight])
    }
}

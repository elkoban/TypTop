import Foundation
import Testing
@testable import TypTopCore

/// TypTop's own syntax: `==highlight==`, `~subscript~` and `^superscript^`, read only while it's on
/// (`MarkdownSpanParser.customSyntax`). Underline is HTML (`<ins>`, `<u>`): always read.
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
            case .subscript: "sub \(ns.substring(with: span.range))"
            case .superscript: "sup \(ns.substring(with: span.range))"
            case .strikethrough: "strike \(ns.substring(with: span.range))"
            default: nil
            }
        }
    }

    @Test func readsHighlightSubscriptAndSuperscriptWhenOn() {
        #expect(kinds("a ==marked== b H~2~O c ~~gone~~ x^2^ d", custom: true)
                == ["highlight ==marked==", "sub ~2~", "strike ~~gone~~", "sup ^2^"])
        #expect(kinds("==a==", custom: true) == ["highlight ==a=="])
        #expect(kinds("2^10 and 3^5", custom: true).isEmpty)      // no spaces inside a superscript
        #expect(kinds("`x^2^`", custom: true).isEmpty)            // in code
    }

    @Test func underlineIsHTMLAndAlwaysRead() {
        #expect(kinds("a <ins>under</ins> b <u>line</u>", custom: false) == ["underline <ins>under</ins>", "underline <u>line</u>"])
        let spans = MarkdownSpanParser.spans(in: "<ins>x</ins>")
        #expect(spans.first { $0.kind == .underline }?.markers == [NSRange(location: 0, length: 5), NSRange(location: 6, length: 6)])
    }

    @Test func standardMarkdownWhenOff() {
        // GitHub reads one tilde as strikethrough too; `==` is plain text.
        #expect(kinds("a ==marked== b ~under~ c ~~gone~~ x^2^ d", custom: false) == ["strike ~under~", "strike ~~gone~~"])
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
        #expect(underlined == "Some <ins>important</ins> words here")
        let under = (underlined as NSString).range(of: "important")
        #expect(InlineFormatting.state(in: underlined, selection: under)?.active == [.underline])
        #expect(try apply(InlineFormatting.toggle(.underline, in: underlined, selection: under), to: underlined) == text)
        // On: the state says so, and toggling again takes it away.
        let inside = (highlighted as NSString).range(of: "important")
        #expect(InlineFormatting.state(in: highlighted, selection: inside)?.active.contains(.highlight) == true)
        #expect(try apply(InlineFormatting.toggle(.highlight, in: highlighted, selection: inside), to: highlighted) == text)
        // Bold and highlighted together.
        let both = try apply(InlineFormatting.toggle(.bold, in: highlighted, selection: inside), to: highlighted)
        let again = (both as NSString).range(of: "important")
        #expect(InlineFormatting.state(in: both, selection: again)?.active == [.bold, .highlight])
    }

    @Test func subscriptAndSuperscriptArePandocWhenOnAndHTMLWhenOff() throws {
        let saved = MarkdownSpanParser.customSyntax
        defer { MarkdownSpanParser.customSyntax = saved }
        func toggled(_ format: InlineFormat, _ text: String, _ part: String) throws -> String {
            let e = try #require(InlineFormatting.toggle(format, in: text, selection: (text as NSString).range(of: part)))
            return (text as NSString).replacingCharacters(in: e.range, with: e.replacement)
        }
        MarkdownSpanParser.customSyntax = true
        #expect(try toggled(.subscript, "H2O", "2") == "H~2~O")
        #expect(try toggled(.superscript, "x2", "2") == "x^2^")
        #expect(try toggled(.superscript, "x to the n th", "n th") == "x to the <sup>n th</sup>") // `^n th^` isn't one
        #expect(try toggled(.subscript, "H~2~O", "2") == "H2O")
        MarkdownSpanParser.customSyntax = false
        #expect(try toggled(.subscript, "H2O", "2") == "H<sub>2</sub>O")
        #expect(try toggled(.superscript, "x2", "2") == "x<sup>2</sup>")
        #expect(try toggled(.superscript, "x<sup>2</sup>", "2") == "x2")
    }
}

/// GitHub's callouts: `> [!NOTE]` (and TIP, IMPORTANT, WARNING, CAUTION) alone on a quote's first line.
@Suite struct CalloutTests {
    private func callouts(_ text: String) -> [String] {
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).compactMap { span in
            if case .callout(let type) = span.kind { return "\(type) \(ns.substring(with: span.range))" }
            return nil
        }
    }

    @Test func readsTheFiveTypes() {
        #expect(callouts("> [!NOTE]\n> Useful.") == ["note [!NOTE]"])
        #expect(callouts("> [!tip]\n> Hint.") == ["tip [!tip]"])
        #expect(callouts("Intro\n\n> [!WARNING]\n> Careful.\n\n> [!CAUTION]\n> Danger.") == ["warning [!WARNING]", "caution [!CAUTION]"])
        #expect(callouts("> [!IMPORTANT]  \n> Read this.") == ["important [!IMPORTANT]"]) // (spaces after the tag)
        #expect(callouts(">[!NOTE]\n>No spaces.") == ["note [!NOTE]"])
    }

    @Test func notACallout() {
        #expect(callouts("> [!NOTE] with text after").isEmpty)  // not alone on its line
        #expect(callouts("> Text\n> [!NOTE]").isEmpty)          // not the first line
        #expect(callouts("> [!SOMETHING]\n> x").isEmpty)        // not a type GitHub has
        #expect(callouts("[!NOTE]\nplain").isEmpty)             // not in a quote
        #expect(callouts("```\n> [!NOTE]\n```").isEmpty)        // in code
    }
}

/// `<sub>…</sub>` and `<sup>…</sup>`, read like `<kbd>`: on one line, not in code.
@Suite struct SubSuperscriptTests {
    private func found(_ text: String) -> [String] {
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).compactMap { span in
            switch span.kind {
            case .subscript: "sub \(ns.substring(with: span.range))"
            case .superscript: "sup \(ns.substring(with: span.range))"
            case .keyboard: "kbd \(ns.substring(with: span.range))"
            default: nil
            }
        }
    }

    @Test func readsBothTags() {
        #expect(found("H<sub>2</sub>O and E = mc<SUP>2</SUP>, press <kbd>⌘K</kbd>")
                == ["sub <sub>2</sub>", "sup <SUP>2</SUP>", "kbd <kbd>⌘K</kbd>"])
        let span = MarkdownSpanParser.spans(in: "x<sup>10</sup>").first { $0.kind == .superscript }
        #expect(span?.markers == [NSRange(location: 1, length: 5), NSRange(location: 8, length: 6)])
    }

    @Test func notWhenItShouldNot() {
        #expect(found("`H<sub>2</sub>O`").isEmpty)            // in code
        #expect(found("a<sub>2</sup>").isEmpty)                // tags that don't match
        #expect(found("a<sub></sub>").isEmpty)                 // nothing between them
        #expect(found("a<sub>2\n</sub>").isEmpty)              // over a line break
    }
}

/// Paragraphs (lines that belong together) and hard line breaks written with a backslash.
@Suite struct ParagraphAndHardBreakTests {
    private func kinds(_ text: String) -> [String] {
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).compactMap { span in
            switch span.kind {
            case .paragraph: "paragraph \(ns.substring(with: span.range).debugDescription)"
            case .hardBreak: "break at \(span.range.location)"
            default: nil
            }
        }
    }

    @Test func paragraphsAndBreaks() {
        #expect(kinds("one\ntwo\n\nthree") == ["paragraph \"one\\ntwo\"", "paragraph \"three\""])
        #expect(kinds("one\\\ntwo") == ["paragraph \"one\\\\\\ntwo\"", "break at 3"])
        #expect(kinds("one  \ntwo").first == "paragraph \"one  \\ntwo\"") // two spaces: nothing to hide
        #expect(!kinds("ends here\\").contains { $0.hasPrefix("break") })  // the last line breaks nothing
        #expect(!kinds("two\\\\\nslashes").contains { $0.hasPrefix("break") }) // `\\` is a backslash
        #expect(kinds("| a | b |\n|---|---|\n| 1 | 2 |").isEmpty)         // a table is no paragraph
    }
}

/// Footnotes, as GitHub reads them: `[^label]` with a note `[^label]: …` somewhere in the document.
@Suite struct FootnoteTests {
    private func found(_ text: String) -> [String] {
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).compactMap { span in
            switch span.kind {
            case .footnoteReference(let l): "ref \(l) " + ns.substring(with: span.range)
            case .footnoteDefinition(let l): "note \(l) " + ns.substring(with: span.range)
            case .link: "link " + ns.substring(with: span.range)
            default: nil
            }
        }
    }

    @Test func readsReferencesAndNotes() {
        #expect(found("A note[^1] here.\n\n[^1]: The note itself.") == ["ref 1 [^1]", "note 1 [^1]: "])
        // A one-word note would otherwise be a link definition, and the reference a link.
        #expect(found("One[^a].\n\n[^a]: word") == ["ref a [^a]", "note a [^a]: "])
        #expect(found("See[^x] and [^y].\n\n[^x]: First\n[^y]: Second.") == ["ref x [^x]", "ref y [^y]", "note x [^x]: ", "note y [^y]: "])
    }

    @Test func notWithoutANoteOrInCode() {
        #expect(found("No note[^1] here.").isEmpty)
        #expect(found("`a[^1]`\n\n```\n[^1]: no\n```").isEmpty)
        #expect(found("Escaped \\[^1] here.\n\n[^1]: note").filter { $0.hasPrefix("ref") }.isEmpty)
    }
}

@Suite struct MoveFootnotesTests {
    @Test func notesGoToTheEndInTheOrderTheyAreMentioned() {
        let text = "Intro[^b] and[^a].\n\n[^a]: Note A.\n\nMiddle text.\n\n[^b]: Note B,\non two lines.\n\nEnd.\n"
        #expect(Footnotes.movedToEnd(in: text) == "Intro[^b] and[^a].\n\nMiddle text.\n\nEnd.\n\n[^b]: Note B,\non two lines.\n[^a]: Note A.\n")
    }

    @Test func indentedParagraphsGoAlongAndNothingChangesWhenDone() {
        let text = "Text[^1].\n\n[^1]: First part.\n\n    Second part.\n\nAfter.\n"
        let moved = Footnotes.movedToEnd(in: text)
        #expect(moved == "Text[^1].\n\nAfter.\n\n[^1]: First part.\n\n    Second part.\n")
        #expect(Footnotes.movedToEnd(in: moved ?? "") == nil)
        #expect(Footnotes.movedToEnd(in: "No notes here.") == nil)
        #expect(Footnotes.movedToEnd(in: "```\n[^1]: in code\n```\n") == nil)
    }
}

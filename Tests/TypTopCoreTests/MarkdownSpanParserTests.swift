import Foundation
import Testing
@testable import TypTopCore

/// Helpers: the substring a range covers.
private func sub(_ text: String, _ r: NSRange) -> String { (text as NSString).substring(with: r) }
private func markers(_ text: String, _ span: MarkdownSpan) -> [String] { span.markers.map { sub(text, $0) } }

@Suite struct MarkdownSpanParserTests {
    @Test func atxHeading() {
        let text = "## Hello world\n\nBody"
        let spans = MarkdownSpanParser.spans(in: text)
        let h = try! #require(spans.first { $0.kind == .heading(level: 2) })
        #expect(sub(text, h.range) == "## Hello world")
        #expect(markers(text, h) == ["## "])
        #expect(h.hidesMarkers)
    }

    @Test func emphasisAndStrong() {
        let text = "a *one* and **two** b"
        let spans = MarkdownSpanParser.spans(in: text)
        let em = try! #require(spans.first { $0.kind == .emphasis })
        let strong = try! #require(spans.first { $0.kind == .strong })
        #expect(sub(text, em.range) == "*one*")
        #expect(markers(text, em) == ["*", "*"])
        #expect(sub(text, strong.range) == "**two**")
        #expect(markers(text, strong) == ["**", "**"])
    }

    @Test func nestedEmphasisInHeading() {
        let text = "# Title with *style*"
        let spans = MarkdownSpanParser.spans(in: text)
        #expect(spans.contains { $0.kind == .heading(level: 1) })
        let em = try! #require(spans.first { $0.kind == .emphasis })
        #expect(sub(text, em.range) == "*style*")
    }

    @Test func inlineCodeStrikeLink() {
        let text = "use `code`, ~~old~~ and [site](https://x.y)"
        let spans = MarkdownSpanParser.spans(in: text)
        let code = try! #require(spans.first { $0.kind == .inlineCode })
        #expect(markers(text, code) == ["`", "`"])
        let strike = try! #require(spans.first { $0.kind == .strikethrough })
        #expect(markers(text, strike) == ["~~", "~~"])
        let link = try! #require(spans.first { if case .link = $0.kind { true } else { false } })
        #expect(markers(text, link) == ["[", "](https://x.y)"])
    }

    @Test func nonASCIIOffsets() {
        let text = "Čćžšđ 🚀 *ići*"
        let em = try! #require(MarkdownSpanParser.spans(in: text).first { $0.kind == .emphasis })
        #expect(sub(text, em.range) == "*ići*")
    }

    @Test func blockQuoteMarkers() {
        let text = "> first\n> second"
        let q = try! #require(MarkdownSpanParser.spans(in: text).first { $0.kind == .blockQuote })
        #expect(markers(text, q) == ["> ", "> "])
    }

    @Test func fencedCodeBlock() {
        let text = "```swift\nlet a = 1\n```\n"
        let c = try! #require(MarkdownSpanParser.spans(in: text).first { if case .codeBlock = $0.kind { true } else { false } })
        #expect(c.kind == .codeBlock(language: "swift"))
        #expect(markers(text, c) == ["```swift", "```"])
        #expect(!c.hidesMarkers)
    }

    @Test func listItems() {
        let text = "- one\n- two\n\n1. first"
        let items = MarkdownSpanParser.spans(in: text).filter { if case .listItem = $0.kind { true } else { false } }
        #expect(items.count == 3)
        #expect(markers(text, items[0]) == ["- "])
        #expect(markers(text, items[2]) == ["1. "])
        #expect(items[2].kind == .listItem(ordered: true))
    }

    @Test func unclosedAsteriskIsNotEmphasis() {
        #expect(!MarkdownSpanParser.spans(in: "a *word").contains { $0.kind == .emphasis })
    }

    @Test func activeTouchesEdges() {
        let span = MarkdownSpan(kind: .emphasis, range: NSRange(location: 2, length: 5), markers: [], hidesMarkers: true)
        #expect(span.isActive(for: NSRange(location: 7, length: 0)))   // right after
        #expect(span.isActive(for: NSRange(location: 2, length: 0)))   // right before
        #expect(!span.isActive(for: NSRange(location: 8, length: 0)))
        #expect(span.isActive(for: NSRange(location: 0, length: 3)))   // overlapping selection
    }

    @Test func taskListCheckboxes() {
        let text = "- [ ] todo\n- [x] done\n* [X] caps\n1. [ ] numbered\n- plain [ ] not a task"
        let boxes = MarkdownSpanParser.spans(in: text).compactMap { span -> (Bool, String)? in
            if case .taskCheckbox(let checked) = span.kind { return (checked, String(sub(text, span.range).suffix(3))) }
            return nil
        }
        #expect(boxes.map(\.0) == [false, true, true, false])
        #expect(boxes.map(\.1) == ["[ ]", "[x]", "[X]", "[ ]"])
    }

    @Test func laterTaskSyntaxInTheTextDoesNotChangeTheCheckbox() {
        let text = "- [ ] Task lists (`- [ ]` / `- [X]`), with boxes\n- [x] Done: use `[ ]` here"
        let boxes = MarkdownSpanParser.spans(in: text).compactMap { span -> (Bool, NSRange)? in
            if case .taskCheckbox(let checked) = span.kind { return (checked, span.range) }
            return nil
        }
        #expect(boxes.map(\.0) == [false, true])
        #expect(boxes.count == 2 && sub(text, NSRange(location: boxes[0].1.location + boxes[0].1.length - 3, length: 3)) == "[ ]")
    }

    @Test func bulletMarkers() {
        let text = "- one\n* two\n+ three\n1. numbered\n- [ ] task\n  - nested"
        let bullets = MarkdownSpanParser.spans(in: text).filter { $0.kind == .bulletMarker }.map { sub(text, $0.range) }
        #expect(bullets == ["-", "*", "+", "-"]) // not the numbered item, not the task's dash
    }

    @Test func orderedMarkers() {
        let text = "1. a\n2. b\n\ntext\n\n9. c\n10. d"
        let found = MarkdownSpanParser.spans(in: text).compactMap { span -> (String, Int)? in
            if case .orderedMarker(let list) = span.kind { return (sub(text, span.range), list) }
            return nil
        }
        #expect(found.map(\.0) == ["1.", "2.", "9.", "10."])
        #expect(found[0].1 == found[1].1 && found[2].1 == found[3].1 && found[0].1 != found[2].1)
    }

    @Test func aBlankLineOrOtherTextEndsTheNumbering() {
        func groups(_ text: String) -> [Int] {
            MarkdownSpanParser.spans(in: text).compactMap { span in
                if case .orderedMarker(let list) = span.kind { return list }
                return nil
            }
        }
        let blank = groups("1. a\n2. b\n\n1. c\n2. d") // one list to Markdown, two numberings here
        #expect(blank[0] == blank[1] && blank[2] == blank[3] && blank[1] != blank[2])
        let text = groups("1. a\n2. b\ntext\n1. c")    // "text" continues item b in Markdown
        #expect(text[0] == text[1] && text[1] != text[2])
        let nested = groups("- x\n  1. a\n  2. b\n\n  1. c")
        #expect(nested[0] == nested[1] && nested[1] != nested[2])
        // Sublists and bullet items in between don't end it.
        let sub = groups("1. a\n   1. sub\n   - bullet\n2. b")
        #expect(sub[0] == sub[2] && sub[1] != sub[0])
    }

    @Test func indentedOrderedItemsFormTheirOwnNumberingGroups() {
        let text = "1. a\n 1. b\n 2. c\n  1. d\n2. e\n 1. f"
        let found = MarkdownSpanParser.spans(in: text).compactMap { span -> Int? in
            if case .orderedMarker(let list) = span.kind { return list }
            return nil
        }
        #expect(found.count == 6)
        #expect(found[0] == found[4])               // "1." and "2." at the top level share a group
        #expect(found[1] == found[2])               // " 1." and " 2." are one level
        #expect(found[3] != found[1] && found[3] != found[0]) // two spaces: another level
        #expect(found[5] != found[1])               // after returning to the top level, a new sublist starts
    }

    @Test func aSpaceBeforeTheClosingDelimiterDoesNotBreakEmphasis() {
        func element(_ text: String, _ kind: MarkdownSpan.Kind) -> (range: String, markers: [String])? {
            guard let span = MarkdownSpanParser.spans(in: text).first(where: { $0.kind == kind }) else { return nil }
            return (sub(text, span.range), markers(text, span))
        }
        // The case from typing: *this * is italic, space included.
        let italic = element("say *this * now", .emphasis)
        #expect(italic?.range == "*this *" && italic?.markers == ["*", "*"])
        #expect(element("**bold **", .strong)?.range == "**bold **")
        #expect(element("so ~~gone ~~ then", .strikethrough)?.range == "~~gone ~~")
        #expect(element("an _it _", .emphasis)?.range == "_it _")
        #expect(element("*two  spaces  *", .emphasis)?.range == "*two  spaces  *")
        // Without the space, and with ordinary use, nothing changes.
        #expect(element("*this* now", .emphasis)?.range == "*this*")
        #expect(element("snake_case_word", .emphasis) == nil)
        // Nothing opens these, so they stay plain: arithmetic, a lone star, bullets and thematic breaks.
        #expect(element("2 * 3 * 4", .emphasis) == nil)
        #expect(element("a * b", .emphasis) == nil)
        #expect(MarkdownSpanParser.spans(in: "* item\n* item *\n").contains { if case .bulletMarker = $0.kind { true } else { false } })
        #expect(MarkdownSpanParser.spans(in: "* * *\n").contains { $0.kind == .thematicBreak })
        #expect(MarkdownSpanParser.spans(in: "  * nested\n").contains { $0.kind == .bulletMarker })
        // Positions are the real ones, also after multi-byte text.
        let accented = element("café *naïve * ok", .emphasis)
        #expect(accented?.range == "*naïve *")
    }

    @Test func aLoneMarkerIsNotABulletUntilASpaceFollowsIt() {
        func bullets(_ text: String) -> [String] {
            MarkdownSpanParser.spans(in: text).filter { $0.kind == .bulletMarker }.map { sub(text, $0.range) }
        }
        #expect(bullets("*").isEmpty && bullets("-").isEmpty && bullets("+").isEmpty)   // just typed: still text
        #expect(bullets("Intro\n\n*").isEmpty)
        #expect(bullets("*bold*").isEmpty && bullets("**bold**").isEmpty)
        #expect(bullets("* ") == ["*"] && bullets("- ") == ["-"] && bullets("+ ") == ["+"])   // with a space: a bullet
        #expect(bullets("* item\n* item") == ["*", "*"])
        #expect(bullets("- a\n  - b") == ["-", "-"])
        // The bold word is still bold.
        #expect(MarkdownSpanParser.spans(in: "*bold*").contains { $0.kind == .emphasis })
        #expect(MarkdownSpanParser.spans(in: "**bold**").contains { $0.kind == .strong })
    }

    @Test func aStrayDelimiterIsNotPartOfTheElement() {
        func spansOf(_ text: String) -> [(kind: MarkdownSpan.Kind, range: String, markers: [String])] {
            MarkdownSpanParser.spans(in: text)
                .filter { $0.kind == .emphasis || $0.kind == .strong }
                .map { ($0.kind, sub(text, $0.range), markers(text, $0)) }
        }
        // `**word*`: the italic is `*word*`; the first asterisk is plain text, so it stays visible.
        let a = spansOf("**word*")
        #expect(a.count == 1 && a[0].kind == .emphasis && a[0].range == "*word*" && a[0].markers == ["*", "*"])
        let mid = MarkdownSpanParser.spans(in: "**word*").first { $0.kind == .emphasis }!
        #expect(mid.range.location == 1 && mid.markers[0] == NSRange(location: 1, length: 1))
        // `*word**` the other way round: the last asterisk is the stray one.
        let b = spansOf("*word**")
        #expect(b.count == 1 && b[0].range == "*word*" && b[0].markers == ["*", "*"])
        // One more asterisk and it is the full syntax of a bold.
        let c = spansOf("**word**")
        #expect(c.count == 1 && c[0].kind == .strong && c[0].range == "**word**" && c[0].markers == ["**", "**"])
        // A stray one before bold.
        let d = spansOf("***word**")
        #expect(d.count == 1 && d[0].kind == .strong && d[0].range == "**word**")
        #expect(MarkdownSpanParser.spans(in: "***word**").first { $0.kind == .strong }!.range.location == 1)
        // Bold italic with both fully closed: both elements, each with its own syntax.
        let e = spansOf("***word***")
        #expect(e.count == 2 && Set(e.map(\.range)) == ["***word***", "**word**"])
        let allMarkers = e.flatMap(\.markers)
        #expect(allMarkers.sorted() == ["*", "*", "**", "**"])
        // In running text, and with the relaxed closing space.
        let f = spansOf("a **word* b")
        #expect(f.count == 1 && f[0].range == "*word*")
        let g = spansOf("so *this * and")
        #expect(g.count == 1 && g[0].range == "*this *")
        // Ordinary elements are unchanged.
        #expect(spansOf("a *b* c **d** e")[0].range == "*b*" && spansOf("a *b* c **d** e")[1].range == "**d**")
        #expect(spansOf("__bold__ and _it_").map(\.range) == ["__bold__", "_it_"])
    }

    @Test func inlineElementsStayOnOneLine() {
        func inline(_ text: String) -> [String] {
            MarkdownSpanParser.spans(in: text).compactMap { span -> String? in
                switch span.kind {
                case .strong, .emphasis, .strikethrough, .inlineCode: sub(text, span.range)
                default: nil
                }
            }
        }
        // Closed on the same line: formatted, as ever.
        #expect(inline("**a** and *b* and `c` and ~~d~~") == ["**a**", "*b*", "`c`", "~~d~~"])
        // The closing syntax on another line: no formatting at all.
        #expect(inline("**bold\nmore**").isEmpty)
        #expect(inline("a *it\nmore* b").isEmpty)
        #expect(inline("`code\nmore`").isEmpty)
        #expect(inline("~~gone\nmore~~").isEmpty)
        #expect(inline("**bold\n\nmore**").isEmpty)
        // A formatted piece inside a pair that spans lines keeps its formatting; the pair itself does not.
        #expect(inline("**a *b* c\nd**") == ["*b*"])
        // Each line on its own.
        #expect(inline("*one*\n*two*") == ["*one*", "*two*"])
        // The text after an unclosed opening still formats normally on its own line.
        #expect(inline("**open\nand `code` here") == ["`code`"])
    }

    @Test func aSetextHeadingEndsAtItsUnderlineAndBreaksWhenTextFollowsIt() {
        func heading(_ text: String) -> (range: String, markers: [String])? {
            guard let span = MarkdownSpanParser.spans(in: text).first(where: { if case .heading = $0.kind { true } else { false } }) else { return nil }
            return (sub(text, span.range), markers(text, span))
        }
        #expect(heading("Title\n=====")?.range == "Title\n=====" && heading("Title\n=====")?.markers == ["====="])
        #expect(heading("Title\n-----\n")?.range == "Title\n-----")
        #expect(heading("Title\n=====\n\nmore")?.range == "Title\n=====")          // a blank line after it: still a heading
        #expect(heading("A\nB\n===\n\nC")?.range == "A\nB\n===")                   // a heading of two lines
        #expect(heading("Title\n  ===   \n\nx")?.markers == ["  ===   "])
        // Text on the line right under the underline: not a heading any more, whichever underline.
        #expect(heading("Title\n=====\nmore") == nil)
        #expect(heading("Title\n=====\nmore\n") == nil)
        #expect(heading("Title\n-----\nmore") == nil)
        #expect(heading("A\nB\n===\nC") == nil)
        // A line of only spaces after it is nothing: still a heading.
        #expect(heading("Title\n=====\n   \nmore")?.range == "Title\n=====")
        // Headings with # are unaffected.
        #expect(heading("# Title\nmore")?.range == "# Title")
    }

    @Test func thematicBreaksAreCollapsedSyntax() {
        for rule in ["---", "***", "___", "- - -", "* * *", "-----"] {
            let text = "Above\n\n\(rule)\n\nBelow"
            let span = MarkdownSpanParser.spans(in: text).first { $0.kind == .thematicBreak }
            #expect(span != nil && sub(text, span!.markers[0]) == rule && span!.hidesMarkers, "rule \(rule)")
        }
    }

    @Test func aSetextUnderlineNeedsThreeCharactersToMakeAHeading() {
        func isHeading(_ text: String) -> Bool {
            MarkdownSpanParser.spans(in: text).contains { if case .heading = $0.kind { true } else { false } }
        }
        #expect(!isHeading("Title\n=") && !isHeading("Title\n==") && !isHeading("Title\n-") && !isHeading("Title\n--"))
        #expect(isHeading("Title\n===") && isHeading("Title\n---") && isHeading("Title\n=====") && isHeading("Title\n-----\n"))
        #expect(isHeading("A\nB\n===\n\nC"))
        #expect(isHeading("Title\n===  \n\nx"))
        // The `#` headings need no such length.
        #expect(isHeading("# T") && isHeading("## T"))
    }

    @Test func aCheckboxAppearsOnlyAfterTheSpaceThatFollowsIt() {
        func boxes(_ text: String) -> [String] {
            MarkdownSpanParser.spans(in: text).compactMap { span -> String? in
                if case .taskCheckbox = span.kind { return String(sub(text, span.range).suffix(3)) }
                return nil
            }
        }
        #expect(boxes("- [ ]").isEmpty && boxes("- [x]").isEmpty && boxes("1. [ ]").isEmpty && boxes("- [").isEmpty && boxes("- [ ").isEmpty)
        #expect(boxes("- [ ] ") == ["[ ]"] && boxes("- [x] ") == ["[x]"] && boxes("1. [X] ") == ["[X]"])
        #expect(boxes("- [ ] task") == ["[ ]"])
        #expect(boxes("- [ ]\n- [x] done") == ["[x]"])      // only the finished one
    }

    @Test func keyboardKeys() {
        let text = "Press <kbd>Ctrl</kbd>+<KBD>C</KBD>, not `<kbd>x</kbd>` or <kbd></kbd>."
        let keys = MarkdownSpanParser.spans(in: text).filter { $0.kind == .keyboard }
        #expect(keys.map { sub(text, $0.range) } == ["<kbd>Ctrl</kbd>", "<KBD>C</KBD>"]) // not in code, not empty
        #expect(keys[0].markers.map { sub(text, $0) } == ["<kbd>", "</kbd>"])
        #expect(keys[0].hidesMarkers)
        // Inside a code block it's just text.
        #expect(MarkdownSpanParser.spans(in: "```\n<kbd>A</kbd>\n```").allSatisfy { $0.kind != .keyboard })
    }

    @Test func emptyAnchorsInText() {
        let text = "<a name=\"top\"></a>\nSee <A ID='x'></A>here, not `<a name=\"c\"></a>` or <a href=\"u\">link</a>."
        let anchors = MarkdownSpanParser.spans(in: text).filter { $0.kind == .anchor }
        #expect(anchors.map { sub(text, $0.range) } == ["<a name=\"top\"></a>", "<A ID='x'></A>"])
        #expect(anchors[0].markers.map { sub(text, $0) } == ["<a name=\"top\">", "</a>"])
    }
}

/// YAML frontmatter at the top of a file: a YAML code block, not a rule and a setext heading.
@Suite struct FrontMatterTests {
    @Test func frontMatterIsAYamlBlockAndTheRestIsParsedAfterIt() {
        let text = "---\ntitle: Hi\ntags: [a]\n---\n# Heading\n\n---\n"
        let ns = text as NSString
        let spans = MarkdownSpanParser.spans(in: text)
        let block = spans.first
        #expect(block?.kind == .codeBlock(language: "yaml"))
        #expect(block.map { ns.substring(with: $0.range) } == "---\ntitle: Hi\ntags: [a]\n---")
        #expect(block?.markers == [NSRange(location: 0, length: 3), NSRange(location: 24, length: 3)])
        #expect(spans.contains { $0.kind == .heading(level: 1) && ns.substring(with: $0.range) == "# Heading" })
        #expect(spans.filter { $0.kind == .thematicBreak }.count == 1) // only the rule after the heading
        #expect(!spans.contains { $0.kind == .heading(level: 2) })
    }

    @Test func onlyAtTheTopAndOnlyWhenClosed() {
        #expect(MarkdownSpanParser.frontMatter(in: "---\na: 1\n...\nText") != nil)
        #expect(MarkdownSpanParser.frontMatter(in: "---\na: 1\n") == nil) // never closed
        #expect(MarkdownSpanParser.frontMatter(in: "Text\n---\na: 1\n---\n") == nil)
        #expect(MarkdownSpanParser.frontMatter(in: "----\na: 1\n----\n") == nil)
    }
}

@Suite struct FrontMatterFieldsTests {
    @Test func readsKeysAndValuesListsAndQuotes() {
        let yaml = "title: \"Hello: world\"\ntags: [a, 'b']\nauthors:\n  - Ann\n  - Bo\n# a comment\ndraft: false\n"
        #expect(FrontMatter.fields(in: yaml).map { "\($0.key)=\($0.value)" }
                == ["title=Hello: world", "tags=a, b", "authors=Ann, Bo", "draft=false"])
        #expect(FrontMatter.table(in: "") == nil)
        #expect(FrontMatter.table(in: "a: 1\nb: 2")?.rows == [["a", "1"], ["b", "2"]]) // keys left, values right
    }

    @Test func editsRewriteOnlyTheFieldsThatChanged() {
        let block = "---\n# comment\nname: understand-figma\ntags: [a, 'b']\nauthors:\n  - Ann\n---"
        // Nothing changed: the same text.
        #expect(FrontMatter.updated(block, rows: [["name", "understand-figma"], ["tags", "a, b"], ["authors", "Ann"]]) == block)
        // A value edited; the others keep their lines.
        #expect(FrontMatter.updated(block, rows: [["name", "figma: reader"], ["tags", "a, b"], ["authors", "Ann"]])
                == "---\n# comment\nname: \"figma: reader\"\ntags: [a, 'b']\nauthors:\n  - Ann\n---")
        // A list edited stays a list; a field deleted goes; a new one is added after the last field.
        #expect(FrontMatter.updated(block, rows: [["name", "understand-figma"], ["tags", "a, c"], ["draft", ""]])
                == "---\n# comment\nname: understand-figma\ntags: [a, c]\ndraft:\n---")
        // A key renamed: the field in its place.
        #expect(FrontMatter.updated("---\na: 1\nb: 2\n---", rows: [["a", "1"], ["c", "2"]]) == "---\na: 1\nc: 2\n---")
    }
}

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
}

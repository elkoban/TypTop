import Foundation
import Testing
@testable import TypTopCore

@Suite struct TableModelTests {
    @Test func parsesCellsAlignmentsAndEscapedPipes() throws {
        let model = try #require(TableModel.parse("| Name | Age | City |\n|:--|:-:|--:|\n| Ann | 3 | a\\|b |\n| Bo | 4 |"))
        #expect(model.alignments == [.left, .center, .right])
        #expect(model.rows == [["Name", "Age", "City"], ["Ann", "3", "a|b"], ["Bo", "4", ""]])
    }

    @Test func writesPaddedMarkdownThatReadsBack() throws {
        let model = TableModel(alignments: [.left, .center, .right], rows: [["A", "B", "C"], ["long cell", "x|y", ""]])
        let text = model.markdown()
        #expect(text.contains(":--:"))
        #expect(try #require(TableModel.parse(text)) == model)
    }

    @Test func detectsTablesButOnlyWhenTheDelimiterRowIsComplete() {
        #expect(TableModel.detect(in: "a | b\n").isEmpty)
        #expect(TableModel.detect(in: "| a | b |\n| - |").isEmpty)           // too few delimiter cells
        #expect(TableModel.detect(in: "| a | b |\n|--|--|\n").count == 1)
        let text = "intro\n| a | b |\n|---|:-:|\n| 1 | 2 |\n| 3 | 4 |\nafter"
        let found = TableModel.detect(in: text)
        #expect(found.count == 1)
        #expect((text as NSString).substring(with: found[0].range) == "| a | b |\n|---|:-:|\n| 1 | 2 |\n| 3 | 4 |")
        #expect(found[0].model.alignments == [.left, .center])
    }

    @Test func editingOperations() {
        var model = TableModel.blank(columns: 2, rows: 2)
        model.rows[1][0] = "x"
        model.insertRow(at: 1)
        #expect(model.rowCount == 3 && model.rows[2][0] == "x")
        model.insertColumn(at: 2, alignment: .right)
        #expect(model.columnCount == 3 && model.alignments[2] == .right && model.rows.allSatisfy { $0.count == 3 })
        model.removeColumn(at: 0)
        #expect(model.columnCount == 2)
        model.removeRow(at: 2)
        #expect(model.rowCount == 2)
    }

    @Test func spansHaveATableUnlessItIsInACodeBlockOrQuote() {
        let table = "| a | b |\n|---|---|\n| 1 | 2 |"
        #expect(MarkdownSpanParser.spans(in: "x\n" + table + "\ny").contains { $0.kind == .table })
        #expect(!MarkdownSpanParser.spans(in: "```\n" + table + "\n```").contains { $0.kind == .table })
        #expect(!MarkdownSpanParser.spans(in: "> " + table.replacingOccurrences(of: "\n", with: "\n> ")).contains { $0.kind == .table })
        // Emphasis inside a cell is not styled on its own.
        #expect(!MarkdownSpanParser.spans(in: "| **a** | b |\n|---|---|").contains { $0.kind == .strong })
    }

    // MARK: Column widths

    @Test func aWidthsCommentAboveTheTableBelongsToIt() throws {
        let text = "intro\n<!-- typtop: widths 25% 50% 25% -->\n| a | b | c |\n|---|---|---|\n| 1 | 2 | 3 |\nafter"
        let found = TableModel.detect(in: text)
        #expect(found.count == 1)
        #expect((text as NSString).substring(with: found[0].range).hasPrefix("<!-- typtop"))
        #expect(found[0].model.widths == [0.25, 0.5, 0.25])
        // It survives writing and reading back.
        let markdown = found[0].model.markdown()
        #expect(markdown.hasPrefix("<!-- typtop: widths 25% 50% 25% -->\n| a"))
        #expect(try #require(TableModel.parse(markdown)) == found[0].model)
    }

    @Test func aCommentSeparatedFromTheTableIsLeftAlone() {
        let text = "<!-- typtop: widths 25% 75% -->\n\n| a | b |\n|---|---|"
        let found = TableModel.detect(in: text)
        #expect(found.count == 1 && found[0].model.widths == nil)
        #expect(found[0].range.location > 0) // the comment isn't part of the table
    }

    @Test func numbersAreReadAsProportions() throws {
        func widths(_ comment: String, columns: Int = 3) -> [Double]? {
            let header = "|" + String(repeating: " x |", count: columns)
            let delimiter = "|" + String(repeating: "---|", count: columns)
            return TableModel.parse(comment + "\n" + header + "\n" + delimiter)?.widths
        }
        #expect(widths("<!-- typtop: widths 1 2 1 -->") == [0.25, 0.5, 0.25])          // any total
        #expect(widths("<!-- typtop: widths 20% 40% 20% -->") == [0.25, 0.5, 0.25])     // adds up to 80
        #expect(widths("<!-- TypTop: Widths 50, 25, 25 -->") == [0.5, 0.25, 0.25])      // case and commas
        // Too few numbers: the missing columns get the average of the others.
        let few = try #require(widths("<!-- typtop: widths 50% 25% -->"))
        #expect(few.count == 3 && abs(few.reduce(0, +) - 1) < 1e-9)
        #expect(abs(few[2] - (few[0] + few[1]) / 2) < 1e-9) // 50, 25 and their average 37.5, then scaled to 100
        // Too many: the extra ones are dropped.
        #expect(widths("<!-- typtop: widths 50 25 25 99 -->") == [0.5, 0.25, 0.25])
        // Nonsense numbers count as missing; nothing usable or equal widths: no widths.
        #expect(widths("<!-- typtop: widths 50 abc 25 -->")?.count == 3)
        #expect(widths("<!-- typtop: widths abc -->") == nil)
        #expect(widths("<!-- typtop: widths 1 1 1 -->") == nil)
        #expect(widths("<!-- something else -->") == nil)
        // A column can't shrink to nothing.
        let tiny = try #require(widths("<!-- typtop: widths 0.001 50 50 -->"))
        #expect(tiny[0] >= TableModel.minimumWidthShare * 0.99)
    }

    @Test func fullWidthIsKeptInTheComment() throws {
        let plain = "| a | b |\n|---|---|\n| 1 | 2 |"
        var model = try #require(TableModel.parse(plain))
        #expect(!model.isFullWidth)
        model.isFullWidth = true
        #expect(model.markdown().hasPrefix("<!-- typtop: full-width -->\n| a"))
        // Read back, with and without widths; found in a document too.
        #expect(TableModel.parse(model.markdown())?.isFullWidth == true)
        model.widths = [0.25, 0.75]
        #expect(model.comment == "<!-- typtop: full-width widths 25% 75% -->")
        let back = try #require(TableModel.parse(model.markdown()))
        #expect(back.isFullWidth && back.widths == [0.25, 0.75])
        let found = TableModel.detect(in: "Text\n\n" + model.markdown() + "\n\nMore")
        #expect(found.count == 1 && found[0].model.isFullWidth)
        #expect(((("Text\n\n" + model.markdown()) as NSString).substring(with: found[0].range)).hasPrefix("<!-- typtop"))
        // Back to the text's width: only the widths stay in the comment.
        model.isFullWidth = false
        #expect(model.comment == "<!-- typtop: widths 25% 75% -->")
    }

    @Test func writtenPercentagesAddUpToExactly100() throws {
        let model = TableModel(alignments: [.left, .left, .left], rows: [["a", "b", "c"]], widths: [1, 1, 1.5])
        let comment = try #require(model.comment)
        let numbers = comment.split(separator: " ").compactMap { Double($0.replacingOccurrences(of: "%", with: "")) }
        #expect(numbers.count == 3)
        #expect(abs(numbers.reduce(0, +) - 100) < 1e-9)
        #expect(comment == "<!-- typtop: widths 28.6% 28.6% 42.8% -->")
    }

    @Test func addingAndRemovingColumnsKeepsTheWidthsSensible() throws {
        var model = TableModel(alignments: [.left, .left], rows: [["a", "b"]], widths: [0.75, 0.25])
        model.insertColumn(at: 1)
        // The new column is as wide as one of three equal columns; the others keep their proportions.
        let w = try #require(model.widths)
        #expect(abs(w[1] - 1.0 / 3) < 1e-9)
        #expect(abs(w[0] / w[2] - 3) < 1e-9)
        // Removing it gives its share back in proportion.
        model.removeColumn(at: 1)
        let back = try #require(model.widths)
        #expect(abs(back[0] - 0.75) < 1e-9 && abs(back[1] - 0.25) < 1e-9)
        // Widths that end up equal are dropped, and so is the comment.
        var two = TableModel(alignments: [.left, .left, .left], rows: [["a", "b", "c"]], widths: [0.5, 0.25, 0.25])
        two.removeColumn(at: 0)
        #expect(two.widths == nil && !two.markdown().contains("<!--"))
    }

    @Test func movingAColumnTakesItsCellsAlignmentAndWidth() {
        var model = TableModel(alignments: [.left, .center, .right], rows: [["a", "b", "c"], ["1", "2", "3"]], widths: [0.5, 0.3, 0.2])
        model.moveColumn(from: 0, to: 2)
        #expect(model.rows == [["b", "c", "a"], ["2", "3", "1"]])
        #expect(model.alignments == [.center, .right, .left])
        #expect(model.widths == [0.3, 0.2, 0.5])
        model.moveColumn(from: 2, to: 99) // out of range: stays last
        #expect(model.rows[0] == ["b", "c", "a"])
    }

    @Test func movingARowNeverTouchesTheHeader() {
        var model = TableModel(alignments: [.left], rows: [["H"], ["1"], ["2"], ["3"]])
        model.moveRow(from: 3, to: 1)
        #expect(model.rows == [["H"], ["3"], ["1"], ["2"]])
        model.moveRow(from: 1, to: 0) // can't go above the header
        #expect(model.rows == [["H"], ["3"], ["1"], ["2"]])
        model.moveRow(from: 0, to: 2) // the header itself doesn't move
        #expect(model.rows[0] == ["H"])
    }
}

@Suite struct ParserPositionTests {
    private func spans(_ text: String) -> [(kind: MarkdownSpan.Kind, text: String)] {
        let ns = text as NSString
        return MarkdownSpanParser.spans(in: text).map { ($0.kind, ns.substring(with: $0.range)) }
    }

    @Test func positionsAfterAToggleWithNonASCIITextAreRight() {
        let text = "<details>\n<summary>Fermentation — a guide · 12°C</summary>\n\nbody\n\n</details>\n\n## Master Formula\n\n- **Feed — now** at `25 g`\n"
        let found = spans(text)
        #expect(found.contains { $0.kind == .heading(level: 2) && $0.text == "## Master Formula" })
        #expect(found.contains { $0.kind == .strong && $0.text == "**Feed — now**" })
        #expect(found.contains { $0.kind == .inlineCode && $0.text == "`25 g`" })
    }

    @Test func aToggleWithACodeBlockInsideIsStillAToggle() {
        let text = "<details open>\n<summary>Code</summary>\n\n```swift\nlet a = 1\n```\n\n</details>\n\nafter"
        let found = MarkdownSpanParser.spans(in: text)
        #expect(found.contains { $0.kind == .details(open: true) })
        #expect(found.contains { if case .codeBlock = $0.kind { return true } else { return false } })
        // A toggle that is itself inside a code block is just text.
        #expect(!MarkdownSpanParser.spans(in: "```\n<details>\n<summary>x</summary>\n\nb\n\n</details>\n```").contains { if case .details = $0.kind { return true } else { return false } })
    }

    @Test func inlineElementsOnALazyContinuationLineOfAListItemAreWhereTheyAre() {
        let text = " - see below:\n![Bug documentation](bug_documentation.png)\n\n- item **bold** and\n  *cont*\n**lazy** [l](u)\n"
        let found = spans(text)
        #expect(found.contains { if case .image = $0.kind { return $0.text == "![Bug documentation](bug_documentation.png)" } else { return false } })
        #expect(found.contains { $0.kind == .strong && $0.text == "**lazy**" })
        #expect(found.contains { if case .link = $0.kind { return $0.text == "[l](u)" } else { return false } })
        #expect(found.contains { $0.kind == .emphasis && $0.text == "*cont*" })   // an indented continuation line was right already
    }

    @Test func backslashEscapesAreSpansExceptInCodeAndTables() {
        func escapes(_ text: String) -> [String] {
            let ns = text as NSString
            return MarkdownSpanParser.spans(in: text).filter { $0.kind == .escape }.map { ns.substring(with: $0.range) }
        }
        #expect(escapes("a \\*not italic\\* b") == ["\\*", "\\*"])
        #expect(escapes("two \\\\ then \\# done") == ["\\\\", "\\#"])       // `\\` is one escape, not two
        #expect(escapes("a \\x letter") == [])                                 // only punctuation can be escaped
        #expect(escapes("`code \\* here`") == [] && escapes("x\n\n```\n\\*\n```") == [])
        #expect(escapes("| a | b |\n|---|---|\n| x \\| | y |") == [])
        #expect(escapes("<https://example.com/a\\-b>") == [])                 // part of an address shown as it is
        let span = MarkdownSpanParser.spans(in: "x \\* y").first { $0.kind == .escape }
        #expect(span?.markers == [NSRange(location: 2, length: 1), NSRange(location: 4, length: 0)])
    }

    @Test func svgBlocksAreFoundWithBlankLinesInsideAndNotInCode() {
        let svg = "<svg width=\"10\" height=\"10\">\n\n  <rect width=\"10\" height=\"10\"/>\n</svg>"
        func svgs(_ text: String) -> [String] {
            let ns = text as NSString
            return MarkdownSpanParser.spans(in: text).filter { $0.kind == .svg }.map { ns.substring(with: $0.range) }
        }
        #expect(svgs("before\n\n" + svg + "\n\nafter") == [svg])
        #expect(svgs("one <svg></svg> inline").isEmpty)                      // only from the start of a line
        #expect(svgs("<svg>\n<rect/>").isEmpty)                             // never closed
        #expect(svgs("```\n" + svg + "\n```").isEmpty)
        #expect(svgs("<svg><svg></svg></svg>") == ["<svg><svg></svg></svg>"])   // nested
        // The Markdown after it is read as usual.
        let ns = ("# T\n\n" + svg + "\n\n## After") as NSString
        #expect(MarkdownSpanParser.spans(in: ns as String).contains { $0.kind == .heading(level: 2) && ns.substring(with: $0.range) == "## After" })
    }

    @Test func emojiShortcodesMatchByNameBestFirst() {
        #expect(EmojiShortcodes.matches(for: "tad").first == EmojiShortcodes.Match(name: "tada", emoji: "🎉"))
        #expect(EmojiShortcodes.matches(for: "smile").first?.name == "smile")                  // an exact name first
        #expect(EmojiShortcodes.matches(for: "smi").map(\.name).prefix(2).contains("smile"))
        #expect(EmojiShortcodes.matches(for: "grinning_f").contains { $0.emoji == "😀" })      // by Unicode name too
        #expect(EmojiShortcodes.matches(for: "zzzzzzzz").isEmpty)
        #expect(EmojiShortcodes.matches(for: "s", limit: 5).count == 5)
        #expect(Set(EmojiShortcodes.matches(for: "heart", limit: 30).map(\.emoji)).count == EmojiShortcodes.matches(for: "heart", limit: 30).count) // no repeats
    }
}

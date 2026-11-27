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
}

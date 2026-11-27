import Foundation
import Testing
@testable import TypTopCore

@Suite struct HTMLBlockLayoutTests {
    private func parse(_ html: String) -> HTMLBlockLayout? {
        HTMLBlockLayout.parse(html as NSString, block: NSRange(location: 0, length: (html as NSString).length))
    }
    private func sub(_ s: String, _ r: NSRange) -> String { (s as NSString).substring(with: r) }

    @Test func readsACentredHeaderWithAPicture() throws {
        let html = "<p align=\"center\">\n  <img src=\"Support/AppIcon.png\" width=\"128\" alt=\"TypTop icon\">\n</p>"
        let layout = try #require(parse(html))
        #expect(layout.tags.count == 3)
        let image = try #require(layout.images.first)
        #expect(image.source == "Support/AppIcon.png" && image.width == 128 && image.alt == "TypTop icon")
        #expect(image.alignment == .center)
        #expect(layout.aligned.first?.alignment == .center)
    }

    @Test func headingsBoldLinksAndComments() throws {
        let html = "<h1 align=\"center\">TypTop</h1>"
        let layout = try #require(parse(html))
        #expect(layout.headings.map { sub(html, $0.range) } == ["TypTop"])
        #expect(layout.headings.first?.level == 1)
        let rich = "<p>Some <b>bold</b>, <em>tilted</em>, <code>x</code> and <a href='https://a.b'>a link</a><br/><!-- note --></p>"
        let l = try #require(parse(rich))
        #expect(l.bold.map { sub(rich, $0) } == ["bold"])
        #expect(l.italic.map { sub(rich, $0) } == ["tilted"])
        #expect(l.code.map { sub(rich, $0) } == ["x"])
        #expect(l.links.map(\.href) == ["https://a.b"])
        #expect(l.tags.contains { sub(rich, $0) == "<!-- note -->" })
    }

    @Test func unknownOrBrokenHTMLIsNotRead() {
        #expect(parse("<table><tr><td>x</td></tr></table>") == nil)
        #expect(parse("<p><b>x</p></b>") == nil)       // closed in the wrong order
        #expect(parse("just text") == nil)
    }

    @Test func sizesAndAlignmentAttributes() throws {
        let layout = try #require(parse("<div align=right><img src=a.png height='40px'></div>"))
        #expect(layout.images.first?.height == 40 && layout.images.first?.width == nil)
        #expect(layout.images.first?.alignment == .right)
        #expect(try #require(parse("<center><img src=a.png width=50%></center>")).images.first?.width == nil) // not a size
    }
}

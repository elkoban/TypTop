import Foundation
import Testing
@testable import TypTopCore

@Suite struct LinkMarkupTests {
    /// The Markdown of the first link in `document`, and its range.
    private func firstLink(in document: String) throws -> (String, NSRange) {
        let span = try #require(MarkdownSpanParser.spans(in: document).first { if case .link = $0.kind { true } else { false } })
        return ((document as NSString).substring(with: span.range), span.range)
    }

    private func apply(_ edits: [(range: NSRange, text: String)], to document: String) -> String {
        let s = NSMutableString(string: document)
        for edit in edits { s.replaceCharacters(in: edit.range, with: edit.text) }
        return s as String
    }

    @Test func readsEveryKindOfLink() throws {
        let doc = "See [the site](https://a.com \"Title\") or [docs][d] or [Docs][] or <https://b.com>.\n\n[d]: https://d.com\n[docs]: <https://e.com/a b>\n"
        let links = MarkdownSpanParser.spans(in: doc).filter { if case .link = $0.kind { true } else { false } }
            .compactMap { LinkMarkup.parse((doc as NSString).substring(with: $0.range), in: doc) }
        #expect(links == [
            LinkMarkup(text: "the site", destination: "https://a.com", title: "Title", style: .inline, label: "the site"),
            LinkMarkup(text: "docs", destination: "https://d.com", style: .reference, label: "d"),
            LinkMarkup(text: "Docs", destination: "https://e.com/a b", style: .reference, label: "Docs"),
            LinkMarkup(text: "https://b.com", destination: "https://b.com", style: .autolink, label: "https://b.com"),
        ])
    }

    @Test func writesEachStyle() {
        #expect(LinkMarkup(text: "a", destination: "https://x.com", style: .inline).markdown == "[a](https://x.com)")
        #expect(LinkMarkup(text: "a", destination: "my file.md", title: "T", style: .inline).markdown == "[a](<my file.md> \"T\")")
        #expect(LinkMarkup(text: "a", destination: "#setup", style: .inline).markdown == "[a](#setup)")
        #expect(LinkMarkup(text: "Docs", destination: "x", style: .reference, label: "docs").markdown == "[Docs][]")
        #expect(LinkMarkup(text: "Docs", destination: "x", style: .reference, label: "d").markdown == "[Docs][d]")
        #expect(LinkMarkup(text: "x", destination: "https://x.com", style: .autolink).markdown == "<https://x.com>")
    }

    @Test func inlineToReferenceAddsADefinitionAtTheEnd() throws {
        let doc = "Read [the docs](https://docs.com) now.\n\nThe end."
        let (source, range) = try firstLink(in: doc)
        let old = try #require(LinkMarkup.parse(source, in: doc))
        var new = old
        new.style = .reference
        new.label = "docs"
        let result = apply(LinkMarkup.edits(replacing: range, old: old, with: new, in: doc), to: doc)
        #expect(result == "Read [the docs][docs] now.\n\nThe end.\n\n[docs]: https://docs.com\n")
    }

    @Test func aNewDefinitionJoinsTheOthersAtTheEnd() throws {
        let doc = "[a](https://a.com)\n\n[b]: https://b.com\n"
        let (source, range) = try firstLink(in: doc)
        let old = try #require(LinkMarkup.parse(source, in: doc))
        var new = old
        new.style = .reference
        new.label = "a"
        #expect(apply(LinkMarkup.edits(replacing: range, old: old, with: new, in: doc), to: doc)
                == "[a][]\n\n[b]: https://b.com\n[a]: https://a.com\n")
    }

    @Test func referenceToInlineRemovesADefinitionNoOneElseUses() throws {
        let doc = "One [x][d] here.\n\n[d]: https://d.com\n"
        let (source, range) = try firstLink(in: doc)
        let old = try #require(LinkMarkup.parse(source, in: doc))
        var new = old
        new.style = .inline
        #expect(apply(LinkMarkup.edits(replacing: range, old: old, with: new, in: doc), to: doc)
                == "One [x](https://d.com) here.\n\n")
    }

    @Test func aDefinitionOthersUseStays() throws {
        let doc = "One [x][d] and [y][d].\n\n[d]: https://d.com\n"
        let (source, range) = try firstLink(in: doc)
        let old = try #require(LinkMarkup.parse(source, in: doc))
        var new = old
        new.style = .inline
        #expect(apply(LinkMarkup.edits(replacing: range, old: old, with: new, in: doc), to: doc)
                == "One [x](https://d.com) and [y][d].\n\n[d]: https://d.com\n")
    }

    @Test func changingAReferencesAddressChangesItsDefinition() throws {
        let doc = "One [x][d].\n\n[d]: https://d.com\nMore.\n"
        let (source, range) = try firstLink(in: doc)
        let old = try #require(LinkMarkup.parse(source, in: doc))
        var new = old
        new.destination = "https://new.com"
        new.text = "X"
        #expect(apply(LinkMarkup.edits(replacing: range, old: old, with: new, in: doc), to: doc)
                == "One [X][d].\n\n[d]: https://new.com\nMore.\n")
    }

    @Test func headingLinks() throws {
        let doc = "# Getting Started\n\n## Setup ⚙️\n\nSee [setup](#setup-).\n"
        #expect(HeadingAnchors.headings(in: doc).map(\.text) == ["Getting Started", "Setup ⚙️"])
        #expect(HeadingAnchors.headings(in: doc).map(\.slug) == ["getting-started", "setup-"])
        let (source, _) = try firstLink(in: doc)
        #expect(LinkMarkup.parse(source, in: doc)?.destination == "#setup-")
    }

    @Test func autolinkNeedsAScheme() {
        #expect(LinkMarkup.canBeAutolink("https://a.com"))
        #expect(LinkMarkup.canBeAutolink("mailto:me@x.com"))
        #expect(!LinkMarkup.canBeAutolink("#setup"))
        #expect(!LinkMarkup.canBeAutolink("notes.md"))
    }

    @Test func freeLabels() {
        let doc = "[docs]: https://a.com\n"
        #expect(LinkMarkup.freeLabel("docs", for: "https://a.com", in: doc) == "docs")
        #expect(LinkMarkup.freeLabel("docs", for: "https://b.com", in: doc) == "docs 2")
    }

    @Test func webAddressesWithoutAScheme() {
        #expect(LinkMarkup.webAddress(for: "example.com") == "https://example.com")
        #expect(LinkMarkup.webAddress(for: "www.example.com/docs?x=1") == "https://www.example.com/docs?x=1")
        #expect(LinkMarkup.webAddress(for: "docs.github.com/en") == "https://docs.github.com/en")
        #expect(LinkMarkup.webAddress(for: "https://example.com") == nil) // has one
        #expect(LinkMarkup.webAddress(for: "mailto:me@x.com") == nil)
        #expect(LinkMarkup.webAddress(for: "notes.md") == nil)          // a file
        #expect(LinkMarkup.webAddress(for: "docs/setup.md") == nil)
        #expect(LinkMarkup.webAddress(for: "../README.md") == nil)
        #expect(LinkMarkup.webAddress(for: "picture.png") == nil)
        #expect(LinkMarkup.webAddress(for: "#setup") == nil)
        #expect(LinkMarkup.webAddress(for: "notes") == nil)
    }
}


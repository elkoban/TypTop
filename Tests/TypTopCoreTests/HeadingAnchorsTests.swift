import Foundation
import Testing
@testable import TypTopCore

@Suite struct HeadingAnchorsTests {
    @Test func slugsLikeGitHub() {
        #expect(HeadingAnchors.slug("What it's like") == "what-its-like")
        #expect(HeadingAnchors.slug("ℹ️ About") == "-about")
        #expect(HeadingAnchors.slug("📖 Read me") == "-read-me")
        #expect(HeadingAnchors.slug("C++ & Swift 6.2") == "c--swift-62")
        #expect(HeadingAnchors.slug("snake_case and-dash") == "snake_case-and-dash")
        #expect(HeadingAnchors.slug("Über Café") == "über-café")
    }

    @Test func headingTextLeavesOutSyntax() {
        let text = "# **Bold** `code` and [a link](https://x.y) ##\n\nText\n\nSetext title\n===\n"
        let anchors = HeadingAnchors.anchors(in: text)
        #expect(anchors.map(\.slug) == ["bold-code-and-a-link", "setext-title"])
        #expect(anchors[1].location == (text as NSString).range(of: "Setext").location)
    }

    @Test func repeatedHeadingsAreNumbered() {
        let text = "## Setup\n\na\n\n## Setup\n\nb\n\n## Setup\n"
        #expect(HeadingAnchors.anchors(in: text).map(\.slug) == ["setup", "setup-1", "setup-2"])
    }

    @Test func findsTheHeadingForAFragment() {
        let text = "Intro\n\n## ℹ️ About\n\nText\n\n## What it's like\n"
        let ns = text as NSString
        #expect(HeadingAnchors.location(of: "#-about", in: text) == ns.range(of: "## ℹ️").location)
        // GitHub drops the apostrophe; a hand-written anchor that keeps it is still found.
        #expect(HeadingAnchors.location(of: "what-it%27s-like", in: text) == ns.range(of: "## What").location)
        #expect(HeadingAnchors.location(of: "what-its-like", in: text) == ns.range(of: "## What").location)
        #expect(HeadingAnchors.location(of: "#What-Its-Like", in: text) == ns.range(of: "## What").location) // any case
        #expect(HeadingAnchors.location(of: "#nowhere", in: text) == nil)
    }

    @Test func anchorsSetInHTML() {
        let text = "<a name=\"top\"></a>\nIntro\n\n<div id='setup'>Setup</div>\n\n`<a name=\"code\">`\n\n## Top\n"
        let ns = text as NSString
        #expect(HeadingAnchors.location(of: "#top", in: text) == ns.range(of: "## Top").location) // a heading wins
        #expect(HeadingAnchors.location(of: "#setup", in: text) == ns.range(of: "<div").location)
        #expect(HeadingAnchors.location(of: "#code", in: text) == nil) // inside code it's just text
        #expect(HeadingAnchors.location(of: "#top", in: "<a name=\"top\"></a>\nText") == 0)
    }
}

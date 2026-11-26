import Testing
@testable import TypTop

@Suite struct CollapsedSectionsTests {
    @Test func togglesAndRoundTrips() throws {
        var c = CollapsedSections()
        #expect(!c.contains("recents"))
        c.toggle("recents")
        c.toggle("/Users/me/Notes")
        #expect(c.contains("recents") && c.contains("/Users/me/Notes"))
        let restored = try #require(CollapsedSections(rawValue: c.rawValue))
        #expect(restored == c)
        c.toggle("recents")
        #expect(!c.contains("recents") && c.contains("/Users/me/Notes"))
    }
}

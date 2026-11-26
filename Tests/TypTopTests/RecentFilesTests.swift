import Foundation
import Testing
@testable import TypTop

@MainActor
struct RecentFilesTests {
    private func makeRecents() -> RecentFiles {
        let suite = "RecentFilesTests-\(UUID().uuidString)"
        return RecentFiles(defaults: UserDefaults(suiteName: suite)!)
    }

    private let a = URL(fileURLWithPath: "/tmp/typtop-a.md")
    private let b = URL(fileURLWithPath: "/tmp/typtop-b.md")
    private let c = URL(fileURLWithPath: "/tmp/typtop-c.md")

    @Test func newFilesGoToTheTop() {
        let recents = makeRecents()
        recents.add(a); recents.add(b); recents.add(c)
        #expect(recents.urls == [c, b, a])
    }

    @Test func viewingAListedFileDoesNotReorder() {
        let recents = makeRecents()
        recents.add(a); recents.add(b); recents.add(c)
        recents.add(a)
        recents.add(b)
        #expect(recents.urls == [c, b, a])
    }

    @Test func modifyingAFileMovesItToTheTop() {
        let recents = makeRecents()
        recents.add(a); recents.add(b); recents.add(c)
        recents.noteModified(a)
        #expect(recents.urls == [a, c, b])
    }

    @Test func saveAsReplacesEntryAtTheTop() {
        let recents = makeRecents()
        recents.add(a); recents.add(b)
        let renamed = URL(fileURLWithPath: "/tmp/typtop-a-renamed.md")
        recents.replace(a, with: renamed)
        #expect(recents.urls == [renamed, b])
    }
}

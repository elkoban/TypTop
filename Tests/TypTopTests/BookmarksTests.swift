import Foundation
import Testing
@testable import TypTop

@MainActor
@Suite struct BookmarksTests {
    private func makeFiles(_ names: [String]) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Bookmarks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try names.map { name in
            let url = folder.appendingPathComponent(name)
            try "x".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    @Test func clickingTheBookmarkAddsAndRemovesIt() throws {
        let files = try makeFiles(["a.md", "b.md"])
        let bookmarks = Bookmarks(defaults: UserDefaults(suiteName: "BookmarksTests-\(UUID().uuidString)")!)
        #expect(bookmarks.urls.isEmpty) // no bookmarks: no section in the sidebar
        bookmarks.toggle(files[1])
        bookmarks.toggle(files[0])
        #expect(bookmarks.urls == [files[1], files[0]].map(\.standardizedFileURL)) // in the order they were added
        #expect(bookmarks.contains(files[0]))
        bookmarks.toggle(files[0])
        #expect(!bookmarks.contains(files[0]))
        #expect(bookmarks.urls.count == 1)
    }

    @Test func bookmarksAreRememberedAndFollowARename() throws {
        let files = try makeFiles(["a.md", "b.md", "renamed.md"])
        let defaults = UserDefaults(suiteName: "BookmarksTests-\(UUID().uuidString)")!
        let bookmarks = Bookmarks(defaults: defaults)
        bookmarks.add(files[0])
        bookmarks.add(files[1])
        bookmarks.replace(files[0], with: files[2]) // saved under another name: same place in the list
        #expect(Bookmarks(defaults: defaults).urls == [files[2], files[1]].map(\.standardizedFileURL))
        // A bookmarked file that's gone isn't listed after a relaunch.
        try FileManager.default.removeItem(at: files[1])
        #expect(Bookmarks(defaults: defaults).urls == [files[2].standardizedFileURL])
    }

    @Test func anEmptyNewFileThatIsRemovedLosesItsBookmark() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "BookmarksTests-\(UUID().uuidString)")!)
        state.newDocumentsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Bookmarks-\(UUID().uuidString)", isDirectory: true)
        state.newDocument()
        let url = try #require(state.document?.url)
        state.bookmarks.add(url)
        #expect(state.leaveDocument()) // left empty: the file goes, and so does its bookmark
        #expect(!state.bookmarks.contains(url))
    }
}

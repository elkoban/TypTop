import Foundation
import Testing
@testable import TypTop

/// A file moved or renamed by another app (Finder, say) is followed: the open document, the recent files and the
/// bookmarks all find it at its new place. Only a file that was deleted, or put in the Trash, counts as gone.
@MainActor
@Suite struct MovedFileTests {
    private let fm = FileManager.default

    private func makeFolder() throws -> URL {
        let folder = fm.temporaryDirectory.appendingPathComponent("MovedFile-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.resolvingSymlinksInPath()
    }

    private func makeState(_ defaults: UserDefaults? = nil) throws -> (AppState, URL) {
        let state = AppState(defaults: defaults ?? UserDefaults(suiteName: "MovedFileTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.05
        let url = try makeFolder().appendingPathComponent("notes.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        state.open(url)
        state.askAboutConflict = { _ in Issue.record("asked about a conflict"); return .keepMine }
        state.askAboutMissingFile = { _ in Issue.record("asked about a missing file"); return .close }
        return (state, url)
    }

    @Test func theOpenFileIsFollowedToAnotherFolder() throws {
        let (state, url) = try makeState()
        state.bookmarks.add(url)
        let id = state.document?.id
        let other = try makeFolder().appendingPathComponent("notes.md")
        try fm.moveItem(at: url, to: other)
        state.checkOpenFile()
        #expect(state.document?.url == other.standardizedFileURL)
        #expect(state.document?.id == id) // the same document: cursor and scroll position stay
        #expect(state.notice?.text == "Moved to “\(other.deletingLastPathComponent().lastPathComponent)”")
        #expect(state.recents.urls.first == other.standardizedFileURL)
        #expect(state.bookmarks.urls == [other.standardizedFileURL])
    }

    @Test func editsAreSavedWhereTheFileWent() throws {
        let (state, url) = try makeState()
        let renamed = url.deletingLastPathComponent().appendingPathComponent("renamed.md")
        try fm.moveItem(at: url, to: renamed)
        state.document?.text = "my edit" // saved before TypTop noticed the move
        #expect(state.autosaveNow())
        #expect(try String(contentsOf: renamed, encoding: .utf8) == "my edit")
        #expect(!fm.fileExists(atPath: url.path)) // not written back to the old place
        #expect(state.notice?.text == "Renamed to “renamed.md”")
    }

    @Test func aFileMovedAfterTypTopSavedItIsStillFollowed() throws {
        // Saving replaces the file with a new one; the reference to it must follow.
        let (state, url) = try makeState()
        state.document?.text = "saved once"
        #expect(state.autosaveNow())
        let renamed = url.deletingLastPathComponent().appendingPathComponent("after-save.md")
        try fm.moveItem(at: url, to: renamed)
        state.checkOpenFile()
        #expect(state.document?.url == renamed.standardizedFileURL)
    }

    @Test func aFileInTheTrashIsGone() throws {
        let (state, url) = try makeState()
        var trashed: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &trashed)
        defer { if let trashed { try? fm.removeItem(at: trashed as URL) } } // not left in the user's Trash
        var asked = 0
        state.askAboutMissingFile = { _ in asked += 1; return .close }
        state.checkOpenFile()
        #expect(asked == 1)
        #expect(state.document == nil)
    }

    @Test func aDeletedFileIsGone() throws {
        let (state, url) = try makeState()
        try fm.removeItem(at: url)
        var asked = 0
        state.askAboutMissingFile = { _ in asked += 1; return .close }
        state.checkOpenFile()
        #expect(asked == 1)
    }

    @Test func recentsAndBookmarksFollowFilesMovedWhileTypTopWasClosed() throws {
        let defaults = UserDefaults(suiteName: "MovedFileTests-\(UUID().uuidString)")!
        let (state, url) = try makeState(defaults)
        state.bookmarks.add(url)
        state.document = nil
        let other = try makeFolder().appendingPathComponent("moved.md")
        try fm.moveItem(at: url, to: other)
        let next = AppState(defaults: defaults) // TypTop started again
        #expect(next.recents.urls == [other.standardizedFileURL])
        #expect(next.bookmarks.urls == [other.standardizedFileURL])
    }

    @Test func listedFilesAreFollowedWhenTypTopComesToTheFront() throws {
        let (state, url) = try makeState()
        state.bookmarks.add(url)
        state.document = nil
        let other = try makeFolder().appendingPathComponent("moved.md")
        try fm.moveItem(at: url, to: other)
        state.reloadIfChangedOnDisk()
        #expect(state.recents.urls == [other.standardizedFileURL])
        #expect(state.bookmarks.urls == [other.standardizedFileURL])
    }

    @Test func aFileReplacedAtItsPathStaysThere() throws {
        // Another app saves by writing a new file over the old one: still the same file, at the same path.
        let (state, url) = try makeState()
        try "from another app".write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        state.checkOpenFile()
        #expect(state.document?.url == url.standardizedFileURL)
        #expect(state.document?.text == "from another app")
    }
}

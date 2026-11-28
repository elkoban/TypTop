import Foundation
import Testing
@testable import TypTop

/// File > New creates "Untitled" files on disk and deletes them again if they're left empty.
@MainActor
@Suite struct NewDocumentTests {
    private func makeState() -> (AppState, URL) {
        let state = AppState(defaults: UserDefaults(suiteName: "NewDocumentTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.05
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NewDocumentTests-\(UUID().uuidString)/TypTop", isDirectory: true)
        state.newDocumentsFolder = folder
        return (state, folder)
    }

    private func files(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func createsAnEmptyUntitledFileAndOpensIt() throws {
        let (state, folder) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        #expect(url.lastPathComponent == "Untitled.md")
        #expect(url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(try Data(contentsOf: url).isEmpty)
        #expect(state.recents.urls.contains(url))
        #expect(state.document?.isDirty == false)
    }

    @Test func createsTheFileInAGivenSidebarFolder() throws {
        let (state, defaultFolder) = makeState()
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("NewDocumentTests-\(UUID().uuidString)/Notes", isDirectory: true)
        state.newDocument(in: other)
        let url = try #require(state.document?.url)
        #expect(url.deletingLastPathComponent().standardizedFileURL == other.standardizedFileURL)
        #expect(files(in: other) == ["Untitled.md"])
        #expect(files(in: defaultFolder).isEmpty) // not in the default folder
    }

    @Test func untouchedFileIsDeletedWhenLeavingIt() throws {
        let (state, folder) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        let other = folder.deletingLastPathComponent().appendingPathComponent("other.md")
        try "hello".write(to: other, atomically: true, encoding: .utf8)

        state.open(other)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!state.recents.urls.contains(url))
        #expect(state.document?.url == other.standardizedFileURL)
    }

    @Test func newAfterUntouchedNewLeavesOnlyOneFile() {
        let (state, folder) = makeState()
        state.newDocument()
        state.newDocument()
        #expect(files(in: folder) == ["Untitled.md"])
    }

    @Test func fileWithContentIsKept() throws {
        let (state, folder) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        state.document?.text = "My notes"
        #expect(state.leaveDocument()) // auto-save writes it instead of asking
        #expect(try String(contentsOf: url, encoding: .utf8) == "My notes")
        state.newDocument()
        #expect(files(in: folder) == ["Untitled 2.md", "Untitled.md"])
    }

    @Test func leavingAtQuitDeletesUntouchedFile() throws {
        let (state, _) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        #expect(state.leaveDocument()) // what quitting does
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func doesNotDeleteFilesItDidNotCreate() throws {
        let (state, folder) = makeState()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let empty = folder.appendingPathComponent("empty.md")
        try Data().write(to: empty)
        state.open(empty)
        state.newDocument()
        #expect(FileManager.default.fileExists(atPath: empty.path))
    }

    @Test func closingTheWindowRemovesAnUntouchedNewFile() throws {
        let (state, folder) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        #expect(state.windowWillClose())
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!state.recents.urls.contains(url))
        #expect(state.document == nil) // the window doesn't come back with a file that's gone
        #expect(files(in: folder).isEmpty)
    }

    @Test func closingTheWindowKeepsANewFileWithText() throws {
        let (state, _) = makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        state.document?.text = "Some notes"
        #expect(state.windowWillClose()) // auto-save writes it
        #expect(try String(contentsOf: url, encoding: .utf8) == "Some notes")
        #expect(state.document?.url == url) // still open for when the window comes back
    }
}


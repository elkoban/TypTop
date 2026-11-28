import Foundation
import Testing
@testable import TypTop

@MainActor
@Suite struct RenameTests {
    private func makeState() throws -> (AppState, URL) {
        let state = AppState(defaults: UserDefaults(suiteName: "RenameTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        state.newDocumentsFolder = folder
        return (state, folder)
    }

    private func file(_ name: String, in folder: URL, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.standardizedFileURL
    }

    @Test func theTypedNameKeepsTheExtension() {
        let url = URL(fileURLWithPath: "/tmp/notes.md")
        #expect(AppState.fileName(for: "Meeting", renaming: url) == "Meeting.md")
        #expect(AppState.fileName(for: "  Meeting  ", renaming: url) == "Meeting.md")
        #expect(AppState.fileName(for: "Meeting.markdown", renaming: url) == "Meeting.markdown") // a Markdown one typed
        #expect(AppState.fileName(for: "v1.2 plan", renaming: url) == "v1.2 plan.md")              // a dot isn't one
        for bad in ["", "   ", "a/b", "a:b", ".."] { #expect(AppState.fileName(for: bad, renaming: url) == nil) }
    }

    @Test func renamingTheOpenFileKeepsTheDocument() throws {
        let (state, folder) = try makeState()
        let url = try file("draft.md", in: folder, "Hello")
        let other = try file("other.md", in: folder)
        state.open(other)
        state.open(url)
        state.document?.text = "Hello, edited" // unsaved edits stay
        let id = state.document?.id
        state.bookmarks.add(url)
        let renamed = try state.rename(url, to: "Final")
        #expect(renamed.lastPathComponent == "Final.md")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(state.document?.url == renamed && state.document?.id == id && state.document?.text == "Hello, edited")
        #expect(state.recents.urls == [renamed, other]) // same place in the list
        #expect(state.bookmarks.urls == [renamed])
    }

    @Test func aNameThatIsTakenOrInvalidChangesNothing() throws {
        let (state, folder) = try makeState()
        let url = try file("a.md", in: folder)
        _ = try file("b.md", in: folder)
        #expect(throws: AppState.RenameError.exists("b.md")) { try state.rename(url, to: "b") }
        #expect(throws: AppState.RenameError.invalidName) { try state.rename(url, to: "x/y") }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func onlyTheCapitalsCanChange() throws {
        let (state, folder) = try makeState()
        let url = try file("notes.md", in: folder)
        let renamed = try state.rename(url, to: "Notes")
        #expect(renamed.lastPathComponent == "Notes.md")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names == ["Notes.md"])
    }

    @Test func aNamedNewFileIsKeptEvenIfEmpty() throws {
        let (state, folder) = try makeState()
        state.newDocument()
        let url = try #require(state.document?.url)
        let renamed = try state.rename(url, to: "Ideas")
        #expect(state.leaveDocument()) // still empty, but it has a name now: kept
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Ideas.md"])
    }
}

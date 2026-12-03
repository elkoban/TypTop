import Foundation
import Testing
@testable import TypTop

/// Another app changes or removes the open file: TypTop loads the change, asks when both sides changed, and never
/// writes over it unnoticed.
@MainActor
@Suite struct DiskChangeTests {
    private func makeState(autosave: Bool = true) throws -> (AppState, URL) {
        let state = AppState(defaults: UserDefaults(suiteName: "DiskChangeTests-\(UUID().uuidString)")!)
        state.autosaveEnabled = autosave
        state.autosaveDelay = 0.05
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DiskChange-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("notes.md")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        state.askAboutConflict = { _ in Issue.record("asked about a conflict"); return .keepMine }
        state.askAboutMissingFile = { _ in Issue.record("asked about a missing file"); return .close }
        return (state, url)
    }

    /// Another app writes the file (and its date moves on, as it would a moment later).
    private func writeFromOutside(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
    }

    private func contents(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    @Test func aChangeWithNothingUnsavedIsLoaded() throws {
        let (state, url) = try makeState()
        let id = state.document?.id
        try writeFromOutside("changed elsewhere", to: url)
        state.checkOpenFile()
        #expect(state.document?.text == "changed elsewhere")
        #expect(state.document?.isDirty == false)
        #expect(state.document?.id == id) // the same document: cursor and scroll position stay
        #expect(state.notice?.text == "Updated with changes from another app") // and the user is told
    }

    @Test func itsOwnSavesDoNotShowTheNotice() throws {
        let (state, _) = try makeState()
        state.document?.text = "my edit"
        state.autosaveNow()
        state.checkOpenFile()
        #expect(state.notice == nil)
    }

    @Test func autosaveDoesNotWriteOverAChange() throws {
        let (state, url) = try makeState()
        try writeFromOutside("changed elsewhere", to: url)
        state.document?.text = "my edit"
        var asked = 0
        state.askAboutConflict = { _ in asked += 1; return .useDisk }
        state.autosaveNow()
        #expect(asked == 1)
        #expect(try contents(url) == "changed elsewhere") // not written over
        #expect(state.document?.text == "changed elsewhere")
    }

    @Test func keepingMyVersionWritesIt() throws {
        let (state, url) = try makeState()
        try writeFromOutside("changed elsewhere", to: url)
        state.document?.text = "my edit"
        state.askAboutConflict = { _ in .keepMine }
        #expect(state.save())
        #expect(try contents(url) == "my edit")
        #expect(state.document?.isDirty == false)
        // Its own save isn't taken for another app's change afterwards.
        state.askAboutConflict = { _ in Issue.record("asked again"); return .keepMine }
        state.checkOpenFile()
        #expect(state.document?.text == "my edit")
    }

    @Test func aFileThatWasOnlyTouchedIsNoConflict() throws {
        let (state, url) = try makeState()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        state.document?.text = "my edit"
        state.autosaveNow() // no question: the text on disk is still what TypTop last saw
        #expect(try contents(url) == "my edit")
    }

    @Test func aDeletedFileAsksAndCanBeSavedAgainOrClosed() throws {
        let (state, url) = try makeState()
        state.document?.text = "my edit"
        try FileManager.default.removeItem(at: url)
        state.askAboutMissingFile = { _ in .saveAgain }
        state.autosaveNow()
        #expect(try contents(url) == "my edit")

        try FileManager.default.removeItem(at: url)
        state.askAboutMissingFile = { _ in .close }
        state.checkOpenFile()
        #expect(state.document == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path)) // closing doesn't bring it back
    }

    @Test func aChangeIsNoticedWhileTypTopStaysInFront() async throws {
        let (state, url) = try makeState()
        try await Task.sleep(for: .milliseconds(500)) // the watcher starts reporting from now on
        try writeFromOutside("changed while in front", to: url)
        // Up to 30 seconds of this test's own waiting: time the main thread spends on other tests (the real-window ones
        // can hold it for a minute) doesn't count, or the wait ran out before the change could be noticed.
        var waited = 0.0
        var last = Date()
        while state.document?.text != "changed while in front", waited < 30 {
            try await Task.sleep(for: .milliseconds(50))
            waited += min(Date().timeIntervalSince(last), 0.25)
            last = Date()
        }
        #expect(state.document?.text == "changed while in front")
    }
}

import Foundation
import Testing
@testable import TypTop

@MainActor
@Suite struct AutosaveTests {
    private func makeState(autosave: Bool) throws -> (AppState, URL) {
        let defaults = UserDefaults(suiteName: "AutosaveTests-\(UUID().uuidString)")!
        let state = AppState(defaults: defaults)
        state.autosaveEnabled = autosave
        state.autosaveDelay = 0.1
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("autosave-\(UUID().uuidString).md")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        return (state, url)
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    /// Lets the run loop go until `condition` holds, for up to `timeout` seconds of this test's own waiting. Waiting
    /// for the save itself rather than a fixed time, and not counting time the main thread spent on other tests (the
    /// real-window ones can hold it for a minute; a clock-measured wait ran out before the save could happen).
    private func wait(until condition: () -> Bool, timeout: Double = 5) {
        var waited = 0.0
        var last = Date()
        while !condition(), waited < timeout {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            waited += min(Date().timeIntervalSince(last), 0.25)
            last = Date()
        }
    }
    private func contents(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    @Test func onByDefault() {
        let state = AppState(defaults: UserDefaults(suiteName: "AutosaveTests-\(UUID().uuidString)")!)
        #expect(state.autosaveEnabled)
    }

    @Test func settingIsRemembered() {
        let defaults = UserDefaults(suiteName: "AutosaveTests-\(UUID().uuidString)")!
        AppState(defaults: defaults).autosaveEnabled = false
        #expect(AppState(defaults: defaults).autosaveEnabled == false)
    }

    @Test func savesShortlyAfterEditingStops() throws {
        let (state, url) = try makeState(autosave: true)
        state.document?.text = "edited"
        #expect(try contents(url) == "original") // not on every keystroke
        wait { (try? contents(url)) == "edited" }
        #expect(try contents(url) == "edited")
        #expect(state.document?.isDirty == false)
    }

    /// Edits one after another make one save, of the last text, once typing stops. (The edits follow each other with
    /// no wait between them: a wait spins the run loop, where other tests running at the same time can take seconds.)
    @Test func keepsWaitingWhileTyping() throws {
        let (state, url) = try makeState(autosave: true)
        for word in ["a", "ab", "abc"] { state.document?.text = word }
        #expect(try contents(url) == "original") // nothing saved on a keystroke
        wait { (try? contents(url)) == "abc" }
        #expect(try contents(url) == "abc")
    }

    @Test func doesNothingWhenOff() throws {
        let (state, url) = try makeState(autosave: false)
        state.document?.text = "edited"
        wait(0.3)
        #expect(try contents(url) == "original")
        #expect(state.document?.isDirty == true)
    }

    @Test func turningOnSavesPendingEdits() throws {
        let (state, url) = try makeState(autosave: false)
        state.document?.text = "edited"
        state.autosaveEnabled = true
        wait { (try? contents(url)) == "edited" }
        #expect(try contents(url) == "edited")
    }

    @Test func switchingAwaySavesWithoutAsking() throws {
        let (state, url) = try makeState(autosave: true)
        state.document?.text = "edited"
        #expect(state.confirmDiscardChanges()) // would show an alert if it had to ask
        #expect(try contents(url) == "edited")
    }

    @Test func untitledDocumentsAreNotAutosaved() {
        let state = AppState(defaults: UserDefaults(suiteName: "AutosaveTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.1
        state.document = MarkdownDocument()
        state.document?.text = "draft"
        wait(0.3)
        #expect(state.document?.isDirty == true)
        #expect(state.document?.url == nil)
    }
}

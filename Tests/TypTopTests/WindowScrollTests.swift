import AppKit
import SwiftUI
import Testing
@testable import TypTop

/// Runs the real window contents (ContentView with its toolbar, set up like AppDelegate does), where
/// the text view's frame doesn't start at the clip view's origin, and switches view modes.
@MainActor
@Suite struct WindowScrollTests {
    private func spin(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView, s.documentView is LiveTextView { return s }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func makeWindow(_ state: AppState) -> NSWindow {
        let hosting = NSHostingController(rootView: ContentView(state: state, recents: state.recents))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        spin(1)
        return window
    }

    private func makeState() -> AppState {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let text = (0..<200).map { $0 % 10 == 0 ? "# Heading \($0)" : "Line \($0) with **bold** text" }
        state.document = MarkdownDocument(text: text.joined(separator: "\n"))
        return state
    }

    @Test func scrolledToTopStaysAtTopWhenSwitchingModes() throws {
        let state = makeState()
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let top = sv.contentView.bounds.minY // where the document opened: all the way up

        for (mode, locked) in [(ViewMode.source, false), (.formatted, false), (.formatted, true), (.source, false), (.formatted, false)] {
            state.mode = mode
            state.isLocked = locked
            spin()
            #expect(sv.contentView.bounds.minY == top, "after switching to \(mode)")
        }
    }

    @Test func midDocumentPositionIsKeptWhenSwitchingModes() throws {
        let state = makeState()
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let coordinator = try #require((sv.documentView as? LiveTextView)?.delegate as? MarkdownTextView.Coordinator)
        coordinator.scroll(toAnchorLine: 87.25, in: sv)

        for (mode, locked) in [(ViewMode.source, false), (.formatted, true), (.formatted, false)] {
            state.mode = mode
            state.isLocked = locked
            spin()
            let line = try #require(coordinator.anchorLine(in: sv))
            #expect(abs(line - 87.25) < 0.05, "after switching to \(mode)")
        }
    }

    @Test func lockOnlyAppliesToFormatted() {
        let state = makeState()
        #expect(!state.isReadOnly)
        state.isLocked = true
        #expect(state.isReadOnly)          // Formatted + locked = preview
        state.mode = .source
        #expect(!state.isReadOnly)         // Source is always editable
        state.mode = .formatted
        #expect(state.isReadOnly)          // the lock is remembered
        state.newDocument()
        #expect(!state.isLocked)           // but a new document starts editable
    }

    /// Typing in a table cell keeps the cursor there. (The layout during an edit, before the restyle, took the
    /// table views away, and the cell's cursor with them.)
    @Test func typingInATableCellKeepsTheCursor() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.2
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        try "Before\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let coordinator = try #require((sv.documentView as? LiveTextView)?.delegate as? MarkdownTextView.Coordinator)
        spin(0.5)
        let table = try #require(coordinator.tableViews.first)
        table.focusCell(row: 1, column: 0)
        for word in ["some", " longer", " text", " that", " wraps", " in", " the", " cell", " for", " sure"] {
            let cell = try #require(window.firstResponder as? TableCellTextView, "lost the cursor before \(word.debugDescription)")
            cell.insertText(word, replacementRange: cell.selectedRange())
            spin(0.3) // a pause: layout, auto-save, the file watcher
        }
        #expect(coordinator.tableViews.first === table) // the same view all along
        #expect((window.firstResponder as? TableCellTextView) === table.cells[1][0])
        #expect(try String(contentsOf: url, encoding: .utf8).contains("1some longer text that wraps in the cell for sure"))
    }

    /// Typing in a table cell, then Undo (as the menu sends it): the typing goes away, in the cell and in the text, in
    /// one step per cell; Redo brings it back; and Undo keeps working in the text afterwards.
    @Test func undoAfterTypingInATableCell() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        let original = "Before\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter"
        try original.write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        spin(0.5)
        let table = try #require(coordinator.tableViews.first)
        func type(_ text: String) throws {
            for ch in text {
                let cell = try #require(window.firstResponder as? NSTextView)
                cell.insertText(String(ch), replacementRange: cell.selectedRange())
                spin(0.1)
            }
        }
        // The window isn't key in a test, so the action goes to its first responder (as the menu's would).
        func send(_ action: String) { #expect(window.firstResponder?.tryToPerform(Selector((action)), with: nil) == true); spin(0.3) }
        func cell(_ r: Int, _ c: Int) -> String? { coordinator.tableViews.first?.cells[r][c].string }

        table.focusCell(row: 1, column: 0)
        try type("xyz")
        table.focusCell(row: 1, column: 1)
        try type("ab")
        spin(0.6) // the idle restyle
        let typed = tv.string
        #expect(typed.contains("1xyz") && typed.contains("2ab"))

        send("undo:")
        #expect(cell(1, 0) == "1xyz")
        #expect(cell(1, 1) == "2")
        send("undo:")
        #expect(tv.string == original, "after undoing both cells: \(tv.string.debugDescription)")
        #expect(cell(1, 0) == "1")
        send("redo:")
        send("redo:")
        #expect(tv.string == typed)
        #expect(cell(1, 1) == "2ab")

        // Then typing in the text, and Undo there.
        window.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        try type("!")
        spin(0.6)
        #expect(tv.string.hasPrefix("Before!"))
        send("undo:")
        #expect(tv.string == typed)
        send("undo:")
        send("undo:")
        #expect(tv.string == original)
    }
}


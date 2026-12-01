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

    /// Tables are only ever shown where they belong: never at a place the layout manager only estimated (text above
    /// them not laid out yet), which put them over the text near the top.
    @Test func tablesAreNeverShownAtAnEstimatedPlace() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/live-formatting.md")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("live-formatting.md")
        try FileManager.default.copyItem(at: source, to: url)
        // Another file first; the sample is opened from there (as from the sidebar).
        let other = folder.appendingPathComponent("other.md")
        try String(repeating: "Some text in another file.\n\n", count: 80).write(to: other, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: other)
        let window = makeWindow(state)
        defer { window.close() }
        window.setContentSize(NSSize(width: 800, height: 650))
        spin(0.3)
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        let lm = try #require(tv.layoutManager)

        // Where each shown table is, at each step, checked against where it really is once everything is laid out.
        var seen: [(step: String, table: Int, y: CGFloat)] = []
        func record(_ step: String) {
            for (i, view) in coordinator.tableViews.enumerated() where !view.isHidden { seen.append((step, i, view.frame.minY)) }
        }
        func scroll(to y: CGFloat, _ step: String) {
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
            tv.display()
            spin(0.2)
            record(step)
        }
        state.open(url)
        for i in 0..<10 { spin(0.05); record("opened +\(i)") }
        #expect(coordinator.tableViews.count >= 2)
        scroll(to: tv.frame.height, "bottom")
        scroll(to: 0, "top")
        scroll(to: tv.frame.height / 2, "middle")
        scroll(to: 0, "top again")

        func checkSeen() throws {
            lm.ensureLayout(for: try #require(tv.textContainer))
            coordinator.syncTableViews(force: false)
            let truth = coordinator.tableViews.map(\.frame.minY)
            for entry in seen {
                #expect(abs(entry.y - truth[entry.table]) < 1, "table \(entry.table) shown at \(entry.y), belongs at \(truth[entry.table]) (\(entry.step))")
            }
            seen = []
        }
        try checkSeen()

        // The text above the tables gets taller without an edit (as when something above is laid out again), and only
        // the start of the text is laid out again: tables can't be placed yet, and must not stay where they were.
        let storage = try #require(tv.textStorage)
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 60), range: NSRange(location: 0, length: 40))
        lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: 60))
        record("text above grew")
        tv.display()
        spin(0.2)
        record("drawn after growing")
        try checkSeen()
    }

    /// The text above a table is laid out again (taller now) without the tables being told: the table is placed again
    /// when the text is drawn, not left showing where it was (over the text above).
    @Test func aTableWhoseLineIsNotLaidOutAgainIsNotLeftWhereItWas() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("long.md")
        let above = (1...40).map { "Paragraph \($0) with a few words in it." }.joined(separator: "\n\n")
        let below = (1...3000).map { "Line \($0) of the long text below the table." }.joined(separator: "\n\n")
        try "\(above)\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n\(below)".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        let lm = try #require(tv.layoutManager)
        let storage = try #require(tv.textStorage)
        spin(0.5)
        let table = try #require(coordinator.tableViews.first)
        // Scroll to the table: it's placed there.
        sv.contentView.scroll(to: NSPoint(x: 0, y: max(table.frame.minY - 100, 0)))
        sv.reflectScrolledClipView(sv.contentView)
        tv.display()
        spin(0.3)
        #expect(!table.isHidden)
        let placedAt = table.frame.minY

        // The first line grows (no edit: no restyle), and only the start of the text is laid out again.
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 80), range: NSRange(location: 0, length: 10))
        lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: 20))
        let truth: CGFloat = {
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: (storage.string as NSString).range(of: "| A").location + 1))
            let glyph = lm.glyphIndexForCharacter(at: (storage.string as NSString).range(of: "| A").location)
            return tv.textContainerOrigin.y + lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
                + TableMetrics.topInset - TableBlockView.topExtent
        }()
        #expect(truth > placedAt + 20) // (it really moved)
        // Nothing tells the tables about this; drawing the text checks them and places them where they belong.
        tv.display()
        spin(0.3)
        #expect(!table.isHidden)
        #expect(abs(table.frame.minY - truth) < 1, "left at \(table.frame.minY), belongs at \(truth)")

        // Scrolled to the top, the table (now below the visible text) isn't left showing anywhere there.
        sv.contentView.scroll(to: .zero)
        sv.reflectScrolledClipView(sv.contentView)
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 120), range: NSRange(location: 0, length: 10))
        tv.display()
        spin(0.3)
        #expect(table.isHidden || !table.frame.intersects(tv.visibleRect))
    }

    /// Undo after deleting in a cell puts the cursor back where it was before deleting (in that cell, even after
    /// moving elsewhere); Redo puts it where it was after.
    @Test func undoInATableCellPutsTheCursorBack() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        try "Before\n\n| A | B |\n|---|---|\n| hello | 2 |\n\nAfter".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        spin(0.5)
        let table = try #require(coordinator.tableViews.first)
        func send(_ action: String) { #expect(window.firstResponder?.tryToPerform(Selector((action)), with: nil) == true); spin(0.3) }

        table.focusCell(row: 1, column: 0) // cursor at the end: "hello|"
        for _ in 0..<3 {
            let cell = try #require(window.firstResponder as? NSTextView)
            cell.deleteBackward(nil)
            spin(0.1)
        }
        #expect(table.cells[1][0].string == "he")
        table.focusCell(row: 1, column: 1) // somewhere else
        spin(0.6)

        send("undo:")
        let cell = try #require(window.firstResponder as? NSTextView)
        #expect(cell === coordinator.tableViews.first?.cells[1][0])
        #expect(cell.string == "hello")
        #expect(cell.selectedRange() == NSRange(location: 5, length: 0))

        send("redo:")
        let again = try #require(window.firstResponder as? NSTextView)
        #expect(again === coordinator.tableViews.first?.cells[1][0])
        #expect(again.string == "he")
        #expect(again.selectedRange() == NSRange(location: 2, length: 0))
    }

    /// Only one selection at a time: a cell's selection goes when another cell (or the text) gets the cursor.
    @Test func aCellsSelectionGoesWhenAnotherCellIsSelected() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        try "Before\n\n| A | B |\n|---|---|\n| hello | world |\n\nAfter".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        spin(0.5)
        let table = try #require(coordinator.tableViews.first)
        let first = table.cells[1][0], second = table.cells[1][1]
        table.focusCell(row: 1, column: 0)
        first.setSelectedRange(NSRange(location: 0, length: 5))
        table.focusCell(row: 1, column: 1)
        second.setSelectedRange(NSRange(location: 1, length: 3))
        #expect(first.selectedRange().length == 0)
        #expect(second.selectedRange() == NSRange(location: 1, length: 3))
        window.makeFirstResponder(tv)
        #expect(second.selectedRange().length == 0)
        #expect(table.cells[1][0].string == "hello") // the text is untouched
    }

    /// A full-width table spreads over the window (past the text's margins), follows the window's width, and goes
    /// back to the text's width; the choice is kept in the table's comment.
    @Test func aTableCanUseTheFullWindowWidth() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        try "Before\n\n| A | B | C |\n|---|---|---|\n| 1 | 2 | 3 |\n\nAfter".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1400, height: 700))
        spin(0.5)
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        let table = try #require(coordinator.tableViews.first)
        let columnWidth = table.gridWidth
        #expect(columnWidth < tv.bounds.width - 300) // the text column is narrower than the window

        table.toggleFullWidth()
        spin(0.3)
        #expect(tv.string.contains("<!-- typtop: full-width -->\n| A"))
        let wide = try #require(coordinator.tableViews.first)
        let margin = MarkdownTextView.Coordinator.fullWidthMargin
        #expect(abs(wide.gridWidth - (tv.bounds.width - 2 * margin)) < 1)
        #expect(abs(wide.frame.minX + TableBlockView.leftGutter - margin) < 1)
        #expect(!wide.isHidden)

        // A narrower window: the table follows.
        window.setContentSize(NSSize(width: 1200, height: 700))
        spin(0.5)
        #expect(abs(wide.gridWidth - (tv.bounds.width - 2 * margin)) < 1)

        // And back.
        wide.toggleFullWidth()
        spin(0.3)
        #expect(!tv.string.contains("typtop"))
        #expect(abs((coordinator.tableViews.first?.gridWidth ?? 0) - columnWidth) < 1)
    }

    /// Typing in a table at the end of a long, real document (pictures, code, other tables above): the view never
    /// moves away, and follows the table as it grows (new rows, wrapping text), so the line being typed stays in view.
    @Test func typingInATableAtTheEndDoesNotScrollAway() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.2
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("table.md")
        // A real document above the table: headings, lists, code, pictures (their heights aren't all alike).
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/great readmes/README.md")
        let above = try String(contentsOf: sample, encoding: .utf8)
        try "\(above)\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |".write(to: url, atomically: true, encoding: .utf8)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        spin(0.5)
        // At the bottom, the way you'd get there: the cursor in the text above, then scroll down.
        window.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)) // the very end, after the table
        spin(0.3)
        sv.contentView.scroll(to: NSPoint(x: 0, y: max(tv.frame.height - sv.contentView.bounds.height, 0)))
        sv.reflectScrolledClipView(sv.contentView)
        tv.display()
        spin(0.3)
        let table = try #require(coordinator.tableViews.last) // the one at the end
        table.focusCell(row: 2, column: 1)
        let start = sv.contentView.bounds.origin.y
        var log: [String] = []
        for word in ["typing", " in", " the", " last", " cell", " of", " the", " table", " at", " the", " end"] {
            let cell = try #require(window.firstResponder as? NSTextView)
            cell.insertText(word, replacementRange: cell.selectedRange())
            spin(0.15)
            let y = sv.contentView.bounds.origin.y
            log.append("\(word): \(y)")
        }
        // New rows at the end: Tab in the last cell, Return, and typing in them.
        for command in [#selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertNewline(_:))] {
            let cell = try #require(window.firstResponder as? NSTextView)
            cell.doCommand(by: command)
            spin(0.2)
            do {
                let now = try #require(window.firstResponder as? NSTextView)
                let inClip = sv.contentView.convert(now.bounds, from: now)
                #expect(sv.contentView.bounds.contains(inClip), "the new row is out of view")
            }
            for word in ["more", " text", " in", " a", " new", " row", " that", " wraps", " over", " several", " lines", " of", " the", " cell"] {
                let now = try #require(window.firstResponder as? NSTextView, "lost the cursor: \(log)")
                now.insertText(word, replacementRange: now.selectedRange())
                spin(0.1)
                // The cursor: where its line is, in what the window shows.
                let lm = now.layoutManager!
                let glyph = lm.glyphIndexForCharacter(at: max(now.selectedRange().location - 1, 0))
                var line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                line.origin.y += now.textContainerOrigin.y
                let caret = sv.contentView.convert(line, from: now)
                log.append("\(word): scroll \(sv.contentView.bounds.origin.y) caret \(caret.minY)-\(caret.maxY) visible to \(sv.contentView.bounds.maxY)")
                #expect(sv.contentView.bounds.contains(caret), "the cursor went out of view at \(word.debugDescription): \(log.last!)")
            }
        }
        spin(0.8) // auto-save, the idle restyle
        let end = sv.contentView.bounds.origin.y
        let cell = try #require(window.firstResponder as? NSTextView)
        let caretInClip = sv.contentView.convert(cell.bounds, from: cell)
        #expect(sv.contentView.bounds.intersects(caretInClip), "the cell is out of view: \(log)")
        #expect(end >= start - 1, "scrolled up from \(start) to \(end)")
    }

    /// At the top of a tall (full-width) table (the last one in `Color Palette.md`), typing in a cell keeps the view
    /// exactly where it is. (Each key press
    /// restyles the whole text, which made the layout start over: the view was pushed up to the guessed, shorter
    /// height and came back only roughly, now and then far down.)
    @Test func typingASpaceAtTheTopOfATallTableStaysPut() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.2
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Color Palette.md")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Color Palette.md")
        try FileManager.default.copyItem(at: source, to: url)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1300, height: 700))
        spin(0.5)
        let sv = try #require(scrollView(in: window.contentView!))
        let tv = try #require(sv.documentView as? LiveTextView)
        let coordinator = try #require(tv.delegate as? MarkdownTextView.Coordinator)
        let table = try #require(coordinator.tableViews.last)
        // The document's own cursor at the very end (the table is the last thing in the file).
        window.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        spin(0.3)
        // The top of the table near the top of the window.
        var steps: [String] = ["opened: y \(sv.contentView.bounds.origin.y) docH \(tv.frame.height) tableY \(table.frame.minY)"]
        sv.contentView.scroll(to: NSPoint(x: 0, y: table.frame.minY))
        sv.reflectScrolledClipView(sv.contentView)
        steps.append("scrolled: y \(sv.contentView.bounds.origin.y) docH \(tv.frame.height)")
        tv.display()
        steps.append("drawn: y \(sv.contentView.bounds.origin.y) docH \(tv.frame.height) tableY \(table.frame.minY)")
        spin(0.3)
        // Again, now that the text there is laid out (the first scroll found it shorter than it is).
        sv.contentView.scroll(to: NSPoint(x: 0, y: table.frame.minY))
        sv.reflectScrolledClipView(sv.contentView)
        tv.display()
        spin(0.3)
        steps.append("scrolled again: y \(sv.contentView.bounds.origin.y) docH \(tv.frame.height) tableY \(table.frame.minY)")
        let scrolledTo = sv.contentView.bounds.origin.y
        let cell = try #require(coordinator.tableViews.last?.cells[2][3])
        // (In the middle of the cell's text, after its first colon: the file's wording may change.)
        let after = (cell.string as NSString).range(of: ":")
        try #require(after.location != NSNotFound)
        coordinator.tableViews.last?.focusCell(row: 2, column: 3, selection: NSRange(location: NSMaxRange(after), length: 0))
        spin(0.2)
        let start = sv.contentView.bounds.origin.y
        #expect(abs(start - scrolledTo) < 40, "putting the cursor in the cell scrolled from \(scrolledTo) to \(start) (table at \(table.frame.minY), cell at \(sv.contentView.convert(cell.bounds, from: cell).minY))")
        var log: [String] = ["start: y \(start) docH \(tv.frame.height) tableY \(table.frame.minY) tableH \(table.frame.height)"]
        window.makeKeyAndOrderFront(nil)
        if let now = window.firstResponder as? NSTextView {
            now.isContinuousSpellCheckingEnabled = true
            now.isAutomaticSpellingCorrectionEnabled = true
            now.isGrammarCheckingEnabled = true
        }
        for ch in Array(" 1px solid teh border ").map(String.init) {
            let now = try #require(window.firstResponder as? NSTextView)
            // A real key press (the way typing arrives), not text inserted directly.
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, characters: ch,
                                                      charactersIgnoringModifiers: ch, isARepeat: false, keyCode: ch == " " ? 49 : 0))
            now.keyDown(with: event)
            for t in 0..<3 {
                spin(0.1)
                #expect(abs(sv.contentView.bounds.origin.y - start) < 1, "moved after \(ch.debugDescription)")
                log.append("\(ch.debugDescription)+\(t): y \(sv.contentView.bounds.origin.y) docH \(tv.frame.height) clipH \(sv.contentView.bounds.height) tableY \(coordinator.tableViews.last?.frame.minY ?? -1) tableH \(coordinator.tableViews.last?.frame.height ?? -1)") }
        }
        spin(0.8)
        log.append("end: \(sv.contentView.bounds.origin.y)")
        #expect(abs(sv.contentView.bounds.origin.y - start) < 1, "jumped from \(start): \(log)")
    }

    /// Adding rows to tables, then Source view and back: the layout always matches the text (out of step, a heading's
    /// letters were drawn out of place and drawing later read past the end of the text, which crashed).
    @Test func addingRowsKeepsTheLayoutInStepWithTheText() throws {
        let state = AppState(defaults: UserDefaults(suiteName: "WindowScrollTests-\(UUID().uuidString)")!)
        state.autosaveDelay = 0.2
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Color Palette.md")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowScrollTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Color Palette.md")
        try FileManager.default.copyItem(at: source, to: url)
        state.document = try MarkdownDocument.load(from: url)
        let window = makeWindow(state)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1300, height: 700))
        spin(0.5)
        let sv = try #require(scrollView(in: window.contentView!))
        func textView() throws -> LiveTextView { try #require(scrollView(in: window.contentView!)?.documentView as? LiveTextView) }
        _ = sv

        func check(_ step: String) throws {
            let tv = try textView()
            let lm = try #require(tv.layoutManager)
            let length = (tv.string as NSString).length
            // Glyphs for every character and no more; each glyph's character inside the text.
            let all = lm.characterRange(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs), actualGlyphRange: nil)
            #expect(NSMaxRange(all) == length, "\(step): glyphs cover \(all), text is \(length)")
            // The layout equals a fresh layout of the same text: positions of each line's first glyph.
            lm.ensureLayout(for: tv.textContainer!)
            var positions: [CGFloat] = []
            var i = 0
            let ns = tv.string as NSString
            while i < ns.length {
                let line = ns.lineRange(for: NSRange(location: i, length: 0))
                positions.append(lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: line.location), effectiveRange: nil).minY)
                i = NSMaxRange(line)
            }
            lm.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length), actualCharacterRange: nil)
            lm.invalidateGlyphs(forCharacterRange: NSRange(location: 0, length: length), changeInLength: 0, actualCharacterRange: nil)
            lm.ensureLayout(for: tv.textContainer!)
            var fresh: [CGFloat] = []
            i = 0
            while i < ns.length {
                let line = ns.lineRange(for: NSRange(location: i, length: 0))
                fresh.append(lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: line.location), effectiveRange: nil).minY)
                i = NSMaxRange(line)
            }
            let differing = zip(positions, fresh).enumerated().filter { abs($1.0 - $1.1) > 0.5 }.map { "line \($0.offset): \($0.element.0) vs \($0.element.1)" }
            #expect(differing.isEmpty, "\(step): layout out of step with the text: \(differing.prefix(5))")
            tv.display()
        }

        try check("opened")
        let coordinator = try #require(try textView().delegate as? MarkdownTextView.Coordinator)
        for t in 0..<coordinator.tableViews.count {
            guard t < coordinator.tableViews.count else { break }
            let table = coordinator.tableViews[t]
            // Add a row with Tab in the last cell, and one with the + below the table.
            table.focusCell(row: table.model.rowCount - 1, column: table.model.columnCount - 1)
            spin(0.1)
            (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertTab(_:)))
            spin(0.2)
            (window.firstResponder as? NSTextView)?.insertText("new", replacementRange: (window.firstResponder as? NSTextView)?.selectedRange() ?? NSRange())
            spin(0.2)
            coordinator.tableViews[t].addRow(at: coordinator.tableViews[t].model.rowCount)
            spin(0.3)
            try check("rows added to table \(t)")
        }
        state.mode = .source
        spin(0.5)
        try check("source view")
        state.mode = .formatted
        spin(0.5)
        try check("back to formatted")
    }
}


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

        for mode in [ViewMode.source, .formatted, .preview, .source, .formatted] {
            state.mode = mode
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

        for mode in [ViewMode.source, .preview, .formatted] {
            state.mode = mode
            spin()
            let line = try #require(coordinator.anchorLine(in: sv))
            #expect(abs(line - 87.25) < 0.05, "after switching to \(mode)")
        }
    }
}

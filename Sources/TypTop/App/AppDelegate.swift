import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = AppState.shared
    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        showMainWindow()
        NSApp.activate()

        // Keep the window chrome (title, proxy icon, "edited" dot) in sync with the document.
        state.$document
            .receive(on: RunLoop.main)
            .sink { [weak self] doc in self?.syncWindow(with: doc) }
            .store(in: &cancellables)
    }

    /// Called when the user double-clicks a Markdown file in Finder (or uses "Open With").
    func application(_ application: NSApplication, open urls: [URL]) {
        showMainWindow()
        if let url = urls.last { state.open(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        state.reloadIfChangedOnDisk()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        state.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Window

    private func showMainWindow() {
        if window == nil {
            let hosting = NSHostingController(rootView: ContentView(state: state, recents: state.recents))
            hosting.sceneBridgingOptions = [.toolbars, .title]

            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 1100, height: 760))
            window.minSize = NSSize(width: 600, height: 400)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("TypTopMainWindow")
            if window.frame.origin == .zero { window.center() }
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
    }

    private func syncWindow(with doc: MarkdownDocument?) {
        guard let window else { return }
        window.representedURL = doc?.url
        window.isDocumentEdited = doc?.isDirty ?? false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        state.confirmDiscardChanges()
    }

    // MARK: - Menu actions

    @objc func newDocument(_ sender: Any?) { showMainWindow(); state.newDocument() }
    @objc func openDocument(_ sender: Any?) { showMainWindow(); state.showOpenPanel() }
    @objc func addSidebarFolder(_ sender: Any?) { showMainWindow(); state.showAddFolderPanel() }
    @objc func saveDocument(_ sender: Any?) { state.save() }
    @objc func saveDocumentAs(_ sender: Any?) { state.saveAs() }
    @objc func revertDocumentToSaved(_ sender: Any?) { state.revert() }
    @objc func toggleAutosave(_ sender: Any?) { state.autosaveEnabled.toggle() }
    @objc func showFormattedMode(_ sender: Any?) { state.mode = .formatted }
    @objc func showSourceMode(_ sender: Any?) { state.mode = .source }
    @objc func toggleEditingLock(_ sender: Any?) { state.isLocked.toggle() }
    @objc func makeDefaultMarkdownApp(_ sender: Any?) { DefaultAppRegistration.makeDefault() }
    @objc func clearRecents(_ sender: Any?) { state.recents.clear() }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(saveDocument(_:)):
            // Only when there's something to save: unsaved edits, or a document with no file yet.
            guard let doc = state.document else { return false }
            return doc.isDirty || doc.url == nil
        case #selector(saveDocumentAs(_:)):
            return state.document != nil
        case #selector(toggleAutosave(_:)):
            item.state = state.autosaveEnabled ? .on : .off
            return true
        case #selector(revertDocumentToSaved(_:)):
            return state.document?.isDirty == true && state.document?.url != nil
        case #selector(showFormattedMode(_:)):
            item.state = state.mode == .formatted ? .on : .off
            return state.document != nil
        case #selector(showSourceMode(_:)):
            item.state = state.mode == .source ? .on : .off
            return state.document != nil
        case #selector(toggleEditingLock(_:)):
            item.title = state.isLocked ? "Unlock Editing" : "Lock Editing"
            item.state = state.isLocked ? .on : .off
            return state.document != nil && state.mode == .formatted
        case #selector(clearRecents(_:)):
            return !state.recents.urls.isEmpty
        default:
            return true
        }
    }
}

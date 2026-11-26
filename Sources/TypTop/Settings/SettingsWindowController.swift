import AppKit
import SwiftUI

/// The Settings window (TypTop menu → Settings…, ⌘,). One window, reused.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(state: AppState.shared, settings: AppSettings.shared))
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable]
            window.title = "Settings"
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("TypTopSettingsWindow")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

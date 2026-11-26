import AppKit

// Plain AppKit entry point: AppKit owns the window, menus and file-open events,
// SwiftUI draws everything inside the window. This keeps full control over
// document handling (open in place, Save / Save As, default-app behaviour).
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) {
        app.run()
    }
}

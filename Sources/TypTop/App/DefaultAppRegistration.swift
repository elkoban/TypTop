import AppKit
import UniformTypeIdentifiers

/// Registers TypTop as the system default handler for Markdown files.
enum DefaultAppRegistration {
    static let markdownTypes: [UTType] = {
        var types: [UTType] = []
        if let md = UTType("net.daringfireball.markdown") { types.append(md) }
        // On some systems ".md" resolves to a different (or dynamic) identifier; cover that too.
        for ext in ["md", "markdown"] {
            if let t = UTType(filenameExtension: ext), !types.contains(t) { types.append(t) }
        }
        return types
    }()

    @MainActor
    static func makeDefault() {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else {
            alert("TypTop must be run as an app bundle (TypTop.app) to become the default app.\nRun ./build.sh install and launch it from ~/Applications.")
            return
        }
        Task { @MainActor in
            var failures: [String] = []
            for type in markdownTypes {
                do {
                    try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: type)
                } catch {
                    failures.append("\(type.identifier): \(error.localizedDescription)")
                }
            }
            if failures.isEmpty {
                alert("TypTop is now the default app for Markdown files.")
            } else {
                alert("Could not set TypTop as default for:\n" + failures.joined(separator: "\n"))
            }
        }
    }

    @MainActor
    private static func alert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Default Markdown App"
        alert.informativeText = text
        alert.runModal()
    }
}

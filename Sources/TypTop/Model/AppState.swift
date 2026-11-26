import AppKit
import UniformTypeIdentifiers

/// How the current document is shown. Add new modes here (split view, outline, etc.).
enum ViewMode: String, CaseIterable, Identifiable {
    /// Live preview: formatted and editable; syntax appears where the cursor is.
    case formatted
    /// Raw Markdown source.
    case source
    /// Read-only rendered page (full HTML fidelity: tables, images…).
    case preview

    var id: Self { self }
    var title: String {
        switch self {
        case .formatted: "Formatted"
        case .source: "Source"
        case .preview: "Preview"
        }
    }
    var symbol: String {
        switch self {
        case .formatted: "textformat"
        case .source: "chevron.left.forwardslash.chevron.right"
        case .preview: "eye"
        }
    }
}

/// Central app state: the open document, view mode, and recent files.
/// All file actions (new/open/save/save as) go through here.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var document: MarkdownDocument?
    @Published var mode: ViewMode = .formatted
    let recents = RecentFiles()
    /// Reading position shared by the views, so switching mode keeps the same content at the top.
    let scrollAnchor = ScrollAnchorStore()

    static let markdownType = UTType("net.daringfireball.markdown") ?? .plainText

    // MARK: - Opening

    func newDocument() {
        guard confirmDiscardChanges() else { return }
        document = MarkdownDocument()
        if mode == .preview { mode = .formatted }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.markdownType, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    func open(_ url: URL) {
        let url = url.standardizedFileURL
        if document?.url == url, document?.isDirty == true { return } // already open with edits
        guard document?.url == url || confirmDiscardChanges() else { return }
        do {
            document = try MarkdownDocument.load(from: url) // keeps the current view mode
            recents.add(url)
        } catch {
            showError("Couldn’t open “\(url.lastPathComponent)”.", error)
            if !FileManager.default.fileExists(atPath: url.path) { recents.remove(url) }
        }
    }

    /// Picks up changes made to the open file by other apps (only when we have no unsaved edits).
    func reloadIfChangedOnDisk() {
        guard let doc = document, let url = doc.url, !doc.isDirty,
              let date = MarkdownDocument.modificationDate(of: url),
              date != doc.fileModificationDate,
              var fresh = try? MarkdownDocument.load(from: url) else { return }
        fresh.id = doc.id // same document, new contents: keep cursor/scroll context
        document = fresh
        recents.noteModified(url)
    }

    // MARK: - Saving

    @discardableResult
    func save() -> Bool {
        guard var doc = document else { return false }
        guard let url = doc.url else { return saveAs() }
        do {
            try doc.write(to: url)
            document = doc
            recents.noteModified(url)
            return true
        } catch {
            showError("Couldn’t save “\(url.lastPathComponent)”.", error)
            return false
        }
    }

    @discardableResult
    func saveAs() -> Bool {
        guard var doc = document else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.markdownType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = doc.url?.lastPathComponent ?? "Untitled.md"
        if let dir = doc.url?.deletingLastPathComponent() { panel.directoryURL = dir }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            let oldURL = doc.url
            try doc.write(to: url)
            document = doc
            if let oldURL { recents.replace(oldURL, with: url) } else { recents.add(url); recents.noteModified(url) }
            return true
        } catch {
            showError("Couldn’t save “\(url.lastPathComponent)”.", error)
            return false
        }
    }

    func revert() {
        guard let doc = document, let url = doc.url, var fresh = try? MarkdownDocument.load(from: url) else { return }
        fresh.id = doc.id
        document = fresh
    }

    /// Asks the user what to do with unsaved changes. Returns `true` if it's OK to continue.
    func confirmDiscardChanges() -> Bool {
        guard let doc = document, doc.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(doc.displayName)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    private func showError(_ message: String, _ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

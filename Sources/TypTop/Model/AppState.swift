import AppKit
import UniformTypeIdentifiers

/// How the current document is shown. Add new modes here (split view, outline, etc.).
enum ViewMode: String, CaseIterable, Identifiable {
    /// Live preview: formatted and editable; syntax appears where the cursor is.
    case formatted
    /// Raw Markdown source.
    case source

    var id: Self { self }
    var title: String {
        switch self {
        case .formatted: "Formatted"
        case .source: "Source"
        }
    }
    var symbol: String {
        switch self {
        case .formatted: "doc.richtext"
        case .source: "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// Central app state: the open document, view mode, and recent files.
/// All file actions (new/open/save/save as) go through here.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var document: MarkdownDocument? {
        didSet { scheduleAutosave() }
    }
    @Published var mode: ViewMode = .formatted
    /// Preview: the Formatted view locked, so nothing can be edited and syntax is never shown.
    /// Only applies to Formatted; Source is always editable.
    @Published var isLocked = false
    /// Whether the editor currently refuses edits.
    var isReadOnly: Bool { mode == .formatted && isLocked }
    let recents: RecentFiles
    /// Folders pinned to the sidebar, listing the Markdown files inside them.
    let folders: SidebarFolders

    /// Save edits to the file automatically, shortly after typing stops (untitled documents excluded).
    @Published var autosaveEnabled: Bool {
        didSet {
            defaults.set(autosaveEnabled, forKey: Self.autosaveKey)
            scheduleAutosave()
        }
    }
    /// Pause after the last edit before auto-saving.
    var autosaveDelay: TimeInterval = 1.0

    private let defaults: UserDefaults
    private static let autosaveKey = "autosaveEnabled"
    private var autosaveTimer: Timer?
    /// Document whose last auto-save failed; it isn't reported again until a save succeeds.
    private var autosaveFailedFor: UUID?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recents = RecentFiles(defaults: defaults)
        folders = SidebarFolders(defaults: defaults)
        autosaveEnabled = defaults.object(forKey: Self.autosaveKey) as? Bool ?? true
    }

    static let markdownType = UTType("net.daringfireball.markdown") ?? .plainText

    // MARK: - Opening

    func newDocument() {
        guard confirmDiscardChanges() else { return }
        document = MarkdownDocument()
        isLocked = false // a new document is there to be typed in
    }

    func showAddFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Sidebar"
        panel.message = "Markdown files in the folder (and its subfolders) will be listed in the sidebar."
        if panel.runModal() == .OK {
            panel.urls.forEach(folders.add)
        }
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

    // MARK: - Auto-save

    private func scheduleAutosave() {
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        guard autosaveEnabled, let doc = document, doc.isDirty, doc.url != nil else { return }
        let id = doc.id
        let timer = Timer(timeInterval: autosaveDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosave(documentID: id) }
        }
        RunLoop.main.add(timer, forMode: .common) // .common: also while scrolling or in menus
        autosaveTimer = timer
    }

    /// Writes pending edits now, if auto-save is on and the document has a file. Returns `true`
    /// if nothing is left unsaved afterwards.
    @discardableResult
    func autosaveNow() -> Bool {
        guard let doc = document else { return true }
        autosave(documentID: doc.id)
        return document?.isDirty != true
    }

    private func autosave(documentID: UUID) {
        guard autosaveEnabled, var doc = document, doc.id == documentID, doc.isDirty,
              let url = doc.url else { return }
        do {
            try doc.write(to: url)
            document = doc
            recents.noteModified(url)
            autosaveFailedFor = nil
        } catch {
            // Don't nag on every keystroke: report once, keep the edits, retry on the next change.
            guard autosaveFailedFor != doc.id else { return }
            autosaveFailedFor = doc.id
            showError("Couldn’t auto-save “\(url.lastPathComponent)”.", error)
        }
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
            autosaveFailedFor = nil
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
    /// With auto-save on, a document that has a file is just saved instead.
    func confirmDiscardChanges() -> Bool {
        guard let doc = document, doc.isDirty else { return true }
        if autosaveEnabled, doc.url != nil, autosaveNow() { return true }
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

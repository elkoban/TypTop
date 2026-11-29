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
        didSet {
            scheduleAutosave()
            watchOpenFile()
        }
    }
    @Published var mode: ViewMode = .formatted
    /// Preview: the Formatted view locked, so nothing can be edited and syntax is never shown.
    /// Only applies to Formatted; Source is always editable.
    @Published var isLocked = false
    /// Whether the editor currently refuses edits.
    var isReadOnly: Bool { mode == .formatted && isLocked }
    let recents: RecentFiles
    /// Files bookmarked in the sidebar.
    let bookmarks: Bookmarks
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
    /// The default folder File > New creates its files in.
    var newDocumentsFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/TypTop", isDirectory: true)
    /// A folder the user chose for new files instead (Settings > General). Kept when auto-save is turned off, so turning it
    /// on again brings it back; `nil` means the default folder. It is followed when moved or renamed (like the files in the
    /// recents): see `refreshNewDocumentsFolder`.
    @Published var customNewDocumentsFolder: URL? {
        didSet {
            defaults.set(customNewDocumentsFolder?.path, forKey: Self.newFolderKey)
            if let url = customNewDocumentsFolder { newFolderTrail.remember(url) } else { newFolderTrail.forgetAll() }
            refreshNewDocumentsFolder()
        }
    }
    /// The chosen folder is gone (deleted, or its disk isn't there): new documents go to the default folder meanwhile.
    @Published private(set) var customFolderIsMissing = false
    private var newFolderTrail: FileTrail

    /// Looks for the chosen folder where it was, or where it was moved or renamed to (and then remembers the new place).
    /// Returns where it is, or `nil` if it is gone.
    @discardableResult
    func refreshNewDocumentsFolder() -> URL? {
        guard let custom = customNewDocumentsFolder else { customFolderIsMissing = false; return nil }
        guard let found = newFolderTrail.locate([custom]).first else {
            customFolderIsMissing = true
            return nil
        }
        customFolderIsMissing = false
        if found.standardizedFileURL != custom.standardizedFileURL { customNewDocumentsFolder = found } // (a move or rename)
        return found
    }

    /// Where File > New creates its files now: the chosen folder while auto-save is on and the folder is there, otherwise the
    /// default folder.
    var folderForNewDocuments: URL {
        guard autosaveEnabled, customNewDocumentsFolder != nil, let found = refreshNewDocumentsFolder() else { return newDocumentsFolder }
        return found
    }
    /// The file File > New created most recently. If it's still empty when the user leaves it, it is deleted.
    private(set) var createdNewFile: URL?
    func forgetCreatedNewFile() { createdNewFile = nil }

    private let defaults: UserDefaults
    private static let autosaveKey = "autosaveEnabled"
    private static let newFolderKey = "newDocumentsFolderPath"
    private static let includeSubfoldersKey = "addFolderIncludesSubfolders"
    private var autosaveTimer: Timer?
    /// Document whose last auto-save failed; it isn't reported again until a save succeeds.
    private var autosaveFailedFor: UUID?

    /// A short message the window shows for a moment (another app changed the file, say).
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let symbol: String
    }
    @Published var notice: Notice?

    func showNotice(_ text: String, symbol: String) { notice = Notice(text: text, symbol: symbol) }

    // Changes other apps make to the open file (see `DiskChanges.swift`).
    var isHandlingDiskChange = false
    var openFileWatcher: FolderWatcher?
    var watchedFolder: URL?
    /// Asks which version to keep when the file changed on disk and there are unsaved edits. Replaceable for tests.
    var askAboutConflict: (MarkdownDocument) -> ConflictChoice = AppState.askAboutConflict
    /// Asks what to do when the open file was deleted or moved. Replaceable for tests.
    var askAboutMissingFile: (MarkdownDocument) -> MissingFileChoice = AppState.askAboutMissingFile

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recents = RecentFiles(defaults: defaults)
        bookmarks = Bookmarks(defaults: defaults)
        newFolderTrail = FileTrail(defaults: defaults, key: "newDocumentsFolderTrail")
        folders = SidebarFolders(defaults: defaults)
        autosaveEnabled = defaults.object(forKey: Self.autosaveKey) as? Bool ?? true
        customNewDocumentsFolder = defaults.string(forKey: Self.newFolderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
        refreshNewDocumentsFolder() // (didSet doesn't run in an initializer)
    }

    static let markdownType = UTType("net.daringfireball.markdown") ?? .plainText

    // MARK: - Opening

    /// Creates an empty "Untitled" file in `folderForNewDocuments` and opens it. If the user leaves it
    /// without writing anything, it's deleted again (see `leaveDocument`).
    /// With `folder`, the file is created there (a pinned sidebar folder) instead of in `newDocumentsFolder`.
    func newDocument(in folder: URL? = nil) {
        guard leaveDocument() else { return }
        isLocked = false // a new document is there to be typed in
        do {
            let url = try Self.createUntitledFile(in: folder ?? folderForNewDocuments)
            createdNewFile = url
            document = MarkdownDocument(url: url, text: "")
            recents.add(url)
        } catch {
            document = MarkdownDocument() // couldn't create the file: fall back to an in-memory document
        }
    }

    /// Creates `Untitled.md` (or `Untitled 2.md`, …) in `folder`, creating the folder if needed.
    static func createUntitledFile(in folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 1... {
            let url = folder.appendingPathComponent(n == 1 ? "Untitled.md" : "Untitled \(n).md").standardizedFileURL
            // createFile with no existing file check would overwrite; only take a free name.
            if !fm.fileExists(atPath: url.path) {
                guard fm.createFile(atPath: url.path, contents: Data()) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
                }
                return url
            }
        }
        fatalError("unreachable")
    }

    /// Call before the open document is replaced or the app quits. Handles unsaved changes (returns
    /// `false` if the user cancels) and deletes the file File > New created if it's still empty.
    @discardableResult
    func leaveDocument() -> Bool {
        guard confirmDiscardChanges() else { return false }
        removeUntouchedNewFile()
        return true
    }

    /// The window is closing. Unsaved changes are dealt with as when leaving a document, and a new file left empty
    /// is removed, as it is when switching files or quitting. That document is then closed too, so the window
    /// doesn't come back showing a file that's gone. Any other document stays open for when the window returns.
    func windowWillClose() -> Bool {
        guard confirmDiscardChanges() else { return false }
        if removeUntouchedNewFile() { document = nil }
        return true
    }

    /// Removes the file File > New made if it's still empty. Returns whether it did.
    @discardableResult
    private func removeUntouchedNewFile() -> Bool {
        guard let url = createdNewFile, document?.url == url else { return false }
        createdNewFile = nil
        let onDisk = (try? Data(contentsOf: url)) ?? Data([1])
        guard onDisk.isEmpty, document?.text.isEmpty == true else { return false } // something was written: keep it
        try? FileManager.default.removeItem(at: url)
        recents.remove(url)
        bookmarks.remove(url)
        return true
    }

    /// Asks for the folder new files are created in (Settings > General).
    func chooseNewDocumentsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = customNewDocumentsFolder ?? newDocumentsFolder
        panel.prompt = "Choose"
        panel.message = "New documents will be created in this folder."
        if panel.runModal() == .OK, let url = panel.url { customNewDocumentsFolder = url.standardizedFileURL }
    }

    func showAddFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Sidebar"
        panel.message = "The folder’s Markdown files will be listed in the sidebar."
        // Whether to list the subfolders (and theirs) too. The last choice is offered again next time.
        let includeSubfolders = NSButton(checkboxWithTitle: "Include subfolders", target: nil, action: nil)
        includeSubfolders.state = defaults.object(forKey: Self.includeSubfoldersKey) as? Bool ?? true ? .on : .off
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: includeSubfolders.fittingSize.width + 40, height: includeSubfolders.fittingSize.height + 20))
        includeSubfolders.frame.origin = NSPoint(x: 20, y: 10)
        accessory.addSubview(includeSubfolders)
        panel.accessoryView = accessory
        panel.isAccessoryViewDisclosed = true
        if panel.runModal() == .OK {
            let include = includeSubfolders.state == .on
            defaults.set(include, forKey: Self.includeSubfoldersKey)
            for url in panel.urls { folders.add(url, includingSubfolders: include) }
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
        guard document?.url == url || leaveDocument() else { return }
        do {
            document = try MarkdownDocument.load(from: url) // keeps the current view mode
            recents.add(url)
        } catch {
            showError("Couldn’t open “\(url.lastPathComponent)”.", error)
            if !FileManager.default.fileExists(atPath: url.path) { recents.remove(url) }
        }
    }

    /// Picks up changes made to the open file by other apps (see `checkOpenFile`).
    func reloadIfChangedOnDisk() {
        checkOpenFile()
        relocateListedFiles()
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
        guard autosaveEnabled, !isHandlingDiskChange, let current = document, current.id == documentID, current.isDirty,
              current.url != nil else { return }
        // Another app changed the file first: never write over that unnoticed.
        guard mayWriteOpenFile(), var doc = document, doc.id == documentID, doc.isDirty, let url = doc.url else { return }
        do {
            try doc.write(to: url)
            document = doc
            recents.noteModified(url)
            bookmarks.noteSaved(url)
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
        guard let current = document else { return false }
        guard current.url != nil else { return saveAs() }
        // Another app changed the file first: never write over that unnoticed (the question takes care of it).
        guard mayWriteOpenFile() else { return document?.isDirty == false }
        guard var doc = document, let url = doc.url else { return false }
        do {
            try doc.write(to: url)
            document = doc
            recents.noteModified(url)
            bookmarks.noteSaved(url)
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
            if let oldURL { bookmarks.replace(oldURL, with: url) }
            // Saving the file File > New made under a real name moves it, rather than leaving an Untitled copy.
            if let oldURL, oldURL == createdNewFile, oldURL != url.standardizedFileURL {
                try? FileManager.default.removeItem(at: oldURL)
                createdNewFile = nil
            }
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

    func presentError(_ message: String, _ error: Error) { showError(message, error) }

    private func showError(_ message: String, _ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

import AppKit

/// What another app may have done to the open file since TypTop last read or wrote it.
enum DiskChange: Equatable {
    case none
    /// The file now holds other text.
    case changed(String)
    /// The file isn't there any more (deleted, or moved or renamed by another app).
    case missing
}

/// The user's answer when the file changed on disk while there were unsaved edits.
enum ConflictChoice { case keepMine, useDisk }
/// The user's answer when the open file was deleted or moved.
enum MissingFileChoice { case saveAgain, close }

/// Changes made to the open file by other apps. TypTop never writes over them unnoticed: it loads them when there's
/// nothing unsaved, and asks which version to keep when there is. The file is watched while it's open, so this
/// happens within a moment, also while TypTop is the app in front.
extension AppState {
    /// Compares the file on disk with what TypTop last read or wrote.
    func diskChange(for doc: MarkdownDocument) -> DiskChange {
        guard let url = doc.url else { return .none }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let date = MarkdownDocument.modificationDate(of: url)
        guard date != doc.fileModificationDate else { return .none }
        guard let fresh = try? MarkdownDocument.load(from: url) else { return .none }
        // Touched but not changed (or changed back): nothing to do but remember the new date.
        return fresh.text == doc.savedText ? .none : .changed(fresh.text)
    }

    /// Looks at the open file and acts on what another app did to it: loads a change when nothing is unsaved, asks
    /// when something is, and asks what to do when the file is gone.
    func checkOpenFile() {
        guard !isHandlingDiskChange, var doc = document, let url = doc.url else { return }
        switch diskChange(for: doc) {
        case .none:
            // Remember a new date for a file that was only touched, so it isn't read again every time.
            let date = MarkdownDocument.modificationDate(of: url)
            if date != doc.fileModificationDate, FileManager.default.fileExists(atPath: url.path) {
                doc.fileModificationDate = date
                doc.fileBookmark = FileTrail.bookmark(for: url)
                document = doc
            }
        case .changed(let text):
            if doc.isDirty {
                resolve(conflictWith: text)
            } else {
                load(diskText: text)
            }
        case .missing:
            if followMovedFile() { checkOpenFile() } else { resolveMissingFile() }
        }
    }

    /// Before writing the open document to its file: deals with changes another app made first. Returns whether to
    /// go on and write (false: the disk's version was loaded, or the document was closed).
    func mayWriteOpenFile() -> Bool {
        guard !isHandlingDiskChange, let doc = document, doc.url != nil else { return true }
        switch diskChange(for: doc) {
        case .none: return true
        case .changed(let text): return resolve(conflictWith: text)
        case .missing: return followMovedFile() ? mayWriteOpenFile() : resolveMissingFile()
        }
    }

    /// The text on disk replaces the document's (keeping its identity, so the cursor and scroll position stay), and
    /// a notice says so: the text changed without the user doing anything.
    private func load(diskText text: String) {
        guard var doc = document, let url = doc.url else { return }
        doc.text = text
        doc.savedText = text
        doc.fileModificationDate = MarkdownDocument.modificationDate(of: url)
        doc.fileBookmark = FileTrail.bookmark(for: url) // (the other app may have saved a new file in its place)
        document = doc
        recents.noteModified(url)
        bookmarks.noteSaved(url)
        showNotice("Updated with changes from another app", symbol: "arrow.triangle.2.circlepath")
    }

    /// Both changed: asks which version to keep. Returns true when the user keeps theirs (it is then written).
    @discardableResult
    private func resolve(conflictWith diskText: String) -> Bool {
        guard let doc = document else { return false }
        isHandlingDiskChange = true
        defer { isHandlingDiskChange = false }
        switch askAboutConflict(doc) {
        case .keepMine:
            guard var mine = document, let url = mine.url else { return false }
            do {
                try mine.write(to: url)
                document = mine
                recents.noteModified(url)
                bookmarks.noteSaved(url)
            } catch {
                presentError("Couldn’t save “\(url.lastPathComponent)”.", error)
            }
            return false // already written
        case .useDisk:
            load(diskText: diskText)
            return false
        }
    }

    /// The file is gone: asks whether to save it again where it was, or close it. Returns false either way (the
    /// question took care of it).
    @discardableResult
    private func resolveMissingFile() -> Bool {
        guard let doc = document, let url = doc.url else { return false }
        isHandlingDiskChange = true
        defer { isHandlingDiskChange = false }
        switch askAboutMissingFile(doc) {
        case .saveAgain:
            guard var current = document else { return false }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try current.write(to: url)
                document = current
                recents.noteModified(url)
                bookmarks.noteSaved(url)
            } catch {
                presentError("Couldn’t save “\(url.lastPathComponent)”.", error)
            }
        case .close:
            recents.remove(url)
            document = nil
        }
        return false
    }

    /// The open file isn't at its path any more: if it was moved or renamed (and not deleted or put in the Trash),
    /// the document follows it, and so do the recent files and bookmarks. The text, cursor and scroll position stay.
    /// Returns whether the file was found.
    @discardableResult
    func followMovedFile() -> Bool {
        guard var doc = document, let old = doc.url?.standardizedFileURL, let data = doc.fileBookmark,
              let new = FileTrail.resolve(data), new != old else { return false }
        doc.url = new
        doc.fileBookmark = FileTrail.bookmark(for: new) ?? data
        document = doc // (the modification date stays, so a change made along with the move is still noticed)
        recents.rename(old, to: new)
        bookmarks.replace(old, with: new)
        // A new file the user moved somewhere is one they want to keep, even if it's still empty.
        if createdNewFile?.standardizedFileURL == old { forgetCreatedNewFile() }
        if new.deletingLastPathComponent() == old.deletingLastPathComponent() {
            showNotice("Renamed to “\(new.lastPathComponent)”", symbol: "pencil")
        } else {
            showNotice("Moved to “\(new.deletingLastPathComponent().lastPathComponent)”", symbol: "folder")
        }
        return true
    }

    /// Follows moved and renamed files in the recent files and the bookmarks too (when TypTop comes to the front).
    func relocateListedFiles() {
        recents.relocate()
        bookmarks.relocate()
    }

    // MARK: The questions

    static func askAboutConflict(_ doc: MarkdownDocument) -> ConflictChoice {
        let alert = NSAlert()
        alert.messageText = "“\(doc.displayName)” was changed by another app."
        alert.informativeText = "You also have changes that aren’t saved yet. Which version do you want to keep?"
        alert.addButton(withTitle: "Keep My Version")
        alert.addButton(withTitle: "Use the Version on Disk")
        return alert.runModal() == .alertSecondButtonReturn ? .useDisk : .keepMine
    }

    static func askAboutMissingFile(_ doc: MarkdownDocument) -> MissingFileChoice {
        let alert = NSAlert()
        alert.messageText = "“\(doc.displayName)” was moved or deleted by another app."
        alert.informativeText = "You can save it again where it was, or close it."
        alert.addButton(withTitle: "Save Again")
        alert.addButton(withTitle: "Close")
        return alert.runModal() == .alertSecondButtonReturn ? .close : .saveAgain
    }

    // MARK: Watching the open file

    /// Watches the folder of the open file (other apps often save by writing a new file and renaming it over the
    /// old one, so the file itself can't be watched), and checks the file when anything there changes.
    func watchOpenFile() {
        let folder = document?.url?.deletingLastPathComponent()
        guard folder != watchedFolder else { return }
        watchedFolder = folder
        openFileWatcher = folder.map { FolderWatcher(paths: [$0.path]) { [weak self] in self?.checkOpenFile() } }
    }
}

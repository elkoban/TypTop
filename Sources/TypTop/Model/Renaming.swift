import AppKit

/// Renaming a file from the sidebar: the file on disk, and everything in TypTop that refers to it.
extension AppState {
    enum RenameError: LocalizedError, Equatable {
        case invalidName
        case exists(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .invalidName: "A name can’t be empty or contain “/” or “:”."
            case .exists(let name): "There is already a file named “\(name)” in that folder."
            case .failed(let reason): reason
            }
        }
    }

    /// The file name `typed` gives the file at `url`: the text as typed, trimmed, keeping the file's extension unless
    /// the text ends in a Markdown extension of its own. `nil` when the name can't be used.
    static func fileName(for typed: String, renaming url: URL) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), name != ".", name != ".." else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        if SidebarFolders.markdownExtensions.contains(ext) { return name }
        return url.pathExtension.isEmpty ? name : name + "." + url.pathExtension
    }

    /// Renames the file at `url` to `typed` (see `fileName(for:renaming:)`) and updates the open document, the recent
    /// files and the bookmarks to match. Returns the new location.
    @discardableResult
    func rename(_ url: URL, to typed: String) throws -> URL {
        let url = url.standardizedFileURL
        guard let name = Self.fileName(for: typed, renaming: url) else { throw RenameError.invalidName }
        let target = url.deletingLastPathComponent().appendingPathComponent(name).standardizedFileURL
        guard target != url else { return url }
        let fm = FileManager.default
        // Only the case changes ("notes" → "Notes"): on most Macs that's the same file, so it can't be moved onto
        // "itself" directly; it goes by way of a temporary name.
        let sameFileOtherCase = target.path.lowercased() == url.path.lowercased()
        if !sameFileOtherCase, fm.fileExists(atPath: target.path) { throw RenameError.exists(name) }
        do {
            if sameFileOtherCase {
                let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).renaming")
                try fm.moveItem(at: url, to: temporary)
                try fm.moveItem(at: temporary, to: target)
            } else {
                try fm.moveItem(at: url, to: target)
            }
        } catch {
            throw RenameError.failed(error.localizedDescription)
        }
        // The open document is the same document under a new name: same text, cursor and scroll position.
        if var doc = document, doc.url?.standardizedFileURL == url {
            doc.url = target
            doc.fileModificationDate = MarkdownDocument.modificationDate(of: target)
            document = doc
        }
        // A new file the user names is one they want to keep, even if it's still empty.
        if createdNewFile?.standardizedFileURL == url { forgetCreatedNewFile() }
        recents.rename(url, to: target)
        bookmarks.replace(url, with: target)
        folders.rescan()
        return target
    }

    /// Renames, telling the user (and changing nothing) when the name can't be used. Returns whether it renamed.
    @discardableResult
    func renameFromSidebar(_ url: URL, to typed: String) -> Bool {
        do {
            try rename(url, to: typed)
            return true
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t rename “\(url.lastPathComponent)”."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }
}

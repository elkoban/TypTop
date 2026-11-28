import AppKit

/// Recent files, most recently *modified* first, persisted in UserDefaults as plain file paths.
/// Opening a file adds it to the top if it isn't listed yet; just viewing a listed file doesn't move it.
/// A file moves to the top only when it is edited: saved in TypTop or changed on disk by another app.
/// Files are always referenced by their real path — nothing is copied. A file moved or renamed elsewhere is found
/// again (see `FileTrail`).
@MainActor
final class RecentFiles: ObservableObject {
    @Published private(set) var urls: [URL] = []

    private let defaults: UserDefaults
    private let defaultsKey = "recentFilePaths"
    private let limit = 50
    private var trail: FileTrail

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        trail = FileTrail(defaults: defaults, key: "recentFileBookmarks")
        let paths = defaults.stringArray(forKey: defaultsKey) ?? []
        urls = trail.locate(paths.map { URL(fileURLWithPath: $0) })
        persist()
    }

    /// Follows files that were moved or renamed since they were listed, and drops the ones that are gone.
    func relocate() {
        let found = trail.locate(urls)
        guard found != urls else { return }
        urls = found
        persist()
    }

    /// Records that a file was opened. New files go to the top; files already listed keep their place.
    func add(_ url: URL) {
        let url = url.standardizedFileURL
        if !contains(url) { insertAtTop(url) }
        NSDocumentController.shared.noteNewRecentDocumentURL(url) // Dock menu "recent" list
    }

    /// Records that a file was modified, moving it to the top.
    func noteModified(_ url: URL) {
        let url = url.standardizedFileURL
        urls.removeAll { $0.standardizedFileURL == url }
        insertAtTop(url)
    }

    func remove(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        trail.forget(url)
        persist()
    }

    /// Updates the entry after a "Save As" or rename (which writes the file, so it counts as a modification).
    func replace(_ old: URL, with new: URL) {
        remove(old)
        noteModified(new)
        NSDocumentController.shared.noteNewRecentDocumentURL(new.standardizedFileURL)
    }

    /// The file was renamed or moved (its contents didn't change): the entry follows it, keeping its place.
    func rename(_ old: URL, to new: URL) {
        guard let i = urls.firstIndex(where: { $0.standardizedFileURL == old.standardizedFileURL }) else { return }
        urls[i] = new.standardizedFileURL
        trail.forget(old)
        trail.remember(new)
        persist()
    }

    func clear() {
        urls = []
        trail.forgetAll()
        persist()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    private func contains(_ url: URL) -> Bool {
        urls.contains { $0.standardizedFileURL == url }
    }

    private func insertAtTop(_ url: URL) {
        urls.insert(url, at: 0)
        trail.remember(url) // (after a save too: the file may be a new one at the same path)
        if urls.count > limit {
            urls[limit...].forEach { trail.forget($0) }
            urls.removeLast(urls.count - limit)
        }
        persist()
    }

    private func persist() {
        defaults.set(urls.map(\.path), forKey: defaultsKey)
    }
}

import AppKit

/// Recently viewed files, most recent first, persisted in UserDefaults as plain file paths.
/// Files are always referenced by their real path — nothing is copied.
@MainActor
final class RecentFiles: ObservableObject {
    @Published private(set) var urls: [URL] = []

    private let defaultsKey = "recentFilePaths"
    private let limit = 50

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        urls = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ url: URL) {
        let url = url.standardizedFileURL
        urls.removeAll { $0.standardizedFileURL == url }
        urls.insert(url, at: 0)
        if urls.count > limit { urls.removeLast(urls.count - limit) }
        persist()
        NSDocumentController.shared.noteNewRecentDocumentURL(url) // Dock menu "recent" list
    }

    func remove(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        persist()
    }

    /// Updates the entry after a "Save As" or rename.
    func replace(_ old: URL, with new: URL) {
        remove(old)
        add(new)
    }

    func clear() {
        urls = []
        persist()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    private func persist() {
        UserDefaults.standard.set(urls.map(\.path), forKey: defaultsKey)
    }
}

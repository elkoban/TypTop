import Foundation

/// Files the user bookmarked, in the order they were added, persisted in UserDefaults as plain file paths. Shown at
/// the top of the sidebar while there are any. Files are always referenced by their real path — nothing is copied.
@MainActor
final class Bookmarks: ObservableObject {
    @Published private(set) var urls: [URL] = []

    private let defaults: UserDefaults
    private let defaultsKey = "bookmarkedFilePaths"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        urls = (defaults.stringArray(forKey: defaultsKey) ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func contains(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        return urls.contains { $0.standardizedFileURL == url }
    }

    /// Bookmarks the file, or removes its bookmark.
    func toggle(_ url: URL) {
        if contains(url) { remove(url) } else { add(url) }
    }

    func add(_ url: URL) {
        guard !contains(url) else { return }
        urls.append(url.standardizedFileURL)
        persist()
    }

    func remove(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        persist()
    }

    /// The bookmarked file was saved under another name or place: the bookmark follows it, keeping its position.
    func replace(_ old: URL, with new: URL) {
        guard let i = urls.firstIndex(where: { $0.standardizedFileURL == old.standardizedFileURL }) else { return }
        urls[i] = new.standardizedFileURL
        persist()
    }

    private func persist() {
        defaults.set(urls.map(\.path), forKey: defaultsKey)
    }
}

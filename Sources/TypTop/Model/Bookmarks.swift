import Foundation

/// Files the user bookmarked, in the order they were added, persisted in UserDefaults as plain file paths. Shown at
/// the top of the sidebar while there are any. Files are always referenced by their real path — nothing is copied. A
/// file moved or renamed elsewhere is found again (see `FileTrail`).
@MainActor
final class Bookmarks: ObservableObject {
    @Published private(set) var urls: [URL] = []

    private let defaults: UserDefaults
    private let defaultsKey = "bookmarkedFilePaths"
    private var trail: FileTrail

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        trail = FileTrail(defaults: defaults, key: "bookmarkedFileBookmarks")
        urls = trail.locate((defaults.stringArray(forKey: defaultsKey) ?? []).map { URL(fileURLWithPath: $0) })
        persist()
    }

    /// Follows files that were moved or renamed since they were bookmarked, and drops the ones that are gone.
    func relocate() {
        let found = trail.locate(urls)
        guard found != urls else { return }
        urls = found
        persist()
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
        trail.remember(url)
        persist()
    }

    func remove(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        trail.forget(url)
        persist()
    }

    /// A file was written (saving replaces it with a new one): a bookmark of it is renewed, so it can still be
    /// followed when it moves.
    func noteSaved(_ url: URL) {
        if contains(url) { trail.remember(url) }
    }

    /// The bookmarked file was saved under another name or place: the bookmark follows it, keeping its position.
    func replace(_ old: URL, with new: URL) {
        guard let i = urls.firstIndex(where: { $0.standardizedFileURL == old.standardizedFileURL }) else { return }
        urls[i] = new.standardizedFileURL
        trail.forget(old)
        trail.remember(new)
        persist()
    }

    private func persist() {
        defaults.set(urls.map(\.path), forKey: defaultsKey)
    }
}

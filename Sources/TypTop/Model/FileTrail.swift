import Foundation

/// Finding files again after they were moved or renamed (in Finder, or by another app), even while TypTop was closed.
///
/// A path stops working when the file moves; a bookmark (macOS's reference to the file itself) doesn't, as long as
/// the file stays on the same disk. The path always comes first: while a file is at its path, that's the file (another
/// app may have saved it by replacing it with a new one, which the bookmark wouldn't point to). The bookmark is only
/// asked once the path is empty. A file found in the Trash counts as deleted.
struct FileTrail {
    private var bookmarks: [String: Data]
    private let defaults: UserDefaults
    private let key: String

    /// The bookmarks kept under `key` in `defaults` (by the file's path).
    init(defaults: UserDefaults, key: String) {
        self.defaults = defaults
        self.key = key
        bookmarks = (defaults.dictionary(forKey: key) as? [String: Data]) ?? [:]
    }

    /// Where each file is now, in the same order: at its path, or where it was moved. Files that are gone are left
    /// out. Bookmarks are made afresh for files at their path (so one replaced by another app's save is followed
    /// next time too), and only the listed files' bookmarks are kept.
    mutating func locate(_ urls: [URL]) -> [URL] {
        var kept: [String: Data] = [:]
        var result: [URL] = []
        for url in urls {
            let url = url.standardizedFileURL
            let found: URL?
            if FileManager.default.fileExists(atPath: url.path) {
                found = url
            } else {
                found = bookmarks[url.path].flatMap(Self.resolve)
            }
            guard let found, !result.contains(found) else { continue }
            result.append(found)
            kept[found.path] = Self.bookmark(for: found) ?? bookmarks[url.path]
        }
        bookmarks = kept
        persist()
        return result
    }

    /// Records where a file is now (after it was added, saved or renamed).
    mutating func remember(_ url: URL) {
        let url = url.standardizedFileURL
        guard let data = Self.bookmark(for: url) else { return }
        bookmarks[url.path] = data
        persist()
    }

    mutating func forget(_ url: URL) {
        guard bookmarks.removeValue(forKey: url.standardizedFileURL.path) != nil else { return }
        persist()
    }

    mutating func forgetAll() {
        bookmarks = [:]
        persist()
    }

    private func persist() { defaults.set(bookmarks, forKey: key) }

    // MARK: Bookmarks

    static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Where the file a bookmark refers to is now, if it still exists and isn't in the Trash.
    static func resolve(_ data: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let found = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: found.path), !isInTrash(found) else { return nil }
        return found
    }

    static func isInTrash(_ url: URL) -> Bool {
        let components = url.resolvingSymlinksInPath().pathComponents
        if components.contains(".Trash") || components.contains(".Trashes") { return true }
        if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false) {
            return url.resolvingSymlinksInPath().path.hasPrefix(trash.resolvingSymlinksInPath().path + "/")
        }
        return false
    }
}

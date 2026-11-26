import AppKit
import CoreServices

/// Folders pinned to the sidebar. Each lists every Markdown file inside it (subfolders included),
/// kept up to date as files are added, removed or renamed. Persisted in UserDefaults as plain paths;
/// files are always referenced in place — nothing is copied.
@MainActor
final class SidebarFolders: ObservableObject {
    struct Folder: Identifiable, Equatable {
        let url: URL
        /// Markdown files in the folder and its subfolders, sorted by path.
        var files: [URL]
        /// Whether the folder has been scanned at least once (to tell "empty" from "not loaded yet").
        var isLoaded = false
        var id: URL { url }
        var name: String { FileManager.default.displayName(atPath: url.path) }
    }

    @Published private(set) var folders: [Folder] = []

    nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]
    /// Safety limit, so pinning a huge folder (like the home folder) can't stall the app.
    nonisolated static let fileLimit = 5000

    private let defaults: UserDefaults
    private let defaultsKey = "sidebarFolderPaths"
    private var watcher: FolderWatcher?
    private var scanGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let paths = defaults.stringArray(forKey: defaultsKey) ?? []
        folders = paths.map { Folder(url: URL(fileURLWithPath: $0, isDirectory: true), files: []) }
        foldersChanged(persist: false)
    }

    func add(_ url: URL) {
        let url = url.standardizedFileURL
        guard !folders.contains(where: { $0.url == url }) else { return }
        folders.append(Folder(url: url, files: []))
        foldersChanged()
    }

    func remove(_ url: URL) {
        folders.removeAll { $0.url == url.standardizedFileURL }
        foldersChanged()
    }

    /// Re-reads every folder in the background and publishes the new file lists.
    func rescan() {
        scanGeneration += 1
        let generation = scanGeneration
        let urls = folders.map(\.url)
        Task.detached(priority: .userInitiated) {
            let results = urls.map { ($0, Self.markdownFiles(in: $0)) }
            await MainActor.run { [weak self] in
                guard let self, generation == self.scanGeneration else { return } // a newer scan is coming
                for (url, files) in results {
                    if let i = self.folders.firstIndex(where: { $0.url == url }) {
                        self.folders[i].files = files
                        self.folders[i].isLoaded = true
                    }
                }
            }
        }
    }

    /// All Markdown files under `folder` (hidden files and package contents skipped), sorted by path.
    nonisolated static func markdownFiles(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            guard markdownExtensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            files.append(url.standardizedFileURL)
            if files.count >= fileLimit { break }
        }
        let base = folder.standardizedFileURL.path
        return files.sorted {
            relativePath(of: $0, in: base).localizedStandardCompare(relativePath(of: $1, in: base)) == .orderedAscending
        }
    }

    /// The file's subfolder inside the pinned folder ("" when it's directly inside it).
    nonisolated static func subfolder(of file: URL, in folder: URL) -> String {
        let relative = relativePath(of: file, in: folder.standardizedFileURL.path)
        return (relative as NSString).deletingLastPathComponent
    }

    private nonisolated static func relativePath(of file: URL, in base: String) -> String {
        let path = file.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    private func foldersChanged(persist: Bool = true) {
        if persist { defaults.set(folders.map(\.url.path), forKey: defaultsKey) }
        watcher = folders.isEmpty ? nil : FolderWatcher(paths: folders.map(\.url.path)) { [weak self] in
            self?.rescan()
        }
        rescan()
    }
}

/// Calls `onChange` (on the main actor) when anything changes inside the given folders, recursively.
final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor () -> Void
    private let queue = DispatchQueue(label: "TypTop.FolderWatcher")

    init(paths: [String], onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let onChange = watcher.onChange
            Task { @MainActor in onChange() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        // Wait out a callback that may be running on our queue before the stream (and self) go away.
        queue.sync {}
        FSEventStreamRelease(stream)
    }
}

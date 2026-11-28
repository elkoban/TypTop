import AppKit
import CoreServices

/// A folder's Markdown files, and (when subfolders are included) its subfolders as a tree. Only subfolders with
/// Markdown files somewhere inside them are in it.
struct FolderNode: Equatable, Sendable {
    let url: URL
    /// The Markdown files directly in this folder, sorted by name.
    var files: [URL] = []
    /// Subfolders with Markdown files somewhere inside, sorted by name.
    var children: [FolderNode] = []

    var name: String { url.lastPathComponent }
    /// All the files, this folder's first, then each subfolder's.
    var allFiles: [URL] { files + children.flatMap(\.allFiles) }
    /// This folder and every subfolder in it.
    var allFolders: [FolderNode] { [self] + children.flatMap(\.allFolders) }
}

/// Folders pinned to the sidebar. Each lists the Markdown files directly in it, or, with subfolders included, its
/// whole tree of folders that hold Markdown files. Kept up to date as files are added, removed or renamed. Persisted
/// in UserDefaults; files are always referenced in place — nothing is copied.
@MainActor
final class SidebarFolders: ObservableObject {
    struct Folder: Identifiable, Equatable {
        let url: URL
        /// Whether subfolders (and theirs, all the way down) are listed too.
        var includesSubfolders: Bool
        var tree: FolderNode
        /// Whether the folder has been scanned at least once (to tell "empty" from "not loaded yet").
        var isLoaded = false
        var id: URL { url }
        var name: String { FileManager.default.displayName(atPath: url.path) }
        /// Every listed file, sorted by path.
        var files: [URL] { tree.allFiles }

        init(url: URL, includesSubfolders: Bool) {
            self.url = url
            self.includesSubfolders = includesSubfolders
            tree = FolderNode(url: url)
        }
    }

    @Published private(set) var folders: [Folder] = []

    nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]
    /// Safety limits, so pinning a huge folder (like the home folder) can't stall the app.
    nonisolated static let fileLimit = 5000
    nonisolated static let folderLimit = 20_000

    private let defaults: UserDefaults
    private let defaultsKey = "sidebarFolders"
    /// Before subfolders were a choice: plain paths, all with subfolders.
    private let oldDefaultsKey = "sidebarFolderPaths"
    private var watcher: FolderWatcher?
    private var scanGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.array(forKey: defaultsKey) as? [[String: Any]] {
            folders = saved.compactMap { entry in
                guard let path = entry["path"] as? String else { return nil }
                return Folder(url: URL(fileURLWithPath: path, isDirectory: true), includesSubfolders: entry["subfolders"] as? Bool ?? true)
            }
        } else {
            folders = (defaults.stringArray(forKey: oldDefaultsKey) ?? []).map {
                Folder(url: URL(fileURLWithPath: $0, isDirectory: true), includesSubfolders: true)
            }
        }
        foldersChanged(persist: false)
    }

    func add(_ url: URL, includingSubfolders: Bool = true) {
        let url = url.standardizedFileURL
        guard !folders.contains(where: { $0.url == url }) else { return }
        folders.append(Folder(url: url, includesSubfolders: includingSubfolders))
        foldersChanged()
    }

    func remove(_ url: URL) {
        folders.removeAll { $0.url == url.standardizedFileURL }
        foldersChanged()
    }

    /// Lists a pinned folder's subfolders too, or stops doing so.
    func setIncludesSubfolders(_ include: Bool, for url: URL) {
        guard let i = folders.firstIndex(where: { $0.url == url.standardizedFileURL }), folders[i].includesSubfolders != include else { return }
        folders[i].includesSubfolders = include
        foldersChanged()
    }

    /// Re-reads every folder in the background and publishes what it finds.
    func rescan() {
        scanGeneration += 1
        let generation = scanGeneration
        let wanted = folders.map { ($0.url, $0.includesSubfolders) }
        Task.detached(priority: .userInitiated) {
            let results = wanted.map { url, deep in (url, Self.scan(url, includingSubfolders: deep)) }
            await MainActor.run { [weak self] in
                guard let self, generation == self.scanGeneration else { return } // a newer scan is coming
                for (url, tree) in results {
                    if let i = self.folders.firstIndex(where: { $0.url == url }) {
                        if self.folders[i].tree != tree { self.folders[i].tree = tree }
                        self.folders[i].isLoaded = true
                    }
                }
            }
        }
    }

    /// The Markdown files of `folder`, and with `includingSubfolders`, the tree of its subfolders that hold any.
    /// Hidden items, packages (apps and the like) and symbolic links to folders are skipped.
    nonisolated static func scan(_ folder: URL, includingSubfolders: Bool) -> FolderNode {
        var budget = (files: fileLimit, folders: folderLimit)
        return scan(folder.standardizedFileURL, deep: includingSubfolders, budget: &budget) ?? FolderNode(url: folder.standardizedFileURL)
    }

    private nonisolated static func scan(_ folder: URL, deep: Bool, budget: inout (files: Int, folders: Int)) -> FolderNode? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard budget.folders > 0, let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        budget.folders -= 1
        var node = FolderNode(url: folder)
        var subfolders: [URL] = []
        for item in items {
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isRegularFile == true, markdownExtensions.contains(item.pathExtension.lowercased()) {
                guard budget.files > 0 else { continue }
                budget.files -= 1
                node.files.append(item.standardizedFileURL)
            } else if deep, values.isDirectory == true, values.isPackage != true, values.isSymbolicLink != true {
                subfolders.append(item.standardizedFileURL)
            }
        }
        node.files.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        subfolders.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for sub in subfolders {
            if let child = scan(sub, deep: true, budget: &budget), !child.allFiles.isEmpty { node.children.append(child) }
        }
        return node
    }

    /// All Markdown files under `folder`, subfolders included, sorted by path.
    nonisolated static func markdownFiles(in folder: URL) -> [URL] {
        scan(folder, includingSubfolders: true).allFiles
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
        if persist {
            defaults.set(folders.map { ["path": $0.url.path, "subfolders": $0.includesSubfolders] }, forKey: defaultsKey)
        }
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

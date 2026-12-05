import Foundation
import Testing
@testable import TypTop

@MainActor
@Suite struct SidebarFoldersTests {
    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SidebarFolders-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Notes/Deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        for path in ["b.md", "A.markdown", "image.png", "Notes/c.md", "Notes/Deep/d.MD", ".hidden/secret.md", ".dotfile.md"] {
            try "x".write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        return root.standardizedFileURL
    }

    private func names(_ files: [URL], in folder: URL) -> [String] {
        files.map { String($0.path.dropFirst(folder.path.count + 1)) }
    }

    /// Waits (letting the main actor run) until `condition` holds, for up to `timeout` seconds of this test's own
    /// waiting. Only that counts: while the real-window tests run, the main actor can be busy for a minute at a time,
    /// and a wait measured on the clock ran out before the watcher's change had any chance to arrive.
    private func eventually(_ timeout: Double = 30, _ condition: () -> Bool) async throws -> Bool {
        var waited = 0.0
        var last = Date()
        while !condition() {
            if waited > timeout { return false }
            try await Task.sleep(for: .milliseconds(50))
            waited += min(Date().timeIntervalSince(last), 0.25) // (a longer gap is time the main actor was elsewhere)
            last = Date()
        }
        return true
    }

    @Test func findsMarkdownFilesRecursivelySkippingHiddenAndOthers() throws {
        let folder = try makeFolder()
        let files = SidebarFolders.markdownFiles(in: folder)
        #expect(names(files, in: folder) == ["A.markdown", "b.md", "Notes/c.md", "Notes/Deep/d.MD"])
    }

    @Test func subfolderIsRelativeToThePinnedFolder() throws {
        let folder = try makeFolder()
        #expect(SidebarFolders.subfolder(of: folder.appendingPathComponent("b.md"), in: folder) == "")
        #expect(SidebarFolders.subfolder(of: folder.appendingPathComponent("Notes/Deep/d.MD"), in: folder) == "Notes/Deep")
    }

    @Test func addListsFilesAndIsRemembered() async throws {
        let folder = try makeFolder()
        let defaults = UserDefaults(suiteName: "SidebarFoldersTests-\(UUID().uuidString)")!
        let folders = SidebarFolders(defaults: defaults)
        folders.add(folder)
        folders.add(folder) // no duplicates
        #expect(folders.folders.count == 1)
        #expect(try await eventually { folders.folders.first?.files.count == 4 })

        let reloaded = SidebarFolders(defaults: defaults)
        #expect(reloaded.folders.map(\.url) == [folder])
        reloaded.remove(folder)
        #expect(SidebarFolders(defaults: defaults).folders.isEmpty)
    }

    @Test func picksUpNewAndDeletedFiles() async throws {
        let folder = try makeFolder()
        let folders = SidebarFolders(defaults: UserDefaults(suiteName: "SidebarFoldersTests-\(UUID().uuidString)")!)
        folders.add(folder)
        #expect(try await eventually { folders.folders.first?.files.count == 4 })

        let new = folder.appendingPathComponent("Notes/new.md")
        try "x".write(to: new, atomically: true, encoding: .utf8)
        #expect(try await eventually { folders.folders.first?.files.contains(new) == true })

        try FileManager.default.removeItem(at: folder.appendingPathComponent("b.md"))
        #expect(try await eventually { folders.folders.first?.files.count == 4 })
    }

    @Test func withoutSubfoldersOnlyTheFolderItselfIsListed() throws {
        let folder = try makeFolder()
        let tree = SidebarFolders.scan(folder, includingSubfolders: false)
        #expect(names(tree.allFiles, in: folder) == ["A.markdown", "b.md"])
        #expect(tree.children.isEmpty)
    }

    @Test func withSubfoldersTheTreeLeavesOutFoldersWithoutMarkdown() throws {
        let folder = try makeFolder()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Images/Icons"), withIntermediateDirectories: true)
        try "x".write(to: folder.appendingPathComponent("Images/Icons/a.png"), atomically: true, encoding: .utf8)
        let tree = SidebarFolders.scan(folder, includingSubfolders: true)
        #expect(tree.children.map(\.name) == ["Notes"]) // no "Images": nothing to show in it
        #expect(names(tree.children[0].files, in: folder) == ["Notes/c.md"])
        #expect(tree.children[0].children.map(\.name) == ["Deep"])
        #expect(names(tree.allFiles, in: folder) == ["A.markdown", "b.md", "Notes/c.md", "Notes/Deep/d.MD"])
    }

    @Test func theSubfoldersChoiceIsRememberedAndCanChange() async throws {
        let folder = try makeFolder()
        let defaults = UserDefaults(suiteName: "SidebarFoldersTests-\(UUID().uuidString)")!
        let folders = SidebarFolders(defaults: defaults)
        folders.add(folder, includingSubfolders: false)
        #expect(try await eventually { folders.folders.first?.isLoaded == true })
        #expect(folders.folders.first?.files.count == 2)
        #expect(SidebarFolders(defaults: defaults).folders.first?.includesSubfolders == false)
        folders.setIncludesSubfolders(true, for: folder)
        #expect(try await eventually { folders.folders.first?.files.count == 4 })
        #expect(SidebarFolders(defaults: defaults).folders.first?.includesSubfolders == true)
    }

    @Test func foldersPinnedBeforeKeepTheirSubfolders() {
        let defaults = UserDefaults(suiteName: "SidebarFoldersTests-\(UUID().uuidString)")!
        defaults.set(["/tmp/Notes"], forKey: "sidebarFolderPaths") // how folders used to be saved
        let folders = SidebarFolders(defaults: defaults)
        #expect(folders.folders.map(\.url.path) == ["/tmp/Notes"])
        #expect(folders.folders.first?.includesSubfolders == true)
    }

    /// A big tree (1,000 folders, 4,000 files, most folders without Markdown) scans in well under a second.
    @Test func aBigTreeScansQuickly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SidebarBig-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        for a in 0..<10 {
            for b in 0..<10 {
                for c in 0..<10 {
                    let dir = root.appendingPathComponent("a\(a)/b\(b)/c\(c)", isDirectory: true)
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try "x".write(to: dir.appendingPathComponent("code.swift"), atomically: false, encoding: .utf8)
                    if c % 3 == 0 { for f in 0..<10 { try "x".write(to: dir.appendingPathComponent("note\(f).md"), atomically: false, encoding: .utf8) } }
                }
            }
        }
        defer { try? fm.removeItem(at: root) }
        let start = Date()
        let tree = SidebarFolders.scan(root, includingSubfolders: true)
        let seconds = Date().timeIntervalSince(start)
        #expect(tree.allFiles.count == 4000)
        #expect(tree.allFolders.count == 1 + 10 + 100 + 400) // only folders on the way to Markdown files
        #expect(seconds < 1, "took \(seconds) s")
    }
}


@MainActor
@Suite struct SidebarDropTests {
    @Test func aDroppedFolderIsAddedWithItsSubfoldersAndFilesAreIgnored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Drop-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.md")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let defaults = UserDefaults(suiteName: "drop-\(UUID().uuidString)")!
        let state = AppState(defaults: defaults)
        let sidebar = RecentsSidebar(state: state, recents: state.recents, folders: state.folders, bookmarks: state.bookmarks)
        #expect(sidebar.addFolders(from: [NSItemProvider(object: root as NSURL), NSItemProvider(object: file as NSURL)]))
        let end = Date().addingTimeInterval(10)
        while state.folders.folders.isEmpty, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(state.folders.folders.count == 1)                               // the folder, not the file
        #expect(state.folders.folders.first?.url.standardizedFileURL.path == root.standardizedFileURL.path)
        #expect(state.folders.folders.first?.includesSubfolders == true)
    }
}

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

    /// Waits (letting the main actor run) until `condition` holds or the timeout passes. Generous,
    /// because other suites running in parallel can block the main thread for seconds at a time.
    private func eventually(_ timeout: Double = 30, _ condition: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            try await Task.sleep(for: .milliseconds(50))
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
}

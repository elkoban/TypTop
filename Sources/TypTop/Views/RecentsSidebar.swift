import SwiftUI

/// Recently opened files, then one section per pinned folder listing the Markdown files inside it.
struct RecentsSidebar: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    @ObservedObject var folders: SidebarFolders

    var body: some View {
        List(selection: selection) {
            if !recents.urls.isEmpty {
                Section("Recent") {
                    ForEach(recents.urls, id: \.self) { url in
                        FileRow(url: url,
                                title: url.deletingPathExtension().lastPathComponent,
                                subtitle: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                                isEdited: isEdited(url))
                            .tag(url)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                Button("Remove from Recents") { recents.remove(url) }
                            }
                    }
                }
            }
            ForEach(folders.folders) { folder in
                Section {
                    if folder.isLoaded && folder.files.isEmpty {
                        Text(FileManager.default.fileExists(atPath: folder.url.path)
                             ? "No Markdown files" : "Folder not found")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .selectionDisabled()
                    }
                    ForEach(folder.files, id: \.self) { url in
                        let subfolder = SidebarFolders.subfolder(of: url, in: folder.url)
                        FileRow(url: url,
                                title: url.deletingPathExtension().lastPathComponent,
                                subtitle: subfolder.isEmpty ? nil : subfolder,
                                isEdited: isEdited(url))
                            .tag(url)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                    }
                } header: {
                    Label(folder.name, systemImage: "folder")
                        .help(folder.url.path)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                            Button("Remove Folder from Sidebar") { folders.remove(folder.url) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if recents.urls.isEmpty && folders.folders.isEmpty {
                Text("Files you open will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    state.showAddFolderPanel()
                } label: {
                    Label("Add Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("Show the Markdown files of a folder in the sidebar")
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func isEdited(_ url: URL) -> Bool {
        state.document?.url == url && state.document?.isDirty == true
    }

    /// Selecting a row opens that file; the selection always mirrors the open document.
    private var selection: Binding<URL?> {
        Binding(
            get: { state.document?.url },
            set: { url in
                guard let url, url != state.document?.url else { return }
                // Defer so any "save changes?" alert isn't shown during a view update.
                DispatchQueue.main.async { state.open(url) }
            }
        )
    }
}

private struct FileRow: View {
    let url: URL
    let title: String
    let subtitle: String?
    let isEdited: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                if isEdited {
                    Circle().frame(width: 6, height: 6).foregroundStyle(.secondary)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .padding(.vertical, 2)
        .help(url.path)
    }
}

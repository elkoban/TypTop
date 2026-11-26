import SwiftUI

struct RecentsSidebar: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles

    var body: some View {
        List(selection: selection) {
            Section("Recent") {
                ForEach(recents.urls, id: \.self) { url in
                    RecentRow(url: url, isEdited: state.document?.url == url && state.document?.isDirty == true)
                        .tag(url)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            Button("Remove from Recents") { recents.remove(url) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if recents.urls.isEmpty {
                Text("Files you open will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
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

private struct RecentRow: View {
    let url: URL
    let isEdited: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .lineLimit(1)
                if isEdited {
                    Circle().frame(width: 6, height: 6).foregroundStyle(.secondary)
                }
            }
            Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.vertical, 2)
        .help(url.path)
    }
}

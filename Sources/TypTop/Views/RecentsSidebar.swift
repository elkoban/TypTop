import SwiftUI

/// Recently opened files, then one section per pinned folder listing the Markdown files inside it.
struct RecentsSidebar: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    @ObservedObject var folders: SidebarFolders
    /// Sections (the recents, and folders by path) the user has collapsed. Remembered between launches.
    @AppStorage("collapsedSidebarSections") private var collapsed = CollapsedSections()

    private static let recentsKey = "recents"

    var body: some View {
        List {
            if !recents.urls.isEmpty {
                Section {
                    if !collapsed.contains(Self.recentsKey) {
                    ForEach(recents.urls, id: \.self) { url in
                        FileRow(url: url,
                                title: url.deletingPathExtension().lastPathComponent,
                                subtitle: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                                isEdited: isEdited(url),
                                isSelected: isSelected(url),
                                open: { open(url) })
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                Button("Remove from Recents") { recents.remove(url) }
                            }
                    }
                    }
                } header: {
                    SectionHeader(title: "Recent", icon: nil, isExpanded: !collapsed.contains(Self.recentsKey),
                                  toggle: { collapsed.toggle(Self.recentsKey) }, newFile: nil)
                }
            }
            ForEach(folders.folders) { folder in
                Section {
                    if !collapsed.contains(folder.url.path) {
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
                                isEdited: isEdited(url),
                                isSelected: isSelected(url),
                                open: { open(url) })
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                    }
                    }
                } header: {
                    SectionHeader(title: folder.name, icon: "folder.fill", isExpanded: !collapsed.contains(folder.url.path),
                                  toggle: { collapsed.toggle(folder.url.path) },
                                  newFile: {
                                      // Show the new file: make sure the folder is open.
                                      if collapsed.contains(folder.url.path) { collapsed.toggle(folder.url.path) }
                                      DispatchQueue.main.async { state.newDocument(in: folder.url) }
                                  })
                        .help(folder.url.path)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                            Button("Remove Folder from Sidebar") { folders.remove(folder.url) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        // The system's sidebar size setting gives rows a minimum height (32pt at "large"), which would widen the
        // gaps; our rows size themselves.
        .environment(\.sidebarRowSize, .small)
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

    private func isSelected(_ url: URL) -> Bool { state.document?.url == url }

    /// Clicking a row opens that file; the highlighted row always mirrors the open document.
    private func open(_ url: URL) {
        guard url != state.document?.url else { return }
        // Defer so any "save changes?" alert isn't shown during a view update.
        DispatchQueue.main.async { state.open(url) }
    }
}

/// Sidebar colours: ink at a few opacities over the sidebar. (Light values as designed; the dark
/// ones are the same idea inverted.)
private enum SidebarPalette {
    static let inactiveText = dynamic(light: 0x63615C, dark: 0xA29F98)
    static let ink = dynamic(light: 0x1A1918, dark: 0xF2F0EC)

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

private struct FileRow: View {
    let url: URL
    let title: String
    let subtitle: String?
    let isEdited: Bool
    let isSelected: Bool
    let open: () -> Void
    @State private var isHovering = false

    private var textColor: Color { isSelected || isHovering ? SidebarPalette.ink : SidebarPalette.inactiveText }
    private var background: Color {
        isSelected ? SidebarPalette.ink.opacity(0.10) : isHovering ? SidebarPalette.ink.opacity(0.04) : .clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.body.weight(isSelected ? .medium : .regular))
                    .lineLimit(1)
                if isEdited {
                    Circle().frame(width: 6, height: 6).opacity(0.6)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .opacity(0.75)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .foregroundStyle(textColor)
        .padding(.vertical, 6)
        .padding(.horizontal, 6) // with the -8 row inset: text lines up with the section titles
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(background))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: open)
        .listRowInsets(EdgeInsets(top: 1, leading: -8, bottom: 1, trailing: -8))
        .listRowBackground(Color.clear)
        .help(url.path)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A sidebar section header that collapses and expands its section: a small chevron points up while
/// the section is open and down while it is closed.
private struct SectionHeader: View {
    let title: String
    let icon: String?
    let isExpanded: Bool
    let toggle: () -> Void
    /// Folders only: creates a new file in this folder. Its button shows while the pointer is over the header.
    let newFile: (() -> Void)?
    @State private var isHovering = false
    @State private var isOverNewFile = false

    /// Everything in the header gets a little darker under the pointer.
    private var tint: Color { isHovering ? Color.primary.opacity(0.75) : Color.secondary }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10))
                        .foregroundStyle(tint) // grey like the text, not the accent colour
                }
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(tint)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isHovering ? Color.secondary : Color(nsColor: .tertiaryLabelColor))
            }
            .frame(maxWidth: newFile == nil ? .infinity : nil, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { toggle() } }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(title), \(isExpanded ? "expanded" : "collapsed")")

            if let newFile {
                Spacer(minLength: 4)
                Button(action: newFile) {
                    Image(systemName: "square.and.pencil") // same icon as the toolbar's New Document
                        .font(.system(size: 11))
                        .foregroundStyle(isOverNewFile ? Color.primary.opacity(0.85) : Color.secondary)
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isOverNewFile = $0 }
                .opacity(isHovering ? 1 : 0)
                .help("New file in \(title)")
                .accessibilityLabel("New file in \(title)")
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// The set of collapsed section keys, storable in `@AppStorage`.
struct CollapsedSections: RawRepresentable, Equatable {
    private var keys: Set<String>

    init() { keys = [] }
    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8), let list = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        keys = Set(list)
    }
    var rawValue: String {
        (try? JSONEncoder().encode(keys.sorted())).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    func contains(_ key: String) -> Bool { keys.contains(key) }
    mutating func toggle(_ key: String) {
        if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
    }
}

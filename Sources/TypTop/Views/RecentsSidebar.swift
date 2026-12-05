import SwiftUI

/// Bookmarked files (while there are any), then one section per pinned folder listing the Markdown files inside it.
/// (Recent files are in the toolbar's menu; folders are added with the toolbar's Add Folder button.)
struct RecentsSidebar: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    @ObservedObject var folders: SidebarFolders
    @ObservedObject var bookmarks: Bookmarks
    /// Sections (bookmarks, and folders by path) the user has collapsed. Remembered between launches.
    @AppStorage("collapsedSidebarSections") private var collapsed = CollapsedSections()
    /// Subfolders (by path) the user has opened. They start closed, so a big tree costs nothing until it's opened.
    @AppStorage("expandedSidebarFolders") private var expanded = CollapsedSections()
    /// The row whose name is being edited (its section and file), if any.
    @State private var renaming: String?

    private static let bookmarksKey = "bookmarks"

    @State private var isDropTarget = false

    var body: some View {
        list
            // A folder dropped on the sidebar is added to it, with its subfolders (what "Add Folder" offers first).
            .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in addFolders(from: providers) }
            // A drag that ends in a way SwiftUI isn't told about (one that takes something out of Finder's Favorites, say)
            // leaves the highlight on. No mouse button down means no drag: then it goes.
            .task(id: isDropTarget) {
                while isDropTarget {
                    try? await Task.sleep(for: .milliseconds(200))
                    if NSEvent.pressedMouseButtons & 1 == 0 { isDropTarget = false }
                }
            }
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: Palette.selectionBorderNS), lineWidth: 2)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.hoverSubtle))
                        .padding(4)
                        .allowsHitTesting(false)
                }
            }
    }

    /// Adds the folders among the dropped items (files and other things are not taken). Returns whether any was.
    func addFolders(from providers: [NSItemProvider]) -> Bool {
        let candidates = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        for provider in candidates {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
                DispatchQueue.main.async { folders.add(url) }
            }
        }
        return !candidates.isEmpty
    }

    private var list: some View {
        List {
            if !bookmarks.urls.isEmpty {
                Group {
                    SectionHeader(title: "Bookmarks", icon: nil, isExpanded: !collapsed.contains(Self.bookmarksKey),
                                  toggle: { collapsed.toggle(Self.bookmarksKey) }, newFile: nil)
                    if !collapsed.contains(Self.bookmarksKey) {
                        ForEach(bookmarks.urls, id: \.self) { url in
                            FileRow(url: url,
                                    title: url.deletingPathExtension().lastPathComponent,
                                    subtitle: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                                    isEdited: isEdited(url),
                                    isSelected: isSelected(url),
                                    isBookmarked: true,
                                    toggleBookmark: { toggleBookmark(url) },
                                    rename: renameControl(url, in: "bookmarks"),
                                    open: { open(url) })
                                .contextMenu {
                                    Button("Rename…") { renaming = "bookmarks:" + url.path }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                    Button("Remove Bookmark") { toggleBookmark(url) }
                                }
                        }
                    }
                }
            }
            ForEach(folders.folders) { folder in
                Group {
                    SectionHeader(title: folder.name, icon: "folder.fill", isExpanded: !collapsed.contains(folder.url.path),
                                  toggle: { collapsed.toggle(folder.url.path) },
                                  newFile: {
                                      // Show the new file: make sure the folder is open.
                                      if collapsed.contains(folder.url.path) { collapsed.toggle(folder.url.path) }
                                      DispatchQueue.main.async { state.newDocument(in: folder.url) }
                                  },
                                  showsDivider: !bookmarks.urls.isEmpty || folder.id != folders.folders.first?.id)
                        .help(folder.url.path)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                            Toggle("Include Subfolders", isOn: Binding(
                                get: { folder.includesSubfolders },
                                set: { folders.setIncludesSubfolders($0, for: folder.url) }))
                            if folder.includesSubfolders, !folder.tree.children.isEmpty {
                                Button("Expand All Subfolders") { setExpanded(folder.tree.children.flatMap(\.allFolders), true) }
                                Button("Collapse All Subfolders") { setExpanded(folder.tree.children.flatMap(\.allFolders), false) }
                            }
                            Divider()
                            Button("Remove Folder from Sidebar") { folders.remove(folder.url) }
                        }
                    if !collapsed.contains(folder.url.path) {
                    if folder.isLoaded && folder.files.isEmpty {
                        Text(FileManager.default.fileExists(atPath: folder.url.path)
                             ? "No Markdown files" : "Folder not found")
                            .font(.callout)
                            .foregroundStyle(Palette.secondary)
                            .selectionDisabled()
                    }
                    // Only the rows of open subfolders are made: a closed one's contents cost nothing.
                    ForEach(treeRows(folder.tree, depth: 0)) { row in
                        switch row {
                        case .file(let url, let depth):
                            FileRow(url: url,
                                    title: url.deletingPathExtension().lastPathComponent,
                                    subtitle: nil,
                                    depth: depth,
                                    isEdited: isEdited(url),
                                    isSelected: isSelected(url),
                                    isBookmarked: bookmarks.contains(url),
                                    toggleBookmark: { toggleBookmark(url) },
                                    rename: renameControl(url, in: "folder"),
                                    open: { open(url) })
                                .contextMenu {
                                    Button("Rename…") { renaming = "folder:" + url.path }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                    Button(bookmarks.contains(url) ? "Remove Bookmark" : "Bookmark") { toggleBookmark(url) }
                                }
                        case .folder(let node, let depth):
                            FolderRow(node: node, depth: depth, isExpanded: expanded.contains(node.url.path)) { all in
                                toggle(node, all: all)
                            }
                            .contextMenu {
                                Button("Expand All") { setExpanded(node.allFolders, true) }
                                Button("Collapse All") { setExpanded(node.allFolders, false) }
                                Divider()
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
                            }
                        }
                    }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // The system's sidebar size setting gives rows a minimum height (32pt at "large"), which would widen the
        // gaps; our rows size themselves.
        .environment(\.sidebarRowSize, .small)
        // The sections are plain rows, not List sections (those add space between them); what separates them is a `SectionDivider`.
        .environment(\.defaultMinListRowHeight, 1)
        // Opening and closing folders and sections animates. (Tied to the values themselves: `withAnimation` around a change
        // of an @AppStorage value doesn't reach the rows, as the view hears of that change later.)
        .animation(.easeInOut(duration: 0.18), value: expanded)
        .animation(.easeInOut(duration: 0.18), value: collapsed)
        .overlay {
            if bookmarks.urls.isEmpty && folders.folders.isEmpty {
                (Text("Bookmarks and folders will appear here.\n\nDrag a folder here or use the ")
                    + Text(Image(systemName: "folder.badge.plus"))
                    + Text(" button."))
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
    }

    /// The rows of a folder's tree that are showing: its subfolders (and, for open ones, what's inside them), then
    /// its files.
    private func treeRows(_ node: FolderNode, depth: Int) -> [TreeRow] {
        var rows: [TreeRow] = []
        for child in node.children {
            rows.append(.folder(child, depth: depth))
            if expanded.contains(child.url.path) { rows += treeRows(child, depth: depth + 1) }
        }
        rows += node.files.map { .file($0, depth: depth) }
        return rows
    }

    /// Opens or closes a subfolder; `all` (Option-click) does the same to every subfolder inside it.
    private func toggle(_ node: FolderNode, all: Bool) {
        let open = !expanded.contains(node.url.path)
        withAnimation(.easeInOut(duration: 0.15)) {
            if all { setExpanded(node.allFolders, open) } else { expanded.set(node.url.path, open) }
        }
    }

    private func setExpanded(_ nodes: [FolderNode], _ open: Bool) {
        var keys = expanded
        for node in nodes { keys.set(node.url.path, open) }
        expanded = keys
    }

    /// Editing a row's name: whether it's being edited, how to start, and what to do with the result (`nil`: cancelled).
    private func renameControl(_ url: URL, in section: String) -> FileRow.Rename {
        let key = section + ":" + url.path
        return FileRow.Rename(
            isActive: renaming == key,
            start: { renaming = key },
            finish: { typed in
                guard renaming == key else { return }
                renaming = nil
                guard let typed, typed != url.deletingPathExtension().lastPathComponent else { return }
                // Deferred, so a "couldn't rename" message isn't shown during a view update.
                DispatchQueue.main.async { state.renameFromSidebar(url, to: typed) }
            })
    }

    private func toggleBookmark(_ url: URL) {
        withAnimation(.easeInOut(duration: 0.15)) { bookmarks.toggle(url) }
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

/// One row of a pinned folder's tree.
private enum TreeRow: Identifiable {
    case file(URL, depth: Int)
    case folder(FolderNode, depth: Int)

    var id: String {
        switch self {
        case .file(let url, _): "file:" + url.path
        case .folder(let node, _): "folder:" + node.url.path
        }
    }
}

/// How far each level of subfolders is indented, and where its guide line runs (under the folder icon above).
private enum TreeMetrics {
    static let indent: CGFloat = 16
    static let lineX: CGFloat = 11.5
}

/// The thin vertical lines left of a row inside subfolders, one per level. They run the full height of the row and
/// over the small gap to the next, so a folder's rows show one continuous line.
private struct TreeGuides: View {
    let depth: Int

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(0..<depth, id: \.self) { level in
                Rectangle()
                    .fill(Palette.secondary.opacity(0.25))
                    .frame(width: 1)
                    .padding(.leading, CGFloat(level) * TreeMetrics.indent + TreeMetrics.lineX)
                    .padding(.vertical, -1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }
}

/// A subfolder in a pinned folder's tree: click to open or close it, Option-click to do so with everything inside.
private struct FolderRow: View {
    let node: FolderNode
    let depth: Int
    let isExpanded: Bool
    /// Called with whether Option was held (open or close everything inside too).
    let toggle: (Bool) -> Void
    @State private var isHovering = false

    private var tint: Color { isHovering ? Palette.primary : Palette.secondary }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 11))
                .frame(width: 12)
            HStack(spacing: 3) {
                Text(node.name).lineLimit(1)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
            }
        }
        .foregroundStyle(tint)
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isHovering ? Palette.primary.opacity(0.04) : .clear))
        .padding(.leading, CGFloat(depth) * TreeMetrics.indent)
        .background(TreeGuides(depth: depth))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { toggle(NSEvent.modifierFlags.contains(.option)) }
        .listRowInsets(EdgeInsets(top: 1, leading: -8, bottom: 1, trailing: -8))
        .listRowBackground(Color.clear)
        .help(isExpanded ? "Collapse (Option-click: also everything inside)" : "Expand (Option-click: also everything inside)")
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(node.name) folder, \(isExpanded ? "expanded" : "collapsed")")
    }
}

private struct FileRow: View {
    let url: URL
    let title: String
    let subtitle: String?
    /// How many subfolders deep the file is in a pinned folder (0: directly in it, or not in a folder).
    var depth = 0
    let isEdited: Bool
    let isSelected: Bool
    let isBookmarked: Bool
    /// Adds the file to the bookmarks, or takes it off. Its button shows while the pointer is over the row.
    let toggleBookmark: () -> Void
    /// Editing the file's name in place: started by a double-click (or Rename… in the context menu).
    struct Rename {
        let isActive: Bool
        let start: () -> Void
        let finish: (String?) -> Void
    }
    let rename: Rename
    let open: () -> Void
    @State private var isHovering = false
    @State private var isOverBookmark = false

    private var textColor: Color { isSelected || isHovering ? Palette.primary : Palette.secondary }
    private var background: Color {
        isSelected ? Palette.primary.opacity(0.10) : isHovering ? Palette.primary.opacity(0.04) : .clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if rename.isActive {
                    // While the name is edited, the field takes the whole row (no edited dot or bookmark button).
                    RenameField(initial: title, finish: rename.finish)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(title)
                        .font(.body.weight(isSelected ? .medium : .regular))
                        .lineLimit(1)
                }
                if isEdited, !rename.isActive {
                    Circle().frame(width: 6, height: 6).opacity(0.6)
                }
                if !rename.isActive {
                Spacer(minLength: 4)
                Button(action: toggleBookmark) {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 11))
                        .foregroundStyle(isOverBookmark ? Palette.hoverStrong : isBookmarked ? Palette.primaryAccent : Palette.secondary) // red under the pointer, filled or not
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isOverBookmark = $0 }
                .opacity(isHovering || isBookmarked ? 1 : 0) // a bookmarked file always shows its icon
                .help(isBookmarked ? "Remove Bookmark" : "Bookmark")
                .accessibilityLabel(isBookmarked ? "Remove Bookmark" : "Bookmark")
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
        .padding(.leading, CGFloat(depth) * TreeMetrics.indent)
        .background(TreeGuides(depth: depth))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        // A click opens the file at once (it doesn't wait to see if a second click follows); a double-click then
        // also starts editing its name, as in Finder.
        .onTapGesture(count: 1, perform: open)
        .simultaneousGesture(TapGesture(count: 2).onEnded { rename.start() })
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
    /// A line above the header, between it and the section above: 2pt of space, the line (1pt, the theme's border
    /// colour), 2pt of space. (Drawn as part of the header's row: a row of its own can't be made that thin.)
    var showsDivider = false
    @State private var isHovering = false
    @State private var isOverNewFile = false

    /// Everything in the header gets a little darker under the pointer.
    private var tint: Color { isHovering ? Palette.primary : Palette.secondary }

    var body: some View {
        VStack(spacing: 0) {
            if showsDivider {
                // The line, then 2pt of space. Together with the space the list puts between rows (3pt, by measuring), the
                // line is 2pt below the wash above and 2pt above the one below: 5pt in all. (Inside the row, so nothing is
                // clipped.)
                Rectangle().fill(Palette.border).frame(height: 1)
                Color.clear.frame(height: 2)
            }
            headerContent
        }
        .listRowInsets(EdgeInsets(top: 1, leading: -8, bottom: 1, trailing: -8))
    }

    private var headerContent: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10))
                        .foregroundStyle(tint) // grey like the text, not the accent colour
                }
                HStack(spacing: 3) { // the chevron hugs the title
                    Text(title)
                        .lineLimit(1)
                        .foregroundStyle(tint)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint)
                }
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
                        .font(.system(size: 16))
                        .foregroundStyle(isOverNewFile ? Palette.primary : Palette.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .offset(y: -1) // the symbol sits low in its frame: this puts it 6pt from the top and bottom of the row
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2) // 6pt from the right edge of the wash (the symbol is about 4pt inside its frame)
                .onHover { isOverNewFile = $0 }
                .opacity(isHovering ? 1 : 0)
                .help("New file in \(title)")
                .accessibilityLabel("New file in \(title)")
            }
        }
        .font(.body.weight(.semibold)) // (as the headers of a list are drawn, now that this is a row)
        // A fixed height, so every header is as tall as one without the New File button: the button is taller than the
        // text, and simply reaches past it instead of making the row taller.
        .frame(height: 16)
        // Shaped like a subfolder's row: the same padding, rounded wash and row insets. (With the button, the wash
        // ends right at the button's edge: the icon is a few points inside its 24pt frame, which is the margin.)
        .padding(.vertical, 6)
        .padding(.leading, 6)
        .padding(.trailing, newFile == nil ? 6 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isHovering ? Palette.primary.opacity(0.04) : .clear))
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
    mutating func set(_ key: String, _ isIn: Bool) {
        if isIn { keys.insert(key) } else { keys.remove(key) }
    }
    mutating func toggle(_ key: String) {
        if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
    }
}

/// The text field a file's name is edited in: Return (or clicking elsewhere) renames, Esc cancels.
private struct RenameField: View {
    let initial: String
    let finish: (String?) -> Void
    @State private var text: String
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    init(initial: String, finish: @escaping (String?) -> Void) {
        self.initial = initial
        self.finish = finish
        _text = State(initialValue: initial)
    }

    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.plain)
            .font(.body)
            .foregroundStyle(Palette.primary)
            .focused($isFocused)
            // One outline, on the field's own box: the system's focus ring sits on the text's edges instead, a few
            // points inside the box, and the two didn't line up.
            .focusEffectDisabled()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(nsColor: Palette.canvasNS)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color(nsColor: Palette.selectionBorderNS), lineWidth: 1.5))
            // The box reaches out into the row's padding, so the name stays exactly where it was before editing.
            .padding(.horizontal, -5)
            .padding(.vertical, -2)
            .onSubmit { complete(text) }
            .onExitCommand { complete(nil) }
            .onChange(of: isFocused) { _, focused in if !focused { complete(text) } }
            .onAppear { isFocused = true }
    }

    /// Only once: Return also ends the editing, which takes the focus away.
    private func complete(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        finish(value)
    }
}

/// Recent files and Add Folder: small icons with no container. They are a toolbar item of the sidebar (see `ContentView`), so
/// they are in the toolbar's row over the sidebar and go with it when it is hidden.
struct SidebarActions: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                if recents.urls.isEmpty {
                    Text("No Recent Files")
                } else {
                    ForEach(recents.urls, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { state.open(url) }
                            .help(url.path)
                    }
                    Divider()
                    Button("Clear Menu") { recents.clear() }
                }
            } label: {
                SidebarActionIcon(symbol: "clock.arrow.circlepath")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Recent Files")
            .accessibilityLabel("Recent Files")

            Button { state.showAddFolderPanel() } label: { SidebarActionIcon(symbol: "folder.badge.plus") }
                .buttonStyle(.plain)
                .help("Show the Markdown files of a folder in the sidebar")
                .accessibilityLabel("Add Folder")
        }
        .padding(.trailing, 6) // a little gap to the sidebar's edge
    }
}

/// A small icon, quiet until the pointer is over it.
private struct SidebarActionIcon: View {
    let symbol: String
    @State private var isHovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12))
            .foregroundStyle(isHovering ? Palette.primary : Palette.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

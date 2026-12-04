import SwiftUI

struct ContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    /// Observed so views using the palette redraw when the theme changes.
    @ObservedObject private var settings = AppSettings.shared
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// The table of contents, in a panel at the right of the window.
    @AppStorage("showsOutline") private var showsOutline = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            RecentsSidebar(state: state, recents: recents, folders: state.folders, bookmarks: state.bookmarks)
                .id(settings.theme) // rebuilt on a theme change, so every colour is looked up again
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 400)
                .toolbar { sidebarToolbar }
        } detail: {
            detail
                .inspector(isPresented: $showsOutline) {
                    OutlinePanel(text: state.document?.text ?? "")
                        .inspectorColumnWidth(min: 200, ideal: 260, max: 400)
                }
                .navigationTitle(state.document?.displayName ?? "TypTop")
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
                .toolbar(removing: .sidebarToggle)
        }
        .frame(minWidth: 600, minHeight: 400)
        .tint(Palette.tint) // buttons, switches; nil = the system accent
    }

    @ViewBuilder
    private var detail: some View {
        if let document = state.document {
            // One editor for every mode, so cursor and scroll position survive switching.
            // Preview is the Formatted view, locked: not editable and syntax never shown.
            GeometryReader { geo in
                MarkdownTextView(
                    text: Binding(
                        get: { state.document?.text ?? "" },
                        set: { state.document?.text = $0 }
                    ),
                    style: state.mode == .source ? .source : .formatted,
                    documentID: document.id,
                    topInset: geo.safeAreaInsets.top,
                    readOnly: state.isReadOnly,
                    baseURL: document.url?.deletingLastPathComponent()
                )
                .ignoresSafeArea(.container, edges: .top)
                .overlay(alignment: .top) {
                    if let notice = state.notice {
                        NoticeView(notice: notice)
                            .padding(.top, 6) // (the overlay already starts below the toolbar)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .task(id: notice.id) {
                                try? await Task.sleep(for: .seconds(3))
                                if state.notice?.id == notice.id { withAnimation(.easeIn(duration: 0.25)) { state.notice = nil } }
                            }
                    }
                }
                .animation(.easeOut(duration: 0.25), value: state.notice)
            }
        } else {
            WelcomeView(state: state, recents: recents)
        }
    }

    private var subtitle: String {
        guard let doc = state.document else { return "" }
        let edited = doc.isDirty ? " — Edited" : ""
        guard let url = doc.url else { return "Not saved" + edited }
        return (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath + edited
    }

    /// Small lock left of the view switcher: locked = read-only, unlocked = editable.
    private var lockSwitch: some View {
        ToolbarIconButton(symbol: state.isLocked ? "lock.fill" : "lock.open", isOn: state.isLocked,
                          help: state.isLocked ? "Locked: click to allow editing (⌘3)" : "Editable: click to lock for reading (⌘3)",
                          label: state.isLocked ? "Unlock Editing" : "Lock Editing") {
            state.isLocked.toggle()
        }
    }

    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        if columnVisibility != .detailOnly {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { SidebarActions(state: state, recents: recents) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { SidebarActions(state: state, recents: recents) }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                withAnimation { columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly }
            } label: {
                Label("Toggle Sidebar", systemImage: "sidebar.left")
            }
            .help("Show or Hide Sidebar (⌃⌘S)")
        }
        // The bookmark of the open file, then (in the formatted view) the lock, each its own item left of the view switcher
        // (outside the switcher's container). In the source view the bookmark is where the lock is in the formatted one.
        if let url = state.document?.url {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) { BookmarkToolbarButton(url: url, bookmarks: state.bookmarks) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { BookmarkToolbarButton(url: url, bookmarks: state.bookmarks) }
            }
        }
        // The lock sits to the left of the view switcher, as its own item (outside the switcher's container).
        if state.mode == .formatted, state.document != nil {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) { lockSwitch }
                    .sharedBackgroundVisibility(.hidden) // no capsule: just the small icon
            } else {
                ToolbarItem(placement: .primaryAction) { lockSwitch }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            // One button that flips between the two views; its icon shows the view you'd switch to.
            let next: ViewMode = state.mode == .formatted ? .source : .formatted
            Button {
                state.mode = next
            } label: {
                Label(next == .source ? "Switch to source text" : "Switch to rich text", systemImage: next.symbol)
            }
            .disabled(state.document == nil)
            .help(next == .source ? "Switch to source text (⌘2)" : "Switch to rich text (⌘1)")
        }
        // The contents, right of the view switcher. (With New Document they share the switcher's container.)
        ToolbarItem(placement: .primaryAction) {
            Button {
                showsOutline.toggle()
            } label: {
                Label("Contents", systemImage: "list.bullet.indent")
            }
            .disabled(state.document == nil)
            .help(showsOutline ? "Hide Contents" : "Show Contents")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                state.newDocument()
            } label: {
                Label("New Document", systemImage: "square.and.pencil")
            }
            .help("New Document (⌘N)")
        }
    }
}

/// A short message at the top of the text, gone again after a few seconds (see `AppState.notice`).
private struct NoticeView: View {
    let notice: AppState.Notice

    var body: some View {
        Label(notice.text, systemImage: notice.symbol)
            .font(.callout)
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.updatesFrequently)
    }
}


/// A small toolbar icon with no container: quiet (or, when `isOn`, in the primary text colour), red under the pointer
/// in the TypTop theme (the system accent in the macOS theme).
private struct ToolbarIconButton: View {
    let symbol: String
    let isOn: Bool
    let help: String
    let label: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(isHovering ? Palette.hoverStrong : isOn ? Palette.primary : Palette.secondary)
                .frame(width: 18, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(label)
    }
}

/// Bookmarks or unbookmarks the open file: filled when it is bookmarked.
private struct BookmarkToolbarButton: View {
    let url: URL
    @ObservedObject var bookmarks: Bookmarks

    var body: some View {
        let isBookmarked = bookmarks.contains(url)
        ToolbarIconButton(symbol: isBookmarked ? "bookmark.fill" : "bookmark", isOn: isBookmarked,
                          help: isBookmarked ? "Remove Bookmark" : "Bookmark This File",
                          label: isBookmarked ? "Remove Bookmark" : "Bookmark This File") {
            bookmarks.toggle(url)
        }
    }
}

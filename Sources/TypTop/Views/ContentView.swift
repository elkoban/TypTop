import SwiftUI

struct ContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    /// Observed so views using the palette redraw when the theme changes.
    @ObservedObject private var settings = AppSettings.shared
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            RecentsSidebar(state: state, recents: recents, folders: state.folders, bookmarks: state.bookmarks)
                .id(settings.theme) // rebuilt on a theme change, so every colour is looked up again
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 400)
                .toolbar { sidebarToolbar }
        } detail: {
            detail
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
            WelcomeView(state: state)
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
        Button {
            state.isLocked.toggle()
        } label: {
            Image(systemName: state.isLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(state.isLocked ? Palette.primary : Palette.secondary)
                .frame(width: 18, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.isLocked ? "Locked: click to allow editing (⌘3)" : "Editable: click to lock for reading (⌘3)")
        .accessibilityLabel(state.isLocked ? "Unlock Editing" : "Lock Editing")
    }

    /// Recent files and Add Folder: small quiet icons at the right end of the sidebar's part of the toolbar (not main
    /// actions: no container). Only while the sidebar is shown.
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
        // The view switcher and New Document are separate things: each gets its own container.
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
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

struct WelcomeView: View {
    @ObservedObject var state: AppState

    @ViewBuilder
    private var welcomeButtons: some View {
        Button("Open…") { state.showOpenPanel() }
            .typtopButton(.secondary)
            .fixedSize()
        Button("New Document") { state.newDocument() }
            .typtopButton(.primary)
            .fixedSize()
    }

    var body: some View {
        ContentUnavailableView {
            Label("No Document Open", systemImage: "doc.text")
        } description: {
            Text("Open a Markdown file, pick one from the sidebar, or start a new one.")
        } actions: {
            // The buttons keep the width their labels need (the area they sit in can be narrower, which cut
            // "New Document" short); side by side when there is room, one above the other when there isn't.
            ViewThatFits(in: .horizontal) {
                HStack { welcomeButtons }
                VStack { welcomeButtons }
            }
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


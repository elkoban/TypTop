import SwiftUI

struct ContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            RecentsSidebar(state: state, recents: recents)
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 400)
        } detail: {
            detail
                .navigationTitle(state.document?.displayName ?? "TypTop")
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
                .toolbar(removing: .sidebarToggle)
        }
        .frame(minWidth: 600, minHeight: 400)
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
                    readOnly: state.mode == .preview,
                    baseURL: document.url?.deletingLastPathComponent()
                )
                .ignoresSafeArea(.container, edges: .top)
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
        ToolbarItem(placement: .primaryAction) {
            Picker("View Mode", selection: $state.mode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(state.document == nil)
            .help("Formatted (⌘1) · Source (⌘2) · Preview (⌘3)")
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

    var body: some View {
        ContentUnavailableView {
            Label("No Document Open", systemImage: "doc.text")
        } description: {
            Text("Open a Markdown file, pick one from the sidebar, or start a new one.")
        } actions: {
            HStack {
                Button("Open…") { state.showOpenPanel() }
                Button("New Document") { state.newDocument() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

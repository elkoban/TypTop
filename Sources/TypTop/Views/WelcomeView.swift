import SwiftUI

/// What shows when no document is open: two big tiles (a new document, or open one), and the recent documents below.
/// Drawn after the launch screen in Figma (the tiles' pictures are in `Support/Launch`: PNGs exported from the design at 2x).
struct WelcomeView: View {
    @ObservedObject var state: AppState
    @ObservedObject var recents: RecentFiles

    /// The design's UI font: Atkinson Hyperlegible Next (bundled), whatever the document font is set to.
    static func font(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .custom("Atkinson Hyperlegible Next", size: size).weight(weight)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 40) {
                HStack(alignment: .top, spacing: 40) {
                    WelcomeTile(picture: "new", title: "New document") { state.newDocument() }
                    WelcomeTile(picture: "open", title: "Open…") { state.showOpenPanel() }
                }
                if !recents.urls.isEmpty {
                    RecentDocuments(urls: Array(recents.urls.prefix(6))) { state.open($0) }
                        .frame(maxWidth: 520)
                }
            }
            .padding(.top, 80)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: Palette.canvasNS))
    }
}

/// A 200pt tile with its picture and a label under it. Under the pointer the picture changes to the hover version.
private struct WelcomeTile: View {
    let picture: String
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                LaunchPicture(name: isHovering ? picture + "-hover" : picture) // (changes at once, no fade)
                    .frame(width: 200, height: 200)
                Text(title)
                    .font(WelcomeView.font(16, .semibold))
                    .foregroundStyle(Palette.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
    }
}

/// One of the pictures in `Resources/Launch`.
private struct LaunchPicture: View {
    let name: String

    var body: some View {
        if let image = Self.image(named: name) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 200, height: 200)
        } else {
            Color.clear.frame(width: 200, height: 200)
        }
    }

    private static func image(named name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Launch").flatMap(NSImage.init(contentsOf:))
    }
}

/// "Recent Documents": a title, then a row for each file with the folder it is in.
private struct RecentDocuments: View {
    let urls: [URL]
    let open: (URL) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Recent Documents")
                    .font(WelcomeView.font(18, .semibold))
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) { Palette.border.frame(height: 1) }
            ForEach(urls, id: \.self) { url in
                RecentDocumentRow(url: url) { open(url) }
            }
        }
    }
}

private struct RecentDocumentRow: View {
    let url: URL
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .foregroundStyle(isHovering ? Palette.primary : Palette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .font(WelcomeView.font(13, .regular))
            .padding(12)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Palette.border.frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(url.path)
    }
}

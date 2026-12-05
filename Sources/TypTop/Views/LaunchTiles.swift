import SwiftUI

/// The pictures of the welcome tiles: SVGs in `Resources/Launch`, read by macOS (which ignores SVG filters: the soft shadows
/// are added in SwiftUI), recoloured for dark mode, and split into layers where a part has to move or change colour alone.
@MainActor
enum LaunchArt {
    private static var cache: [String: NSImage] = [:]

    private static func text(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Launch").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The gradients of the light design become dark ones, a step lighter than the tile they lie on.
    private static func darkened(_ svg: String) -> String {
        svg.replacingOccurrences(of: "stop-color=\"white\"", with: "stop-color=\"#3A3834\"")
            .replacingOccurrences(of: "#F2F0EC", with: "#2C2C28")
            .replacingOccurrences(of: "#F8F8F7", with: "#33312E")
    }

    /// `name` as an image. `edit` changes the SVG's text first (`key` says which edit it is, for the cache).
    static func image(_ name: String, dark: Bool = false, template: Bool = false, key: String = "", edit: (String) -> String = { $0 }) -> NSImage? {
        let id = "\(name)|\(dark)|\(template)|\(key)"
        if let cached = cache[id] { return cached }
        guard var svg = text(name) else { return nil }
        svg = edit(svg)
        if dark { svg = darkened(svg) }
        guard let image = svg.data(using: .utf8).flatMap(NSImage.init(data:)) else { return nil }
        image.isTemplate = template
        cache[id] = image
        return image
    }

    /// The `<path …/>` elements of an SVG, in order.
    private static func paths(_ svg: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "<path[^>]*/>")
        return regex.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).compactMap { Range($0.range, in: svg).map { String(svg[$0]) } }
    }

    /// The sheet of paper of the open-file picture without its two asterisks.
    static func paper(dark: Bool) -> NSImage? {
        image("open-file-2", dark: dark, key: "paper") { svg in paths(svg).dropFirst().reduce(svg) { $0.replacingOccurrences(of: $1, with: "") } }
    }

    /// The asterisks alone, as a one-colour template (the colour is set where it is drawn).
    static var asterisks: NSImage? {
        image("open-file-2", template: true, key: "asterisks") { svg in
            guard let paper = paths(svg).first else { return svg }
            return svg.replacingOccurrences(of: paper, with: "").replacingOccurrences(of: " fill-opacity=\"0.4\"", with: "")
        }
    }
}

/// A 200pt dashed square with a label under it. What is in the square is given the hover state; under the pointer the
/// outline turns red and so does the square's tint.
private struct LaunchTile<Content: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder let content: (_ isHovering: Bool) -> Content
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isHovering ? Palette.hoverSubtle : Palette.subtleBackground)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isHovering ? Palette.hoverStrong : Palette.primary, style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
                    content(isHovering)
                }
                .frame(width: 200, height: 200)
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: isHovering)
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

/// "New document": a page with sparkles and a plus. Under the pointer the plus turns red and grows.
struct NewDocumentTile: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LaunchTile(title: "New document", action: action) { isHovering in
            let dark = scheme == .dark
            if let page = LaunchArt.image("new-document", dark: dark) {
                Image(nsImage: page)
                    .frame(width: 200, height: 200)
                    .shadow(color: .black.opacity(dark ? 0.30 : 0.14), radius: 9, x: 0, y: 7) // (stronger on dark, to show)
            }
            if let plus = LaunchArt.image("plus", template: true, key: "opaque", edit: { $0.replacingOccurrences(of: " fill-opacity=\"0.4\"", with: "") }) {
                Image(nsImage: plus)
                    .renderingMode(.template)
                    .foregroundStyle(isHovering ? Palette.hoverStrong : Palette.tertiary)
                    .scaleEffect(isHovering ? 1.12 : 1)
            }
        }
    }
}

/// "Open…": a folder with a sheet of paper in it. Under the pointer the folder opens (the paper rises and tilts, the front
/// sinks) and the paper's asterisks turn red.
struct OpenFileTile: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LaunchTile(title: "Open…", action: action) { isHovering in
            let dark = scheme == .dark
            let shadow = Color.black.opacity(dark ? 0.30 : 0.14)
            // The back of the folder, with the soft shadow it casts.
            if let back = LaunchArt.image("open-file-1", dark: dark) {
                Image(nsImage: back).frame(width: 200, height: 200).shadow(color: shadow, radius: 9, x: 0, y: 7)
            }
            // The paper and its asterisks: they rise by 8.4 and tilt 1.6° about the paper's middle.
            ZStack {
                if let paper = LaunchArt.paper(dark: dark) {
                    Image(nsImage: paper).frame(width: 200, height: 200).shadow(color: shadow, radius: 2.5, x: 0, y: 18)
                }
                if let asterisks = LaunchArt.asterisks {
                    Image(nsImage: asterisks)
                        .renderingMode(.template)
                        .frame(width: 200, height: 200)
                        .foregroundStyle(isHovering ? Palette.hoverStrong : Palette.tertiary)
                }
            }
            .rotationEffect(.degrees(isHovering ? 1.6 : 0), anchor: UnitPoint(x: 0.57, y: 0.42))
            .offset(x: isHovering ? 1.5 : 0, y: isHovering ? -8.4 : 0)
            // The front of the folder: its top edge sinks by 7.5 (it is the bottom that stays).
            if let front = LaunchArt.image("open-file-3", dark: dark) {
                Image(nsImage: front)
                    .frame(width: 200, height: 200)
                    .scaleEffect(x: isHovering ? 123.0 / 122.0 : 1, y: isHovering ? 68.0 / 76.0 : 1, anchor: UnitPoint(x: 99.5 / 200, y: 158.452 / 200))
                    .shadow(color: shadow, radius: isHovering ? 6 : 3, x: 0, y: -1)
            }
        }
    }
}

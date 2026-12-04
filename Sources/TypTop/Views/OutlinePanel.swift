import SwiftUI
import TypTopCore

extension Notification.Name {
    /// Asks the editor to show a place in the text (userInfo "location": a UTF-16 offset).
    static let typtopGoToLocation = Notification.Name("TypTopGoToLocation")
}

/// The table of contents: the document's headings, indented by level. A click shows the heading in the editor.
struct OutlinePanel: View {
    let text: String

    private struct Item: Identifiable {
        let id: Int // where the heading starts
        let title: String
        let level: Int
    }

    private var items: [Item] {
        let headings = HeadingAnchors.headings(in: text)
        let anchors = HeadingAnchors.anchors(in: text) // (the same headings, in the same order, with their places)
        return zip(headings, anchors).map { Item(id: $1.location, title: $0.text, level: $0.level) }
    }

    var body: some View {
        let items = items
        let top = items.map(\.level).min() ?? 1 // the shallowest level is not indented, whatever it is
        VStack(alignment: .leading, spacing: 0) {
            Text("Contents")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider()
            if items.isEmpty {
                Text("No headings")
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(items) { item in
                            OutlineRow(title: item.title, depth: item.level - top, isTop: item.level == top) {
                                NotificationCenter.default.post(name: .typtopGoToLocation, object: nil, userInfo: ["location": item.id])
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
    }
}

private struct OutlineRow: View {
    let title: String
    let depth: Int
    let isTop: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title.isEmpty ? "Untitled" : title)
                .font(.system(size: 13, weight: isTop ? .medium : .regular))
                .foregroundStyle(isHovering ? Palette.primary : (isTop ? Palette.primary : Palette.secondary))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .padding(.trailing, 8)
                .padding(.leading, 8 + CGFloat(depth) * 14)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isHovering ? Palette.primary.opacity(0.06) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(title)
    }
}

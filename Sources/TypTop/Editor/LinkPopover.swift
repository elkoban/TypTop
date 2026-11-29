import AppKit
import SwiftUI
import TypTopCore

/// What the link editor edits: the link's text, where it goes (an address, or a heading of this document) and how
/// it is written. `result` is the link as it will be written back.
@MainActor
final class LinkEditorModel: ObservableObject {
    enum Target: Hashable { case address, heading }

    @Published var text: String
    @Published var target: Target
    @Published var address: String
    /// A heading's text as typed or picked (or an anchor, `#setup`).
    @Published var heading: String
    @Published var style: LinkMarkup.Style {
        didSet { if style == .reference, oldValue != .reference, label.isEmpty { label = suggestedLabel() } }
    }
    @Published var label: String

    let original: LinkMarkup
    let headings: [HeadingAnchors.Heading]
    private let document: String

    init(link: LinkMarkup, document: String) {
        original = link
        self.document = document
        headings = HeadingAnchors.headings(in: document)
        text = link.text
        style = link.style
        label = link.style == .reference ? link.label : ""
        if link.destination.hasPrefix("#") {
            target = .heading
            address = ""
            let fragment = String(link.destination.dropFirst())
            heading = headings.first { $0.slug == fragment.lowercased() }?.text ?? fragment
        } else {
            target = .address
            address = link.destination
            heading = ""
        }
    }

    /// The anchor the heading field gives: a heading of the document whose text (or anchor) it is, or the anchor a
    /// heading with that text will have.
    var headingAnchor: String {
        let typed = heading.trimmingCharacters(in: .whitespaces)
        if let match = matchingHeading { return match.slug }
        if typed.hasPrefix("#") { return String(typed.dropFirst()) }
        return HeadingAnchors.slug(typed)
    }

    var matchingHeading: HeadingAnchors.Heading? {
        let typed = heading.trimmingCharacters(in: .whitespaces)
        let wanted = typed.hasPrefix("#") ? String(typed.dropFirst()).lowercased() : typed.lowercased()
        return headings.first { $0.text.lowercased() == wanted || $0.slug == wanted }
    }

    /// Where the link goes. A web address typed without `https://` gets it: without, Markdown takes it for a file
    /// next to the document (on GitHub too).
    var destination: String {
        guard target == .address else { return "#" + headingAnchor }
        let typed = address.trimmingCharacters(in: .whitespaces)
        return LinkMarkup.webAddress(for: typed) ?? typed
    }

    /// The formats this link can have: an address-only link needs an address with a scheme (`https:` and the like).
    var styles: [LinkMarkup.Style] {
        target == .address && LinkMarkup.canBeAutolink(destination) ? [.inline, .reference, .autolink] : [.inline, .reference]
    }

    var effectiveStyle: LinkMarkup.Style { styles.contains(style) ? style : .inline }

    private func suggestedLabel() -> String {
        LinkMarkup.freeLabel(LinkMarkup.defaultLabel(for: text), for: destination, in: document)
    }

    var result: LinkMarkup {
        let style = effectiveStyle
        let trimmedLabel = label.trimmingCharacters(in: .whitespaces)
        return LinkMarkup(text: style == .autolink ? destination : text, destination: destination, title: original.title,
                          style: style, label: style == .reference ? (trimmedLabel.isEmpty ? suggestedLabel() : trimmedLabel) : "")
    }

    var canApply: Bool { !destination.isEmpty && destination != "#" && (effectiveStyle == .autolink || !text.isEmpty) }
}

/// The link editor: a small panel under the link.
struct LinkEditorView: View {
    @ObservedObject var model: LinkEditorModel
    /// Done (the edited link), Remove Link (nil) or Cancel (not called).
    var finish: (_ apply: Bool, _ link: LinkMarkup?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    caption("Text")
                    TextField("Link text", text: model.effectiveStyle == .autolink ? .constant(model.destination) : $model.text)
                        .disabled(model.effectiveStyle == .autolink)
                        .frame(minWidth: 268) // the fields' column: the width of the panel
                }
                GridRow {
                    caption("Link to")
                    Picker("Link to", selection: $model.target) {
                        Text("Address").tag(LinkEditorModel.Target.address)
                        Text("Heading").tag(LinkEditorModel.Target.heading)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.target == .address {
                    GridRow {
                        caption("Address")
                        TextField("https://example.com or notes.md", text: $model.address)
                    }
                } else {
                    GridRow {
                        caption("Heading")
                        HStack(spacing: 4) {
                            TextField("A heading in this document", text: $model.heading)
                            headingMenu
                        }
                        .frame(maxWidth: .infinity)
                    }
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        headingNote
                    }
                }
                GridRow {
                    caption("Format")
                    Picker("Format", selection: Binding(get: { model.effectiveStyle }, set: { model.style = $0 })) {
                        ForEach(model.styles, id: \.self) { style in Text(Self.name(of: style)).tag(style) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if model.effectiveStyle == .reference {
                    GridRow {
                        caption("Label")
                        TextField("Reference label", text: $model.label)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(markdownPreview)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Palette.secondary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Remove Link") { finish(true, nil) }
                    .typtopButton(.secondary)
                Spacer()
                Button("Cancel") { finish(false, nil) }
                    .typtopButton(.secondary)
                    .keyboardShortcut(.cancelAction)
                Button("Done") { finish(true, model.result) }
                    .typtopButton(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canApply)
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func caption(_ text: String) -> some View {
        Text(text).foregroundStyle(Palette.secondary).gridColumnAlignment(.trailing)
    }

    /// The document's headings, indented by level; picking one fills the field.
    private var headingMenu: some View {
        Menu {
            if model.headings.isEmpty {
                Text("No headings in this document")
            }
            ForEach(Array(model.headings.enumerated()), id: \.offset) { _, heading in
                Button(String(repeating: "    ", count: max(heading.level - 1, 0)) + heading.text) { model.heading = heading.text }
            }
        } label: {
            Image(systemName: "list.bullet")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose a heading")
    }

    @ViewBuilder private var headingNote: some View {
        let typed = !model.heading.trimmingCharacters(in: .whitespaces).isEmpty
        if typed {
            if model.matchingHeading != nil {
                Text("Scrolls to this heading").font(.caption).foregroundStyle(Palette.secondary)
            } else {
                Text("No such heading yet: it will work once you add one")
                    .font(.caption).foregroundStyle(Palette.secondary)
            }
        }
    }

    /// The Markdown the link will be (and its definition line, for a reference).
    private var markdownPreview: String {
        let link = model.result
        return link.style == .reference ? link.markdown + "\n" + link.definitionLine : link.markdown
    }

    static func name(of style: LinkMarkup.Style) -> String {
        switch style {
        case .inline: "Inline  [text](address)"
        case .reference: "Reference  [text][label]"
        case .autolink: "Address only  <address>"
        }
    }
}

// MARK: - Showing it

extension MarkdownTextView.Coordinator {
    /// Opens the link editor under the link. Done (or clicking elsewhere) writes the link back; Cancel or Esc don't.
    func editLink(_ hit: LinkHit) {
        guard let textView, textView.isEditable, let storage = textView.textStorage, hit.span < styler.spans.count else { return }
        let range = styler.spans[hit.span].range
        guard NSMaxRange(range) <= storage.length else { return }
        let document = storage.string
        let source = (document as NSString).substring(with: range)
        guard let link = LinkMarkup.parse(source, in: document) else { return }
        let model = LinkEditorModel(link: link, document: document)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        var done = false
        let finish: (Bool, LinkMarkup?) -> Void = { [weak self, weak popover] apply, new in
            guard !done else { return }
            done = true
            self?.linkEditor = nil
            self?.finishLinkEditor = nil
            if apply { self?.applyLinkEdit(range: range, source: source, old: link, new: new) }
            popover?.performClose(nil)
            self?.textView?.window?.makeFirstResponder(self?.textView)
        }
        let hosting = NSHostingController(rootView: LinkEditorView(model: model, finish: finish))
        // Its size is known before it is shown, so it's placed right under the link (shown at a size SwiftUI only
        // reported later, it sat too low until the next scroll); later changes (a row added) resize it in place.
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        let delegate = LinkPopoverDelegate { [weak model] in
            // Closed by clicking elsewhere: the changes count, as long as they make a link.
            guard let model, !done else { return }
            finish(model.canApply, model.result)
        }
        popover.delegate = delegate
        linkPopoverDelegate = delegate
        let anchor = hit.iconRect ?? hit.textRects.last ?? .zero
        presentLinkEditor?(popover, anchor, textView) ?? popover.show(relativeTo: anchor, of: textView, preferredEdge: .maxY)
        linkEditor = model
        finishLinkEditor = finish
    }

    /// Writes the edited link (`nil`: the link removed, its text kept) in place of `source` at `range`, as one undo
    /// step. Nothing happens when the text there changed meanwhile.
    func applyLinkEdit(range: NSRange, source: String, old: LinkMarkup, new: LinkMarkup?) {
        guard let textView, textView.isEditable, let storage = textView.textStorage, NSMaxRange(range) <= storage.length,
              (storage.string as NSString).substring(with: range) == source else { return }
        if let new, new == old { return }
        let edits = new.map { LinkMarkup.edits(replacing: range, old: old, with: $0, in: storage.string) }
            ?? [(range: range, text: old.text)]
        let selection = textView.selectedRange()
        let linkDelta = ((new?.markdown ?? old.text) as NSString).length - range.length
        textView.undoManager?.beginUndoGrouping()
        for edit in edits { // last first
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.text) else { continue }
            storage.replaceCharacters(in: edit.range, with: edit.text)
            textView.didChangeText()
        }
        textView.undoManager?.endUndoGrouping()
        textView.undoManager?.setActionName(new == nil ? "Remove Link" : "Edit Link")
        // A reference's definition was added or removed elsewhere: links anywhere can depend on it, which the restyle
        // around each edit doesn't see.
        restyle(normalizeCursor: false, rebuildTables: false)
        // The cursor stays where it was (after the link: moved along with it).
        var location = selection.location
        if location >= NSMaxRange(range) { location += linkDelta }
        textView.setSelectedRange(NSRange(location: min(max(location, 0), storage.length), length: 0))
    }
}

/// Tells when the link editor was closed by clicking elsewhere.
final class LinkPopoverDelegate: NSObject, NSPopoverDelegate {
    private let onClose: () -> Void
    init(onClose: @escaping () -> Void) { self.onClose = onClose }
    func popoverWillClose(_ notification: Notification) { onClose() }
}

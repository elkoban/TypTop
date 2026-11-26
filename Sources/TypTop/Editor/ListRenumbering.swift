import AppKit
import TypTopCore

/// Keeps numbered lists counting 1, 2, 3… as lines are added, removed or edited.
extension MarkdownTextView {
    struct OrderedListRecord {
        var start: Int
        var firstMarker: NSRange
    }

    struct PendingEdit {
        var range: NSRange          // replaced range, in the text before the edit
        var newLength: Int          // length of what replaced it
        var lists: [Int: OrderedListRecord] // ordered lists before the edit, by where they start
    }
}

extension MarkdownTextView.Coordinator {
    func capturePendingEdit(range: NSRange, replacement: String?) -> MarkdownTextView.PendingEdit? {
        guard styler.style == .formatted, !parent.readOnly,
              let storage = textView?.textStorage, storage.length == styler.spansLength else { return nil }
        let text = storage.string as NSString
        var lists: [Int: MarkdownTextView.OrderedListRecord] = [:]
        for span in styler.spans {
            guard case .orderedMarker(let id) = span.kind, NSMaxRange(span.range) <= text.length,
                  lists[id] == nil || span.range.location < lists[id]!.firstMarker.location,
                  let number = Self.number(in: text, marker: span.range) else { continue }
            lists[id] = .init(start: number, firstMarker: span.range)
        }
        return .init(range: range, newLength: (replacement ?? "").utf16.count, lists: lists)
    }

    static func number(in text: NSString, marker: NSRange) -> Int? {
        Int(text.substring(with: NSRange(location: marker.location, length: marker.length - 1)))
    }

    /// Renumbers the ordered lists the last edit touched. Returns whether the text changed.
    /// A list keeps the number it started with (so deleting item 1 makes the old item 2 the new 1),
    /// unless the edit was typing in that first number itself.
    @discardableResult
    func renumberListsAfterEdit() -> Bool {
        defer { pendingEdit = nil }
        guard let edit = pendingEdit, let textView, let storage = textView.textStorage, !edit.lists.isEmpty else { return false }
        let text = storage.string as NSString
        let spans = styler.spans
        let delta = edit.newLength - edit.range.length
        let editedNew = NSRange(location: edit.range.location, length: edit.newLength)

        var markers: [Int: [NSRange]] = [:]
        for span in spans {
            if case .orderedMarker(let id) = span.kind, NSMaxRange(span.range) <= text.length { markers[id, default: []].append(span.range) }
        }
        var replacements: [(NSRange, String)] = []
        for (id, ranges) in markers {
            let sorted = ranges.sorted { $0.location < $1.location }
            guard let first = sorted.first else { continue }
            // Where the list ends: the end of its last item.
            let end = sorted.compactMap { m in spans.first { $0.kind == .listItem(ordered: true) && $0.range.location == m.location }?.range }
                .map { NSMaxRange($0) }.max() ?? NSMaxRange(sorted.last!)
            guard editedNew.location <= end, NSMaxRange(editedNew) >= first.location else { continue } // not touched

            // Which list was this before the edit?
            var old = id < edit.range.location ? edit.lists[id] : edit.lists[id - delta]
            if old == nil {
                old = edit.lists.filter { $0.key >= edit.range.location && $0.key <= NSMaxRange(edit.range) }
                    .min { $0.key < $1.key }?.value // its first item was inside the edit
            }
            guard let old else { continue }
            let intersects = NSIntersectionRange(old.firstMarker, edit.range).length > 0
            let covers = edit.range.location <= old.firstMarker.location && NSMaxRange(edit.range) >= NSMaxRange(old.firstMarker)
            guard let firstNumber = Self.number(in: text, marker: first) else { continue }
            let start = (intersects && !covers) ? firstNumber : old.start // typing in the first number changes the start

            for (i, marker) in sorted.enumerated() {
                let digits = NSRange(location: marker.location, length: marker.length - 1)
                let wanted = String(start + i)
                if text.substring(with: digits) != wanted { replacements.append((digits, wanted)) }
            }
        }
        guard !replacements.isEmpty else { return false }

        var selection = textView.selectedRange()
        isRenumbering = true
        for (range, string) in replacements.sorted(by: { $0.0.location > $1.0.location }) { // last first: earlier ranges stay valid
            textView.insertText(string, replacementRange: range)
            if NSMaxRange(range) <= selection.location { selection.location += string.utf16.count - range.length }
        }
        isRenumbering = false
        textView.setSelectedRange(selection)
        return true
    }
}

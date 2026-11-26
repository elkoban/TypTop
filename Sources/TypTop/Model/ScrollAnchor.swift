import Foundation

/// Remembers the reading position of the open document so it survives switching view modes.
///
/// The position is a *source line*, not a scroll offset or percentage: the 0-based line of the
/// Markdown text shown at the top of the visible area, plus how far into that line's rendered
/// height the top edge is (e.g. `12.4` = 40% down through line 12). Every view can map a source
/// line to its own layout, so the same content ends up at the top whatever each view's sizes are.
@MainActor
final class ScrollAnchorStore {
    private var documentID: AnyHashable?
    private var line: Double?

    func set(_ line: Double, for documentID: AnyHashable) {
        self.documentID = documentID
        self.line = max(0, line)
    }

    /// The saved line for this document, or `nil` if none was saved for it (e.g. a different file).
    func line(for documentID: AnyHashable) -> Double? {
        documentID == self.documentID ? line : nil
    }
}

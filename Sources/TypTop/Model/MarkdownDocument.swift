import Foundation

/// A Markdown file that is read from and written back to its original location on disk.
struct MarkdownDocument: Equatable, Identifiable {
    /// Stable identity for the open document (survives Save As and reloads, unlike the URL).
    var id = UUID()
    /// `nil` for a new, never-saved document.
    var url: URL?
    var text: String
    /// The text as it was last loaded or saved; used to detect unsaved changes.
    var savedText: String
    /// Modification date of the file when we last read/wrote it; used to pick up external edits.
    var fileModificationDate: Date?
    /// macOS's reference to the file itself, to find it again if it is moved or renamed (see `FileTrail`). Renewed
    /// whenever the file is read or written.
    var fileBookmark: Data?

    init(url: URL? = nil, text: String = "") {
        self.url = url
        self.text = text
        self.savedText = text
        self.fileModificationDate = url.flatMap(Self.modificationDate(of:))
        self.fileBookmark = url.flatMap(FileTrail.bookmark(for:))
    }

    var isDirty: Bool { text != savedText }

    var displayName: String { url?.lastPathComponent ?? "Untitled" }

    static func load(from url: URL) throws -> MarkdownDocument {
        var encoding = String.Encoding.utf8
        let text: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            text = utf8
        } else {
            text = try String(contentsOf: url, usedEncoding: &encoding)
        }
        return MarkdownDocument(url: url, text: text)
    }

    /// Writes the text to `url` (the file is replaced at the same path).
    mutating func write(to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        self.url = url
        self.savedText = text
        self.fileModificationDate = Self.modificationDate(of: url)
        self.fileBookmark = FileTrail.bookmark(for: url)
    }

    /// Read from the disk every time. (A URL's `resourceValues` are cached in the URL: asked through the same URL, the
    /// date never moves on, and a change by another app goes unnoticed.)
    static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}

import Foundation

/// A test document in `Tests/TypTopTests/Fixtures` (part of the repository, unlike the local `Samples/` folder).
func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures").appendingPathComponent(name)
}

/// The text of a test document (see `fixture`).
func fixtureText(_ name: String) throws -> String {
    try String(contentsOf: fixture(name), encoding: .utf8)
}

/// A file of the project itself (`Support/Fonts`, `Support/AppIcon.png`…), wherever the project is.
func projectFile(_ path: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(path)
}

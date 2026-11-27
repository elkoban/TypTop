import AppKit

/// The typeface used for the text of documents (not for the app's own interface).
enum EditorFont: String, CaseIterable, Identifiable {
    /// Atkinson Hyperlegible Next, designed for legibility. Bundled with the app.
    case atkinson
    /// The system font (San Francisco).
    case system

    var id: Self { self }

    var title: String {
        switch self {
        case .atkinson: "Atkinson Hyperlegible Next"
        case .system: "System (SF Pro)"
        }
    }

    /// The font family's name, for fonts that aren't the system font.
    var familyName: String? {
        self == .atkinson ? "Atkinson Hyperlegible Next" : nil
    }

    /// The matching monospaced family, used for the source view: Atkinson Hyperlegible Mono for Atkinson.
    var monoFamilyName: String? {
        self == .atkinson ? "Atkinson Hyperlegible Mono" : nil
    }

    /// Whether the font can be used right now (the system font always can).
    var isAvailable: Bool {
        guard let familyName else { return true }
        // Looked up directly: the font manager's family list can lag behind a just-registered font.
        let probe = NSFontDescriptor(fontAttributes: [.family: familyName])
        return NSFont(descriptor: probe, size: 12)?.familyName == familyName
    }

    /// The font at a size and weight. Falls back to the system font if this font isn't available.
    func font(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let familyName, isAvailable {
            let descriptor = NSFontDescriptor(fontAttributes: [
                .family: familyName,
                .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
            ])
            if let font = NSFont(descriptor: descriptor, size: size) { return font }
        }
        return .systemFont(ofSize: size, weight: weight)
    }

    /// The monospaced font at a size and weight: the family's own mono (Atkinson Hyperlegible Mono) when it is installed,
    /// otherwise the system's monospaced font.
    func monoFont(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let monoFamilyName {
            let descriptor = NSFontDescriptor(fontAttributes: [
                .family: monoFamilyName,
                .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
            ])
            if let font = NSFont(descriptor: descriptor, size: size), font.familyName == monoFamilyName { return font }
        }
        return .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Makes the fonts shipped inside the app (`Resources/Fonts`) available for this process.
    @MainActor
    static func registerBundledFonts(in bundle: Bundle = .main) {
        guard let folder = bundle.resourceURL?.appendingPathComponent("Fonts") else { return }
        registerFonts(in: folder)
    }

    /// Makes every `.otf` / `.ttf` file in `folder` available to this process.
    static func registerFonts(in folder: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let fonts = files.filter { ["otf", "ttf"].contains($0.pathExtension.lowercased()) }
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true, nil)
    }
}

/// The editor typography in use: the typeface and how loose or tight the spacing is. Set by the app's settings.
enum Typography {
    nonisolated(unsafe) static var current: EditorFont = .atkinson

    /// Spacing steps, from 1 (tightest) to 6 (loosest). Step 3 is the default.
    static let spacingSteps = 1...6
    static let defaultSpacingStep = 3
    nonisolated(unsafe) static var spacingStep = defaultSpacingStep

    /// How much extra space there is around lines and paragraphs, relative to the default (step 3 = 1).
    /// It scales the line height above the text and the space between paragraphs and around headings.
    static func spacingScale(forStep step: Int) -> CGFloat {
        let scales: [CGFloat] = [0.4, 0.7, 1.0, 1.3, 1.6, 1.9]
        return scales[min(max(step, 1), 6) - 1]
    }

    static func font(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        current.font(ofSize: size, weight: weight)
    }

    /// The monospaced font of the source view.
    static func monoFont(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        current.monoFont(ofSize: size, weight: weight)
    }
}

extension Notification.Name {
    /// Posted when the editor font changes, so text views restyle with it.
    static let typtopTypographyChanged = Notification.Name("TypTopTypographyChanged")
}

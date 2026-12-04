import AppKit
import TypTopCore

/// Light, dark, or whatever the system is set to.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    /// `nil` follows the system.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension Notification.Name {
    /// Posted when TypTop's own syntax is turned on or off, so text views restyle and the menus follow.
    static let typtopSyntaxChanged = Notification.Name("TypTopSyntaxChanged")
}

/// User preferences shown in the Settings window. (Auto Save lives on `AppState`, which acts on it.)
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings(applyingToApp: true)

    private static let appearanceKey = "appearanceMode"
    private static let themeKey = "colorTheme"
    private static let fontKey = "editorFont"
    private static let spacingKey = "typographySpacingStep"
    private static let customSyntaxKey = "customSyntax"

    @Published var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: Self.appearanceKey)
            if applyingToApp { applyAppearance() }
        }
    }

    @Published var theme: Theme {
        didSet {
            defaults.set(theme.rawValue, forKey: Self.themeKey)
            if applyingToApp {
                Palette.theme = theme
                NotificationCenter.default.post(name: .typtopThemeChanged, object: nil)
            }
        }
    }

    /// The typeface of documents.
    @Published var editorFont: EditorFont {
        didSet {
            defaults.set(editorFont.rawValue, forKey: Self.fontKey)
            if applyingToApp {
                Typography.current = editorFont
                NotificationCenter.default.post(name: .typtopTypographyChanged, object: nil)
            }
        }
    }

    /// How loose the formatted text is, 1 (tightest) to 6 (loosest). 3 is the default.
    @Published var spacingStep: Int {
        didSet {
            let clamped = min(max(spacingStep, Typography.spacingSteps.lowerBound), Typography.spacingSteps.upperBound)
            if clamped != spacingStep { spacingStep = clamped; return }
            defaults.set(spacingStep, forKey: Self.spacingKey)
            if applyingToApp {
                Typography.spacingStep = spacingStep
                NotificationCenter.default.post(name: .typtopTypographyChanged, object: nil)
            }
        }
    }

    /// Whether TypTop's own syntax is read and offered: `==highlight==`, `~subscript~` and `^superscript^`. Not part of standard
    /// Markdown: other apps show it as plain text, or `~text~` struck out (GitHub).
    @Published var customSyntax: Bool {
        didSet {
            defaults.set(customSyntax, forKey: Self.customSyntaxKey)
            if applyingToApp {
                MarkdownSpanParser.customSyntax = customSyntax
                NotificationCenter.default.post(name: .typtopSyntaxChanged, object: nil)
            }
        }
    }

    private let defaults: UserDefaults
    /// Only the app's own instance changes the app's appearance and colours; test instances stay inert.
    private let applyingToApp: Bool

    init(defaults: UserDefaults = .standard, applyingToApp: Bool = false) {
        self.defaults = defaults
        self.applyingToApp = applyingToApp
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(AppearanceMode.init) ?? .system
        theme = defaults.string(forKey: Self.themeKey).flatMap(Theme.init) ?? .typtop
        editorFont = defaults.string(forKey: Self.fontKey).flatMap(EditorFont.init) ?? .atkinson
        let saved = defaults.object(forKey: Self.spacingKey) as? Int ?? Typography.defaultSpacingStep
        spacingStep = min(max(saved, Typography.spacingSteps.lowerBound), Typography.spacingSteps.upperBound)
        customSyntax = defaults.object(forKey: Self.customSyntaxKey) as? Bool ?? true
        if applyingToApp {
            MarkdownSpanParser.customSyntax = customSyntax
            Palette.theme = theme
            Typography.current = editorFont
            Typography.spacingStep = spacingStep
        }
    }

    /// Applies the saved appearance to the app (call once the application exists).
    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }
}

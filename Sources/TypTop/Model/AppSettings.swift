import AppKit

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

/// User preferences shown in the Settings window. (Auto Save lives on `AppState`, which acts on it.)
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings(applyingToApp: true)

    private static let appearanceKey = "appearanceMode"
    private static let themeKey = "colorTheme"
    private static let fontKey = "editorFont"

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
                NotificationCenter.default.post(name: .typtopFontChanged, object: nil)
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
        if applyingToApp {
            Palette.theme = theme
            Typography.current = editorFont
        }
    }

    /// Applies the saved appearance to the app (call once the application exists).
    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }
}

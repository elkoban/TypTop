import AppKit
import SwiftUI

/// The colour themes the app can use.
enum Theme: String, CaseIterable, Identifiable {
    /// TypTop's own palette: warm greys, a sand tint for code.
    case typtop
    /// The system's label colours.
    case macOS

    var id: Self { self }
    var title: String {
        switch self {
        case .typtop: "TypTop"
        case .macOS: "macOS"
        }
    }
}

extension Notification.Name {
    /// Posted when the theme changes, so text views restyle and redraw.
    static let typtopThemeChanged = Notification.Name("TypTopThemeChanged")
}

/// The colours used across the app, resolved for the current theme (and light or dark appearance).
/// Colours are read when something is styled or drawn, so changing `theme` and restyling is enough.
enum Palette {
    /// The theme in use. Set by the app's settings.
    nonisolated(unsafe) static var theme: Theme = .typtop

    /// Main text: file contents, selected and hovered sidebar items, and the ink of hover/selection backgrounds.
    static var primaryNS: NSColor { primaryNS(for: theme) }
    /// Quieter elements: quotes, struck-out text, unselected sidebar items, section titles and their icons.
    static var secondaryNS: NSColor { secondaryNS(for: theme) }
    /// Syntax characters while they're shown (`#`, `**`, backticks, list markers…).
    static var tertiaryNS: NSColor { tertiaryNS(for: theme) }
    /// The box behind inline code and code blocks.
    static var codeBackgroundNS: NSColor { codeBackgroundNS(for: theme) }

    static var primary: Color { Color(nsColor: primaryNS) }
    static var secondary: Color { Color(nsColor: secondaryNS) }
    static var tertiary: Color { Color(nsColor: tertiaryNS) }

    /// The highlight colour: ticked checkboxes, the text cursor, selections, buttons and switches.
    /// (The macOS theme uses the system's accent colour, which is blue by default.)
    static var accentNS: NSColor { accentNS(for: theme) }
    /// The background of selected text.
    static var selectionNS: NSColor { selectionNS(for: theme) }
    static var accent: Color { Color(nsColor: accentNS) }

    /// A horizontal rule: sand in the TypTop theme, the system's tertiary label colour in the macOS theme.
    static var ruleNS: NSColor { ruleNS(for: theme) }
    static func ruleNS(for theme: Theme) -> NSColor { theme == .typtop ? sandNS : .tertiaryLabelColor }

    /// The outline of an unticked checkbox.
    static var checkboxOutlineNS: NSColor { checkboxOutlineNS(for: theme) }
    static func checkboxOutlineNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopTertiary : .secondaryLabelColor }

    static func accentNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopAccent : .controlAccentColor }
    static func selectionNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopSelection : .selectedTextBackgroundColor }

    static func primaryNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopPrimary : .textColor }
    static func secondaryNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopSecondary : .secondaryLabelColor }
    static func tertiaryNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopTertiary : .tertiaryLabelColor }
    static func codeBackgroundNS(for theme: Theme) -> NSColor { theme == .typtop ? typtopCodeBackground : systemCodeBackground }

    // MARK: TypTop theme (light values as designed; the dark ones are the same idea inverted)

    private static let typtopPrimary = dynamic(light: 0x1A1918, dark: 0xF2F0EC)
    private static let typtopSecondary = dynamic(light: 0x63615C, dark: 0xA29F98)
    private static let typtopAccent = dynamic(light: 0xB85D43, dark: 0xD9795D)
    /// The accent as a translucent wash behind selected text. (Built per appearance, not with
    /// `withAlphaComponent`, which would fix it to the appearance at that moment.)
    private static let typtopSelection = dynamic(light: 0xB85D43, dark: 0xD9795D, alpha: 0.28)
    private static let typtopTertiary = dynamic(light: 0x98938C, dark: 0x76736D)
    /// A warm tan for tinted backgrounds, at 16% for code.
    static let sandNS = NSColor(srgbRed: 0xA8 / 255, green: 0x9B / 255, blue: 0x7A / 255, alpha: 1)
    private static let typtopCodeBackground = sandNS.withAlphaComponent(0.16)

    // MARK: macOS theme

    /// Ink at 12%: dark on light, light on dark. (Built per appearance: `withAlphaComponent` on a system
    /// colour fixes it to the appearance at that moment, which left it dark on dark backgrounds.)
    private static let systemCodeBackground = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(white: isDark ? 1 : 0, alpha: 0.12)
    }

    private static func dynamic(light: Int, dark: Int, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
    }
}

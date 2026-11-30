import AppKit
import SwiftUI

/// The colour themes the app can use.
enum Theme: String, CaseIterable, Identifiable {
    /// TypTop's own palette: warm stone greys, red for what stands out (see `Samples/Color Palette.md`).
    case typtop
    /// The system's colours.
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

/// The colours used across the app, resolved for the current theme and for light or dark appearance. Colours are
/// read when something is styled or drawn, so changing `theme` and restyling is enough.
///
/// The TypTop theme follows `Samples/Color Palette.md`: a few primitives (the stones, red, white), and semantic colours
/// built from them that the components use. The macOS theme gives each semantic colour its closest system colour.
enum Palette {
    /// The theme in use. Set by the app's settings.
    nonisolated(unsafe) static var theme: Theme = .typtop

    // MARK: Primitives

    static let stone200 = 0xE2DFD7
    static let stone500 = 0x8B8174
    static let stone800 = 0x2C2C28
    static let stone925 = 0x1A1918
    static let stone975 = 0x121211
    static let red = 0xFF4925
    static let white = 0xFFFFFF

    // MARK: Accents

    /// What stands for the page's own ink: bullets, numbers, ticked checkboxes, the primary button.
    static var primaryAccentNS: NSColor { pick(typtopPrimaryAccent, .labelColor) }
    /// The bar of a quote.
    static var secondaryAccentNS: NSColor { pick(typtopSecondaryAccent, .secondaryLabelColor) }
    /// What stands out, used rarely: the text cursor, selected text, links.
    static var rareAccentNS: NSColor { pick(typtopRareAccent, .controlAccentColor) }

    // MARK: Text

    /// The text of the document, and of selected or hovered sidebar items.
    static var primaryNS: NSColor { pick(typtopPrimary, .textColor) }
    /// The body text of a document: paragraphs, lists, quotes, code, table cells. A little softer than `primary`, which
    /// headings, a toggle's summary and a definition's term keep.
    static var bodyNS: NSColor { pick(typtopBody, .textColor) }
    /// Quieter text: quotes, toggle details, struck-out text, sidebar items, labels.
    static var secondaryNS: NSColor { pick(typtopSecondary, .secondaryLabelColor) }
    /// The quietest text: a code block's language.
    static var tertiaryNS: NSColor { pick(typtopTertiary, .tertiaryLabelColor) }
    /// Text and symbols on `primaryAccent` (the primary button, the tick of a checkbox).
    static var onAccentNS: NSColor { pick(typtopOnAccent, .white) }
    /// Markdown syntax while it's shown (`#`, `**`, backticks…).
    static var syntaxNS: NSColor { pick(typtopSyntax, .tertiaryLabelColor) }

    // MARK: Backgrounds

    /// The page.
    static var canvasNS: NSColor { pick(typtopCanvas, .textBackgroundColor) }
    /// Tinted areas: code, quotes, table headers, the secondary button, heading labels.
    static var subtleBackgroundNS: NSColor { pick(typtopSubtleBackground, systemSubtleBackground) }
    /// A small control standing on a tinted area (the copy button of a code block, a lit heading label).
    static var raisedNS: NSColor { pick(typtopRaised, .controlBackgroundColor) }

    // MARK: States

    /// Behind a control under the pointer.
    static var hoverSubtleNS: NSColor { pick(typtopHoverSubtle, systemHoverSubtle) }
    /// A strong control under the pointer, and text that lights up (a toggle's summary).
    static var hoverStrongNS: NSColor { pick(typtopHoverStrong, .controlAccentColor) }
    /// Behind a selected row or column of a table, or a selected sidebar item.
    static var selectionWashNS: NSColor { pick(typtopSelectionWash, systemSelectionWash) }
    /// The outline of a selected block, and where a dragged block will go.
    static var selectionBorderNS: NSColor { pick(typtopSelectionBorder, .controlAccentColor) }
    /// Behind selected text: the rare accent, faint.
    static var textSelectionNS: NSColor { pick(typtopTextSelection, .selectedTextBackgroundColor) }

    /// Behind highlighted text (`==text==`): a highlighter's yellow.
    static var highlightNS: NSColor { pick(typtopHighlight, systemHighlight) }

    // MARK: Border

    /// Table lines, the outline of a table handle and of an unticked checkbox, the line beside toggle details.
    static var borderNS: NSColor { pick(typtopBorder, .separatorColor) }

    // MARK: SwiftUI

    static var primary: Color { Color(nsColor: primaryNS) }
    static var secondary: Color { Color(nsColor: secondaryNS) }
    static var tertiary: Color { Color(nsColor: tertiaryNS) }
    static var primaryAccent: Color { Color(nsColor: primaryAccentNS) }
    static var rareAccent: Color { Color(nsColor: rareAccentNS) }
    static var onAccent: Color { Color(nsColor: onAccentNS) }
    static var subtleBackground: Color { Color(nsColor: subtleBackgroundNS) }
    static var hoverSubtle: Color { Color(nsColor: hoverSubtleNS) }
    static var hoverStrong: Color { Color(nsColor: hoverStrongNS) }
    static var selectionWash: Color { Color(nsColor: selectionWashNS) }
    static var border: Color { Color(nsColor: borderNS) }
    /// The tint of buttons and switches: the system's accent in the macOS theme.
    static var tint: Color? { theme == .typtop ? primaryAccent : nil }

    // MARK: TypTop theme (light as designed; the dark values are chosen to match)

    private static let typtopPrimaryAccent = dynamic(light: stone975, dark: stone200)
    private static let typtopSecondaryAccent = dynamic(light: stone500, dark: stone500)
    private static let typtopRareAccent = dynamic(light: red, dark: red)

    private static let typtopPrimary = dynamic(light: stone925, dark: stone200)
    private static let typtopBody = dynamic(light: stone925, dark: stone200, alpha: 0.85)
    private static let typtopSecondary = dynamic(light: stone925, dark: stone200, alpha: 0.7)
    private static let typtopTertiary = dynamic(light: stone925, dark: stone200, alpha: 0.4)
    private static let typtopOnAccent = dynamic(light: white, dark: stone925)
    private static let typtopSyntax = dynamic(light: stone500, dark: stone500, alpha: 0.7)

    private static let typtopCanvas = dynamic(light: white, dark: stone975)
    private static let typtopSubtleBackground = dynamic(light: stone500, dark: stone500, alpha: 0.10, darkAlpha: 0.16)
    private static let typtopRaised = dynamic(light: white, dark: stone800)

    private static let typtopHoverSubtle = dynamic(light: red, dark: red, alpha: 0.10, darkAlpha: 0.16)
    private static let typtopHoverStrong = dynamic(light: red, dark: red)
    private static let typtopSelectionWash = dynamic(light: stone500, dark: stone500, alpha: 0.24, darkAlpha: 0.30)
    private static let typtopSelectionBorder = dynamic(light: red, dark: red)
    private static let typtopTextSelection = dynamic(light: red, dark: red, alpha: 0.18, darkAlpha: 0.32)

    private static let typtopBorder = dynamic(light: stone200, dark: stone800)
    private static let typtopHighlight = dynamic(light: 0xFFE14D, dark: 0xFFD23F, alpha: 0.55, darkAlpha: 0.28)

    // MARK: macOS theme

    /// Ink at 8%: dark on light, light on dark.
    private static let systemSubtleBackground = NSColor(name: nil) { appearance in
        NSColor(white: isDark(appearance) ? 1 : 0, alpha: 0.08)
    }
    private static let systemHoverSubtle = faded(.controlAccentColor, 0.12)
    private static let systemSelectionWash = faded(.controlAccentColor, 0.20)
    private static let systemHighlight = faded(.systemYellow, 0.4)

    // MARK: Making them

    private static func pick(_ typtop: NSColor, _ macOS: NSColor) -> NSColor { theme == .typtop ? typtop : macOS }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// A colour for light and one for dark appearance. (Built per appearance, not with `withAlphaComponent`, which
    /// fixes a dynamic colour to the appearance at that moment.)
    private static func dynamic(light: Int, dark: Int, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark_ = isDark(appearance)
            let hex = dark_ ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: dark_ ? (darkAlpha ?? alpha) : alpha)
        }
    }

    /// A system colour at `alpha`, still following the appearance (and the user's accent colour).
    private static func faded(_ color: NSColor, _ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = color
            appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
            return resolved.withAlphaComponent(alpha)
        }
    }

    /// What `read` gives with `theme` in use (the theme in use is put back afterwards).
    static func with<T>(_ theme: Theme, _ read: () throws -> T) rethrows -> T {
        let current = self.theme
        self.theme = theme
        defer { self.theme = current }
        return try read()
    }

    /// `color` at `alpha`, resolved per appearance (for one-off fades of a palette colour).
    static func fade(_ color: NSColor, _ alpha: CGFloat) -> NSColor { faded(color, alpha) }
}

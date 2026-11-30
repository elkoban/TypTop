import AppKit
import Foundation
import SwiftUI
import Testing
@testable import TypTop

@MainActor
@Suite struct AppSettingsTests {
    private func makeDefaults() -> UserDefaults { UserDefaults(suiteName: "AppSettingsTests-\(UUID().uuidString)")! }

    @Test func defaultsAreSystemAppearanceAndTypTopTheme() {
        let s = AppSettings(defaults: makeDefaults())
        #expect(s.appearance == .system)
        #expect(s.theme == .typtop)
        #expect(AppearanceMode.system.nsAppearance == nil)
        #expect(AppearanceMode.light.nsAppearance?.name == .aqua)
        #expect(AppearanceMode.dark.nsAppearance?.name == .darkAqua)
    }

    @Test func choicesAreRemembered() {
        let defaults = makeDefaults()
        let s = AppSettings(defaults: defaults)
        s.appearance = .dark
        s.theme = .macOS
        let again = AppSettings(defaults: defaults)
        #expect(again.appearance == .dark)
        #expect(again.theme == .macOS)
    }

    @Test func themesHaveTheirOwnColours() {
        // TypTop: its own palette. macOS: the system's colours.
        #expect(Palette.with(.macOS) { Palette.primaryNS } == NSColor.textColor)
        #expect(Palette.with(.macOS) { Palette.secondaryNS } == NSColor.secondaryLabelColor)
        #expect(Palette.with(.macOS) { Palette.tertiaryNS } == NSColor.tertiaryLabelColor)
        #expect(Palette.with(.macOS) { Palette.rareAccentNS } == NSColor.controlAccentColor)
        #expect(Palette.with(.typtop) { Palette.primaryNS } != Palette.with(.macOS) { Palette.primaryNS })
        #expect(Palette.with(.typtop) { Palette.subtleBackgroundNS } != Palette.with(.macOS) { Palette.subtleBackgroundNS })
        // Same colour objects every time, so styled text can be compared against them.
        #expect(Palette.with(.typtop) { Palette.syntaxNS } === Palette.with(.typtop) { Palette.syntaxNS })
    }

    @Test func macOSSubtleBackgroundShowsInLightAndDarkMode() throws {
        func resolved(_ name: NSAppearance.Name) throws -> (white: CGFloat, alpha: CGFloat) {
            var result: NSColor?
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                result = Palette.with(.macOS) { Palette.subtleBackgroundNS }.usingColorSpace(.sRGB)
            }
            let c = try #require(result)
            return (c.redComponent, c.alphaComponent)
        }
        let light = try resolved(.aqua), dark = try resolved(.darkAqua)
        #expect(light.white < 0.2 && light.alpha > 0)   // dark wash on a light page
        #expect(dark.white > 0.8 && dark.alpha > 0)     // light wash on a dark page
    }

    /// The TypTop theme is the palette in `Samples/Color Palette.md`.
    @Test func typtopColoursAreThePalettes() throws {
        func rgba(_ color: NSColor, _ name: NSAppearance.Name) throws -> [Int] {
            var c: NSColor?
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { c = color.usingColorSpace(.sRGB) }
            let s = try #require(c)
            return [s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent].map { Int(($0 * 255).rounded()) }
        }
        func hex(_ h: Int, _ alpha: Double = 1) -> [Int] { [(h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF, Int((alpha * 255).rounded())] }
        try Palette.with(.typtop) {
            #expect(try rgba(Palette.primaryNS, .aqua) == hex(0x1A1918))            // stone-925
            #expect(try rgba(Palette.primaryNS, .darkAqua) == hex(0xE2DFD7))        // stone-200
            #expect(try rgba(Palette.bodyNS, .aqua) == hex(0x1A1918, 0.85))         // body text
            #expect(try rgba(Palette.secondaryNS, .aqua) == hex(0x1A1918, 0.7))
            #expect(try rgba(Palette.tertiaryNS, .aqua) == hex(0x1A1918, 0.4))
            #expect(try rgba(Palette.primaryAccentNS, .aqua) == hex(0x121211))      // stone-975
            #expect(try rgba(Palette.primaryAccentNS, .darkAqua) == hex(0xE2DFD7))
            #expect(try rgba(Palette.secondaryAccentNS, .aqua) == hex(0x8B8174))    // stone-500
            #expect(try rgba(Palette.rareAccentNS, .aqua) == hex(0xFF4925))         // red
            #expect(try rgba(Palette.canvasNS, .aqua) == hex(0xFFFFFF))
            #expect(try rgba(Palette.canvasNS, .darkAqua) == hex(0x121211))
            #expect(try rgba(Palette.subtleBackgroundNS, .aqua) == hex(0x8B8174, 0.1))
            #expect(try rgba(Palette.hoverSubtleNS, .aqua) == hex(0xFF4925, 0.1))
            #expect(try rgba(Palette.selectionWashNS, .aqua) == hex(0x8B8174, 0.24))
            #expect(try rgba(Palette.borderNS, .aqua) == hex(0xE2DFD7))
            #expect(try rgba(Palette.borderNS, .darkAqua) == hex(0x2C2C28))         // stone-800
            #expect(try rgba(Palette.syntaxNS, .aqua) == hex(0x8B8174, 0.7))
            #expect(try rgba(Palette.onAccentNS, .aqua) == hex(0xFFFFFF))
            // Selected text: the rare accent, faint, in both appearances.
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                let c = try rgba(Palette.textSelectionNS, name)
                #expect(Array(c.prefix(3)) == Array(hex(0xFF4925).prefix(3)) && c[3] > 25 && c[3] < 128)
            }
        }
    }

    @Test func editorFontDefaultsToAtkinsonAndIsRemembered() {
        let defaults = makeDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.editorFont == .atkinson)
        s.editorFont = .system
        #expect(AppSettings(defaults: defaults).editorFont == .system)
    }

    @Test func systemFontIsTheSystemFontAndMissingFontsFallBackToIt() {
        let system = NSFont.systemFont(ofSize: 16)
        #expect(EditorFont.system.font(ofSize: 16).fontName == system.fontName)
        #expect(EditorFont.system.isAvailable)
        // Whether or not Atkinson is registered at this moment, asking for it yields a usable font of the right size.
        let atkinson = EditorFont.atkinson.font(ofSize: 20, weight: .bold)
        #expect(atkinson.pointSize == 20)
        #expect(atkinson.familyName == "Atkinson Hyperlegible Next" || atkinson.fontName == NSFont.systemFont(ofSize: 20, weight: .bold).fontName)
    }

    @Test func theBundledAtkinsonFontsLoadWithTheirWeightsAndItalics() throws {
        // Support/Fonts is copied into the app by build.sh; here it is registered straight from the repo.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Fonts")
        EditorFont.registerFonts(in: folder)
        #expect(EditorFont.atkinson.isAvailable)
        let f = EditorFont.atkinson
        #expect(f.font(ofSize: 16).fontName == "AtkinsonHyperlegibleNext-Regular")
        #expect(f.font(ofSize: 16, weight: .bold).fontName == "AtkinsonHyperlegibleNext-Bold")
        #expect(f.font(ofSize: 16, weight: .semibold).fontName == "AtkinsonHyperlegibleNext-SemiBold")
        // Italic and bold-italic, as the styler asks for them (it adds traits to the current font).
        let italic = NSFontManager.shared.convert(f.font(ofSize: 16), toHaveTrait: .italicFontMask)
        #expect(italic.fontName == "AtkinsonHyperlegibleNext-Italic")
        let boldItalic = NSFontManager.shared.convert(f.font(ofSize: 16, weight: .bold), toHaveTrait: .italicFontMask)
        #expect(boldItalic.fontName == "AtkinsonHyperlegibleNext-BoldItalic")
    }

    @Test func spacingHasSixStepsWithTheCurrentLookAsStepThree() {
        let scales = Typography.spacingSteps.map { Typography.spacingScale(forStep: $0) }
        #expect(scales.count == 6)
        #expect(scales == scales.sorted())                          // tighter to looser
        #expect(Typography.defaultSpacingStep == 3)
        #expect(Typography.spacingScale(forStep: 3) == 1)           // step 3 is exactly the previous spacing
        #expect(Typography.spacingScale(forStep: 0) == scales[0])   // out of range values are clamped
        #expect(Typography.spacingScale(forStep: 9) == scales[5])
        let s = AppSettings(defaults: makeDefaults())
        #expect(s.spacingStep == 3)
    }

    @Test func spacingChoiceIsRememberedAndClamped() {
        let defaults = makeDefaults()
        let s = AppSettings(defaults: defaults)
        s.spacingStep = 5
        #expect(AppSettings(defaults: defaults).spacingStep == 5)
        s.spacingStep = 99
        #expect(s.spacingStep == 6)
        s.spacingStep = -4
        #expect(s.spacingStep == 1)
        defaults.set(42, forKey: "typographySpacingStep")
        #expect(AppSettings(defaults: defaults).spacingStep == 6)
    }

    @Test func inertInstancesDoNotChangeTheApp() {
        let before = Palette.theme
        let s = AppSettings(defaults: makeDefaults())
        s.theme = .macOS
        #expect(Palette.theme == before)
    }

    @Test func autoSaveIsNoLongerInTheMenuBar() {
        _ = NSApplication.shared // the menu code uses NSApp, which only exists once the application object is created
        let menu = MainMenu.build(target: AppDelegate())
        func titles(_ m: NSMenu) -> [String] { m.items.flatMap { [$0.title] + ($0.submenu.map(titles) ?? []) } }
        #expect(!titles(menu).contains("Auto Save"))
        #expect(titles(menu).contains("Settings…"))
    }

    @Test func settingsViewHasAPageForEachArea() {
        #expect(SettingsPage.allCases.map(\.title) == ["General", "Appearance", "Typography", "Markdown"])
        let state = AppState(defaults: makeDefaults())
        let host = NSHostingView(rootView: SettingsView(state: state, settings: AppSettings(defaults: makeDefaults())))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0)
    }

    @Test func theSourceViewUsesAtkinsonMonoForAtkinsonAndTheSystemMonoOtherwise() throws {
        EditorFont.registerFonts(in: URL(fileURLWithPath: "/Users/eldar/TypTop2/Support/Fonts"))
        let mono = EditorFont.atkinson.monoFont(ofSize: 14)
        #expect(mono.fontName == "AtkinsonHyperlegibleMono-Regular" && mono.isFixedPitch)
        #expect(EditorFont.atkinson.monoFont(ofSize: 14, weight: .bold).fontName == "AtkinsonHyperlegibleMono-Bold")
        #expect(EditorFont.system.monoFont(ofSize: 14).fontName == NSFont.monospacedSystemFont(ofSize: 14, weight: .regular).fontName)
    }

    @Test func codeBlocksAndInlineCodeUseAtkinsonMonoToo() {
        EditorFont.registerFonts(in: URL(fileURLWithPath: "/Users/eldar/TypTop2/Support/Fonts"))
        let styler = LiveMarkdownStyler()
        let storage = NSTextStorage(string: "`inline` and\n\n```\ncode\n```\n")
        styler.restyle(storage, selection: NSRange(location: storage.length, length: 0))
        for needle in ["inline", "code\n"] {
            let font = storage.attribute(.font, at: (storage.string as NSString).range(of: needle).location, effectiveRange: nil) as? NSFont
            #expect(font?.familyName == "Atkinson Hyperlegible Mono", "\(needle)")
        }
    }
}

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
        // TypTop: its own palette. macOS: the system's label colours.
        #expect(Palette.primaryNS(for: .macOS) == NSColor.textColor)
        #expect(Palette.secondaryNS(for: .macOS) == NSColor.secondaryLabelColor)
        #expect(Palette.tertiaryNS(for: .macOS) == NSColor.tertiaryLabelColor)
        #expect(Palette.primaryNS(for: .typtop) != Palette.primaryNS(for: .macOS))
        #expect(Palette.codeBackgroundNS(for: .typtop) != Palette.codeBackgroundNS(for: .macOS))
        // Same colour objects every time, so styled text can be compared against them.
        #expect(Palette.tertiaryNS(for: .typtop) === Palette.tertiaryNS(for: .typtop))
    }

    @Test func macOSCodeBackgroundShowsInLightAndDarkMode() throws {
        func resolved(_ name: NSAppearance.Name) throws -> (white: CGFloat, alpha: CGFloat) {
            var result: NSColor?
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                result = Palette.codeBackgroundNS(for: .macOS).usingColorSpace(.sRGB)
            }
            let c = try #require(result)
            return (c.redComponent, c.alphaComponent)
        }
        let light = try resolved(.aqua), dark = try resolved(.darkAqua)
        #expect(light.white < 0.2 && light.alpha > 0)   // dark wash on a light page
        #expect(dark.white > 0.8 && dark.alpha > 0)     // light wash on a dark page
    }

    @Test func uncheckedCheckboxOutlineIsTertiaryInTypTop() {
        #expect(Palette.checkboxOutlineNS(for: .typtop) === Palette.tertiaryNS(for: .typtop))
        #expect(Palette.checkboxOutlineNS(for: .macOS) == NSColor.secondaryLabelColor)
    }

    @Test func accentIsTerracottaInTypTopAndTheSystemAccentInMacOS() throws {
        #expect(Palette.accentNS(for: .macOS) == NSColor.controlAccentColor)
        let light = try #require(NSAppearance(named: .aqua))
        var rgb: [CGFloat] = []
        light.performAsCurrentDrawingAppearance {
            let c = Palette.accentNS(for: .typtop).usingColorSpace(.sRGB)!
            rgb = [c.redComponent, c.greenComponent, c.blueComponent].map { ($0 * 255).rounded() }
        }
        #expect(rgb == [0xB8, 0x5D, 0x43])
        // Selection is a translucent wash of it, in both appearances.
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            var alpha: CGFloat = 0
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                alpha = Palette.selectionNS(for: .typtop).usingColorSpace(.sRGB)!.alphaComponent
            }
            #expect(alpha > 0.1 && alpha < 0.5)
        }
    }

    @Test func inertInstancesDoNotChangeTheApp() {
        let before = Palette.theme
        let s = AppSettings(defaults: makeDefaults())
        s.theme = .macOS
        #expect(Palette.theme == before)
    }

    @Test func autoSaveIsNoLongerInTheMenuBar() {
        let menu = MainMenu.build(target: AppDelegate())
        func titles(_ m: NSMenu) -> [String] { m.items.flatMap { [$0.title] + ($0.submenu.map(titles) ?? []) } }
        #expect(!titles(menu).contains("Auto Save"))
        #expect(titles(menu).contains("Settings…"))
    }

    @Test func settingsViewHasAPageForEachArea() {
        #expect(SettingsPage.allCases.map(\.title) == ["General", "Appearance", "Fonts", "Markdown"])
        let state = AppState(defaults: makeDefaults())
        let host = NSHostingView(rootView: SettingsView(state: state, settings: AppSettings(defaults: makeDefaults())))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0)
    }
}

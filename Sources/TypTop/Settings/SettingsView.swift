import SwiftUI

/// The pages of the Settings window. Add a case (and a view in `SettingsView.detail`) for a new page.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, fonts, markdown

    var id: Self { self }
    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .fonts: "Fonts"
        case .markdown: "Markdown"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .fonts: "textformat"
        case .markdown: "text.badge.checkmark"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    @State private var page: SettingsPage = .general

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsPage.allCases, selection: $page) { page in
                Label(page.title, systemImage: page.symbol)
                    .tag(page)
            }
            .listStyle(.sidebar)
            .frame(width: 180)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 720, height: 460)
        .tint(settings.theme == .typtop ? Palette.accent : nil)
    }

    @ViewBuilder
    private var detail: some View {
        switch page {
        case .general: GeneralSettings(state: state)
        case .appearance: AppearanceSettings(settings: settings)
        case .fonts: PlaceholderSettings(title: "Fonts", detail: "Choose the typefaces and sizes used for text, headings and code.")
        case .markdown: PlaceholderSettings(title: "Markdown", detail: "Rules and formatting options for how Markdown is parsed and shown.")
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section {
                Toggle("Save changes automatically", isOn: $state.autosaveEnabled)
                Text("Edits are written to the file shortly after you stop typing. Documents that haven't been saved to a file yet are not affected.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Saving")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("System follows the light or dark setting of your Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Mode")
            }

            Section {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(settings.theme == .typtop
                     ? "TypTop's own colours: warm greys, with a sand tint behind code."
                     : "The standard macOS text and background colours.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Theme")
            }
        }
        .formStyle(.grouped)
    }
}

private struct PlaceholderSettings: View {
    let title: String
    let detail: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "hammer")
        } description: {
            Text(detail + "\n\nComing soon.")
        }
    }
}

import SwiftUI

/// The pages of the Settings window. Add a case (and a view in `SettingsView.detail`) for a new page.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, typography, markdown

    var id: Self { self }
    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .typography: "Typography"
        case .markdown: "Markdown"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .typography: "textformat"
        case .markdown: "text.badge.checkmark"
        }
    }
}

/// A page in the Settings window's sidebar.
private struct SettingsPageRow: View {
    let page: SettingsPage
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: page.symbol).frame(width: 20) // (one width for every icon, so the titles line up)
                Text(page.title)
            }
                .font(.body.weight(isSelected ? .medium : .regular))
                .foregroundStyle(isSelected || isHovering ? Palette.primary : Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Palette.primary.opacity(0.10) : isHovering ? Palette.primary.opacity(0.04) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    @State private var page: SettingsPage = .general

    var body: some View {
        HStack(spacing: 0) {
            // (Not a `List`: its selection is always the system's blue. These rows are drawn like the files in the sidebar.)
            VStack(spacing: 2) {
                ForEach(SettingsPage.allCases) { item in
                    SettingsPageRow(page: item, isSelected: item == page) { page = item }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: 180)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 720, height: 460)
        .tint(Palette.tint)
    }

    @ViewBuilder
    private var detail: some View {
        switch page {
        case .general: GeneralSettings(state: state)
        case .appearance: AppearanceSettings(settings: settings)
        case .typography: TypographySettings(settings: settings)
        case .markdown: MarkdownSettings(settings: settings)
        }
    }
}

private struct MarkdownSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Highlight and underline", isOn: $settings.customSyntax)
                Text("==Highlighted== and ~underlined~ text, as in Bear. This isn't standard Markdown: other apps show it as plain text, and GitHub shows ~text~ struck out. Turned off, TypTop reads them the standard way too, and they're not offered in the formatting bar or the Format menu.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("TypTop's own syntax")
            }
        }
        .formStyle(.grouped)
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

            Section {
                LabeledContent("Folder") {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(((state.customNewDocumentsFolder ?? state.newDocumentsFolder).path as NSString).abbreviatingWithTildeInPath)
                            .strikethrough(state.customFolderIsMissing)
                            .foregroundStyle(state.customFolderIsMissing ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Button("Choose…") { state.chooseNewDocumentsFolder() }
                        Button("Reset") { state.customNewDocumentsFolder = nil }
                            .disabled(state.customNewDocumentsFolder == nil)
                            .help("Use the default folder again")
                    }
                }
                Text(state.customFolderIsMissing
                     ? "This folder was not found (deleted, or its disk is not connected). New documents are created in the default folder, \((state.newDocumentsFolder.path as NSString).abbreviatingWithTildeInPath), until you choose another one or it is back."
                     : state.autosaveEnabled
                     ? "New documents are created in this folder. “Reset” goes back to the default, \((state.newDocumentsFolder.path as NSString).abbreviatingWithTildeInPath)."
                     : "Turn on “Save changes automatically” to choose a folder. Until then new documents are created in the default folder; your choice is kept.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("New documents")
            }
            .disabled(!state.autosaveEnabled)
        }
        .formStyle(.grouped)
        .onAppear { state.refreshNewDocumentsFolder() } // (it may have been moved or deleted since)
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

private struct TypographySettings: View {
    @ObservedObject var settings: AppSettings

    private var spacingBinding: Binding<Double> {
        Binding(get: { Double(settings.spacingStep) }, set: { settings.spacingStep = Int($0.rounded()) })
    }

    var body: some View {
        Form {
            Section {
                Picker("Font", selection: $settings.editorFont) {
                    ForEach(EditorFont.allCases) { Text($0.title).tag($0) }
                }
                if !settings.editorFont.isAvailable {
                    Label("\(settings.editorFont.title) isn't installed, so the system font is used for now.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("The quick brown fox jumps over the lazy dog. 0123456789 Il1 O0")
                    .font(Font(settings.editorFont.font(ofSize: 16)))
                    .padding(.vertical, 4)
                Text("Used for the text of your documents. Code stays monospaced.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Document font")
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Slider(value: spacingBinding, in: 1...6, step: 1) {
                        Text("Spacing")
                    } minimumValueLabel: {
                        Text("Tighter").font(.caption)
                    } maximumValueLabel: {
                        Text("Looser").font(.caption)
                    }
                    HStack {
                        Text(settings.spacingStep == Typography.defaultSpacingStep ? "Step \(settings.spacingStep) of 6 (default)" : "Step \(settings.spacingStep) of 6")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset") { settings.spacingStep = Typography.defaultSpacingStep }
                            .disabled(settings.spacingStep == Typography.defaultSpacingStep)
                    }
                }
                Text("Space between lines, paragraphs and around headings in the formatted text. Source view is not affected.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Spacing")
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

import SwiftUI

/// The two kinds of buttons in TypTop's own palette (see `Samples/Color Palette.md`): primary (the main action,
/// "New Document") and secondary (the others, "Open…"). In the macOS theme they are the system's buttons.
enum TypTopButtonKind { case primary, secondary }

struct TypTopButtonStyle: ButtonStyle {
    let kind: TypTopButtonKind

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: kind)
    }

    private struct StyledButton: View {
        let configuration: ButtonStyle.Configuration
        let kind: TypTopButtonKind
        @State private var isHovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .foregroundStyle(kind == .primary ? Palette.onAccent : Palette.primary)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(background))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .onHover { isHovering = $0 && isEnabled }
        }

        private var background: Color {
            switch kind {
            case .primary: isHovering ? Palette.hoverStrong : Palette.primaryAccent
            case .secondary: isHovering ? Palette.hoverSubtle : Palette.subtleBackground
            }
        }
    }
}

extension View {
    /// A primary or secondary button: TypTop's own in the TypTop theme, the system's in the macOS theme.
    @ViewBuilder func typtopButton(_ kind: TypTopButtonKind) -> some View {
        if Palette.theme == .typtop {
            buttonStyle(TypTopButtonStyle(kind: kind))
        } else if kind == .primary {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}

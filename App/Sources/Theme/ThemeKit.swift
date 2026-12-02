import AppKit
import SwiftUI

// SwiftUI building blocks for the look: serif titles, small
// uppercase tracked labels, square-ish paper buttons, black surfaces with ASCII figures.

extension Font {
    /// Serif titles, like a printed page.
    static func classicTitle(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular, design: .serif)
    }

    /// Body text on ink.
    static func classicBody(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

extension View {
    /// Small uppercase label with open tracking.
    func classicLabel(_ size: CGFloat = 11) -> some View {
        font(.system(size: size, weight: .medium).width(.condensed))
            .textCase(.uppercase)
            .tracking(1.2)
    }

    /// Ink background, paper text, dark controls, accent tint.
    func classicSurface(_ palette: ThemePalette) -> some View {
        foregroundStyle(palette.paper)
            .tint(palette.accent)
            .environment(\.colorScheme, .dark)
            .background(palette.ink)
    }
}

struct ClassicButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, quiet }
    var kind: Kind = .secondary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        ClassicButtonBody(configuration: configuration, kind: kind, enabled: isEnabled)
    }
}

private struct ClassicButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ClassicButtonStyle.Kind
    let enabled: Bool
    @State private var hovered = false

    var body: some View {
        let palette = Theme.shared.palette
        configuration.label
            .font(.system(size: 12, weight: .semibold).width(.condensed))
            .textCase(.uppercase)
            .tracking(1.1)
            .lineLimit(1)
            .padding(.horizontal, kind == .quiet ? 8 : 14)
            .frame(minHeight: 28)
            .foregroundStyle(foreground(palette))
            .background(background(palette), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(palette.paper.opacity(hovered ? 0.5 : 0.28), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private func foreground(_ p: ThemePalette) -> Color {
        switch kind {
        case .primary: p.ink
        case .secondary: p.paper
        case .danger: .white
        case .quiet: p.paper.opacity(hovered ? 1 : 0.7)
        }
    }

    private func background(_ p: ThemePalette) -> Color {
        switch kind {
        case .primary: p.paper.opacity(hovered ? 1 : 0.92)
        case .secondary: p.deep.opacity(hovered ? 0.9 : 0.6)
        case .danger: Color(red: 0.86, green: 0.22, blue: 0.22).opacity(hovered ? 1 : 0.88)
        case .quiet: p.paper.opacity(hovered ? 0.08 : 0)
        }
    }
}

extension ButtonStyle where Self == ClassicButtonStyle {
    static var classic: ClassicButtonStyle { ClassicButtonStyle() }
    static func classic(_ kind: ClassicButtonStyle.Kind) -> ClassicButtonStyle { ClassicButtonStyle(kind: kind) }
}

/// A mythological figure in glyphs, `size` points square, tinted by the palette.
struct AsciiFigure: View {
    let figure: Figure
    var size: CGFloat = 300

    var body: some View {
        let palette = Theme.shared.palette
        if let image = FigureLibrary.shared.ascii(figure, palette: palette, points: Int(size)) {
            Image(decorative: image, scale: 2)
                .interpolation(.none)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }
}

/// Black panel with a figure standing on the right, faded behind the content.
struct FigurePanel<Content: View>: View {
    let figure: Figure
    var figureSize: CGFloat = 220
    var opacity = 0.32
    @ViewBuilder var content: Content

    var body: some View {
        let palette = Theme.shared.palette
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .bottomTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    palette.ink
                    AsciiFigure(figure: figure, size: figureSize)
                        .opacity(opacity)
                        .offset(x: figureSize * 0.18, y: figureSize * 0.08)
                }
            }
    }
}

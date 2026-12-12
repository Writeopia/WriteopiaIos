import SwiftUI
import WrTheme

// MARK: - Button

/// `v4/Button`.
public struct WrButton: View {
    public enum Kind: Sendable {
        case primary
        case secondary
        case ghost
        case danger
    }

    public enum Size: Sendable {
        /// 32 pt, for toolbars, rows and dialogs.
        case medium
        /// 40 pt, for the main action of a screen.
        case large
    }

    private let title: LocalizedStringKey
    private let systemImage: String?
    private let kind: Kind
    private let size: Size
    private let fillsWidth: Bool
    private let isLoading: Bool
    private let action: () -> Void

    public init(
        _ title: LocalizedStringKey,
        systemImage: String? = nil,
        kind: Kind = .secondary,
        size: Size = .medium,
        fillsWidth: Bool = false,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.size = size
        self.fillsWidth = fillsWidth
        self.isLoading = isLoading
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .imageScale(.small)
                    }
                    Text(title)
                }
                .opacity(isLoading ? 0 : 1)

                if isLoading {
                    WrSpinner(size: 14, tint: kind == .primary ? WrTheme.Colors.textOnAccent : WrTheme.Colors.accent)
                }
            }
        }
        .buttonStyle(WrButtonStyle(kind: kind, size: size, fillsWidth: fillsWidth))
        .disabled(isLoading)
    }
}

/// The look of `WrButton`, usable on any `Button`.
public struct WrButtonStyle: ButtonStyle {
    let kind: WrButton.Kind
    let size: WrButton.Size
    let fillsWidth: Bool

    public init(kind: WrButton.Kind, size: WrButton.Size = .medium, fillsWidth: Bool = false) {
        self.kind = kind
        self.size = size
        self.fillsWidth = fillsWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        WrButtonBody(configuration: configuration, kind: kind, size: size, fillsWidth: fillsWidth)
    }
}

private struct WrButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: WrButton.Kind
    let size: WrButton.Size
    let fillsWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .wrTextStyle(size == .large ? .labelLarge : .labelMedium)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, size == .large ? WrTheme.Space.s200 : WrTheme.Space.s150)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: size == .large ? WrTheme.Size.controlLg : WrTheme.Size.controlMd)
            .background(background, in: shape)
            .overlay {
                if let border {
                    shape.strokeBorder(border)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WrTheme.Radius.md)
    }

    private var isPressed: Bool { configuration.isPressed }
    private var isActive: Bool { isHovered && isEnabled }

    private var foreground: Color {
        switch kind {
        case .primary: WrTheme.Colors.textOnAccent
        case .secondary, .ghost: WrTheme.Colors.textPrimary
        case .danger: WrTheme.Colors.danger
        }
    }

    private var background: Color {
        switch kind {
        case .primary:
            isPressed ? WrTheme.Colors.accentPressed : isActive ? WrTheme.Colors.accentHover : WrTheme.Colors.accent
        case .secondary:
            isPressed ? WrTheme.Colors.bgPressed : WrTheme.Colors.bgHover
        case .ghost:
            isPressed ? WrTheme.Colors.bgPressed : isActive ? WrTheme.Colors.bgHover : .clear
        case .danger:
            isPressed || isActive ? WrTheme.Colors.dangerSubtle : .clear
        }
    }

    private var border: Color? {
        switch kind {
        case .primary, .ghost: nil
        case .secondary: WrTheme.Colors.borderSubtle
        case .danger: WrTheme.Colors.danger
        }
    }
}

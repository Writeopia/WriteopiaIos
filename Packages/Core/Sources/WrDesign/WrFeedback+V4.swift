import SwiftUI
import WrTheme

// MARK: - Feedback

/// `v4/Pill`: a status with a dot.
public struct WrPill: View {
    public enum Kind: Sendable {
        case success
        case warning
        case info
        case danger
        case accent
        case ai
        case neutral
    }

    private let title: LocalizedStringKey
    private let kind: Kind
    private let showsDot: Bool

    public init(_ title: LocalizedStringKey, kind: Kind, showsDot: Bool = true) {
        self.title = title
        self.kind = kind
        self.showsDot = showsDot
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s50) {
            if showsDot {
                Circle()
                    .fill(foreground)
                    .frame(width: 6, height: 6)
            }
            Text(title)
                .wrTextStyle(.labelSmall)
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, WrTheme.Space.s100)
        .padding(.vertical, 2)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch kind {
        case .success: WrTheme.Colors.success
        case .warning: WrTheme.Colors.warning
        case .info: WrTheme.Colors.info
        case .danger: WrTheme.Colors.danger
        case .accent: WrTheme.Colors.accentOnSubtle
        case .ai: WrTheme.Colors.aiOnSubtle
        case .neutral: WrTheme.Colors.textSecondary
        }
    }

    private var background: Color {
        switch kind {
        case .success: WrTheme.Colors.successSubtle
        case .warning: WrTheme.Colors.warningSubtle
        case .info: WrTheme.Colors.infoSubtle
        case .danger: WrTheme.Colors.dangerSubtle
        case .accent: WrTheme.Colors.accentSubtle
        case .ai: WrTheme.Colors.aiSubtle
        case .neutral: WrTheme.Colors.bgHover
        }
    }
}

/// `v4/Radio`: the control only. The row around it handles the tap.
public struct WrRadio: View {
    private let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(isOn: Bool) {
        self.isOn = isOn
    }

    public var body: some View {
        Circle()
            .fill(WrTheme.Colors.bgRaised)
            .overlay {
                Circle()
                    .strokeBorder(isOn ? WrTheme.Colors.accent : WrTheme.Colors.borderStrong, lineWidth: isOn ? 5 : 1.5)
            }
            .frame(width: 16, height: 16)
            .opacity(isEnabled ? 1 : 0.4)
            .accessibilityHidden(true)
    }
}

/// `v4/Spinner`.
public struct WrSpinner: View {
    private let size: CGFloat
    private let tint: Color
    @State private var isSpinning = false

    public init(size: CGFloat = 16, tint: Color = WrTheme.Colors.accent) {
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        let lineWidth = max(1.5, size * 0.14)
        ZStack {
            Circle()
                .stroke(WrTheme.Colors.borderDefault, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                isSpinning = true
            }
        }
        .accessibilityLabel(Text("Loading"))
    }
}

/// `v4/ProgressBar`. `value` is 0...1; nil while the total isn't known yet.
public struct WrProgressBar: View {
    private let value: Double?

    public init(value: Double?) {
        self.value = value
    }

    public var body: some View {
        Capsule()
            .fill(WrTheme.Colors.bgSunken)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(WrTheme.Colors.accent)
                        .frame(width: max(6, proxy.size.width * min(1, max(0, value ?? 0))))
                }
            }
            .frame(height: 6)
            .animation(.easeOut(duration: 0.25), value: value)
            .accessibilityElement()
            .accessibilityValue(Text(value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""))
    }
}

/// `v4/StatusBanner`: something is happening elsewhere, wait here.
public struct WrStatusBanner: View {
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) {
        self.title = title
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s100) {
            WrSpinner()
            Text(title)
                .wrTextStyle(.labelMedium)
                .foregroundStyle(WrTheme.Colors.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, WrTheme.Space.s200)
        .padding(.vertical, WrTheme.Space.s150)
        .background(WrTheme.Colors.bgSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
    }
}

import SwiftUI
import WrTheme

// MARK: - Content

/// `v4/Chip`: an identifier, like a model name.
public struct WrChip: View {
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(verbatim: title)
            .wrTextStyle(.code)
            .foregroundStyle(WrTheme.Colors.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, WrTheme.Space.s50)
            .background(WrTheme.Colors.bgHover, in: Capsule())
    }
}

/// `v4/CheckItem`.
public struct WrCheckItem: View {
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) {
        self.title = title
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s100) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(WrTheme.Colors.accent)
            Text(title)
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textSecondary)
        }
    }
}

/// `v4/Divider`.
public struct WrDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(WrTheme.Colors.borderSubtle)
            .frame(height: 1)
    }
}

/// `Brand/Mark`: the four dots of the Writeopia logo, from the Figma vector (86.8 pt box).
/// The two top dots are `brand/ink`, so the mark follows the appearance it's drawn in, like
/// `Brand/Mark · On dark`.
public struct WrBrandMark: View {
    private let size: CGFloat

    public init(size: CGFloat = 32) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let scale = canvasSize.width / Self.box
            context.scaleBy(x: scale, y: scale)

            let radius: CGFloat = 17.364
            func dot(_ x: CGFloat, _ y: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
            context.fill(dot(17.364, 17.364), with: .color(WrTheme.Colors.brandInk))
            context.fill(dot(69.456, 17.364), with: .color(WrTheme.Colors.brandInk))
            context.fill(dot(17.364, 69.456), with: .color(Self.violet))
            context.fill(dot(69.456, 69.456), with: .color(Self.magenta))

            context.fill(
                Self.verticalLink,
                with: .linearGradient(
                    Gradient(colors: [Self.violet, Self.ink]),
                    startPoint: CGPoint(x: 17.364, y: 58.604),
                    endPoint: CGPoint(x: 17.364, y: 28.22)
                )
            )
            context.fill(
                Self.horizontalLink,
                with: .linearGradient(
                    Gradient(colors: [Self.violet, Self.magenta]),
                    startPoint: CGPoint(x: 28.2161, y: 69.456),
                    endPoint: CGPoint(x: 58.6001, y: 69.456)
                )
            )
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Writeopia")
    }

    private static let box: CGFloat = 86.8
    private static let violet = Color(red: 0x66 / 255, green: 0x2D / 255, blue: 0x91 / 255)
    private static let magenta = Color(red: 0xFF / 255, green: 0x55 / 255, blue: 0xF3 / 255)
    private static let ink = Color(red: 0x38 / 255, green: 0x38 / 255, blue: 0x38 / 255)

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Joins the top left dot to the bottom left one.
    private static let verticalLink: Path = {
        var p = Path()
        p.move(to: pt(6.50781, 30.904))
        p.addCurve(to: pt(13.0198, 43.408), control1: pt(10.4758, 33.688), control2: pt(13.0198, 38.612))
        p.addCurve(to: pt(6.50781, 55.9), control1: pt(13.0198, 48.204), control2: pt(10.4758, 53.116))
        p.addCurve(to: pt(17.3638, 58.604), control1: pt(9.48381, 57.988), control2: pt(13.2558, 58.604))
        p.addCurve(to: pt(28.2158, 55.92), control1: pt(21.4678, 58.604), control2: pt(25.2398, 58.004))
        p.addCurve(to: pt(21.7038, 43.408), control1: pt(24.2478, 53.136), control2: pt(21.7038, 48.204))
        p.addCurve(to: pt(28.2158, 30.92), control1: pt(21.7038, 38.612), control2: pt(24.2478, 33.704))
        p.addCurve(to: pt(17.3638, 28.216), control1: pt(25.2398, 28.832), control2: pt(21.4678, 28.216))
        p.addCurve(to: pt(6.50781, 30.904), control1: pt(13.2558, 28.216), control2: pt(9.48381, 28.82))
        p.closeSubpath()
        return p
    }()

    /// Joins the bottom left dot to the bottom right one.
    private static let horizontalLink: Path = {
        var p = Path()
        p.move(to: pt(43.4081, 65.116))
        p.addCurve(to: pt(30.9201, 58.604), control1: pt(38.6121, 65.116), control2: pt(33.7041, 62.572))
        p.addCurve(to: pt(28.2161, 69.456), control1: pt(28.8321, 61.576), control2: pt(28.2161, 65.348))
        p.addCurve(to: pt(30.9001, 80.308), control1: pt(28.2161, 73.564), control2: pt(28.8121, 77.336))
        p.addCurve(to: pt(43.4081, 73.796), control1: pt(33.6841, 76.34), control2: pt(38.6121, 73.796))
        p.addCurve(to: pt(55.9001, 80.308), control1: pt(48.2041, 73.796), control2: pt(53.1161, 76.34))
        p.addCurve(to: pt(58.6041, 69.456), control1: pt(57.9841, 77.336), control2: pt(58.6041, 73.564))
        p.addCurve(to: pt(55.9121, 58.604), control1: pt(58.6041, 65.348), control2: pt(58.0001, 61.576))
        p.addCurve(to: pt(43.4081, 65.116), control1: pt(53.1281, 62.572), control2: pt(48.2041, 65.116))
        p.closeSubpath()
        return p
    }()
}

/// `v4/DialogHeader`.
public struct WrDialogHeader: View {
    private let title: LocalizedStringKey
    private let description: LocalizedStringKey?
    private let close: (() -> Void)?

    public init(_ title: LocalizedStringKey, description: LocalizedStringKey? = nil, close: (() -> Void)? = nil) {
        self.title = title
        self.description = description
        self.close = close
    }

    public var body: some View {
        // The close button sits over the top right corner, beside the title only, so the
        // description runs the whole width of the dialog like in Figma.
        VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
            Text(title)
                .wrTextStyle(.headingMedium)
                .foregroundStyle(WrTheme.Colors.textPrimary)
                .padding(.trailing, close == nil ? 0 : 24 + WrTheme.Space.s200)
            if let description {
                Text(description)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WrTheme.Colors.iconSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(Text("Close"))
            }
        }
    }
}

/// An eyebrow, a title and a subtitle on top of a screen or card, in the v4 type scale.
public struct WrTitleBlock: View {
    private let eyebrow: LocalizedStringKey?
    private let title: LocalizedStringKey
    private let subtitle: LocalizedStringKey?
    private let eyebrowColor: Color
    private let titleStyle: WrTextStyle
    private let alignment: HorizontalAlignment

    public init(
        eyebrow: LocalizedStringKey? = nil,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        eyebrowColor: Color = WrTheme.Colors.textTertiary,
        titleStyle: WrTextStyle = .headingLarge,
        alignment: HorizontalAlignment = .leading
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.eyebrowColor = eyebrowColor
        self.titleStyle = titleStyle
        self.alignment = alignment
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: WrTheme.Space.s100) {
            if let eyebrow {
                Text(eyebrow)
                    .textCase(.uppercase)
                    .wrTextStyle(.overline)
                    .foregroundStyle(eyebrowColor)
            }
            Text(title)
                .wrTextStyle(titleStyle)
                .foregroundStyle(WrTheme.Colors.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .wrTextStyle(.bodyMedium)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(alignment == .center ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}

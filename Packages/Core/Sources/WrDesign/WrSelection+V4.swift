import SwiftUI
import WrTheme

// MARK: - Selection

/// `v4/OptionCard`: one choice of a group, with an icon, a status and an optional action.
public struct WrOptionCard<Action: View>: View {
    public enum IconStyle: Sendable {
        case neutral
        case ai
    }

    private let title: LocalizedStringKey
    private let description: LocalizedStringKey
    private let systemImage: String
    private let iconStyle: IconStyle
    private let isSelected: Bool
    private let status: WrPill?
    private let meta: Text?
    private let onSelect: () -> Void
    @ViewBuilder private let action: Action
    @State private var isHovered = false

    public init(
        _ title: LocalizedStringKey,
        description: LocalizedStringKey,
        systemImage: String,
        iconStyle: IconStyle = .neutral,
        isSelected: Bool,
        status: WrPill? = nil,
        meta: Text? = nil,
        onSelect: @escaping () -> Void,
        @ViewBuilder action: () -> Action = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.systemImage = systemImage
        self.iconStyle = iconStyle
        self.isSelected = isSelected
        self.status = status
        self.meta = meta
        self.onSelect = onSelect
        self.action = action()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: WrTheme.Space.s150) {
            // The choice itself is a button, so the trailing action stays its own control.
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: WrTheme.Space.s150) {
                    WrRadio(isOn: isSelected)
                        .padding(.top, 2)

                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(iconStyle == .ai ? WrTheme.Colors.ai : WrTheme.Colors.iconSecondary)
                        .frame(width: 32, height: 32)
                        .background(
                            iconStyle == .ai ? WrTheme.Colors.aiSubtle : WrTheme.Colors.bgHover,
                            in: RoundedRectangle(cornerRadius: WrTheme.Radius.md)
                        )

                    VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
                        Text(title)
                            .wrTextStyle(.headingSmall)
                            .foregroundStyle(WrTheme.Colors.textPrimary)
                        Text(description)
                            .wrTextStyle(.bodySmall)
                            .foregroundStyle(WrTheme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if status != nil || meta != nil {
                            HStack(spacing: WrTheme.Space.s100) {
                                status
                                meta?
                                    .wrTextStyle(.bodySmall)
                                    .foregroundStyle(WrTheme.Colors.textTertiary)
                                    .lineLimit(1)
                            }
                            .padding(.top, WrTheme.Space.s50)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            action
        }
        .padding(WrTheme.Space.s200)
        .background(isSelected ? WrTheme.Colors.accentSubtle : WrTheme.Colors.bgRaised, in: shape)
        .overlay {
            shape.strokeBorder(
                isSelected ? WrTheme.Colors.accent : (isHovered ? WrTheme.Colors.borderStrong : WrTheme.Colors.borderDefault),
                lineWidth: isSelected ? 1.5 : 1
            )
        }
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WrTheme.Radius.lg)
    }
}

/// `v4/TierCard`: one model size in "Configure local AI".
public struct WrTierCard: View {
    private let title: LocalizedStringKey
    private let description: LocalizedStringKey
    private let model: String
    private let isSelected: Bool
    private let isRecommended: Bool
    private let action: () -> Void

    public init(
        _ title: LocalizedStringKey,
        description: LocalizedStringKey,
        model: String,
        isSelected: Bool,
        isRecommended: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.description = description
        self.model = model
        self.isSelected = isSelected
        self.isRecommended = isRecommended
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
                HStack(spacing: WrTheme.Space.s100) {
                    WrRadio(isOn: isSelected)
                    Text(title)
                        .wrTextStyle(.headingSmall)
                        .foregroundStyle(WrTheme.Colors.textPrimary)
                }
                Text(description)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: model)
                    .wrTextStyle(.code)
                    .foregroundStyle(WrTheme.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if isRecommended {
                    WrPill("Recommended", kind: .accent)
                }
            }
            .padding(WrTheme.Space.s200)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isSelected ? WrTheme.Colors.accentSubtle : WrTheme.Colors.bgRaised, in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? WrTheme.Colors.accent : WrTheme.Colors.borderDefault, lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WrTheme.Radius.lg)
    }
}

/// `v4/ProviderRow`: a local AI provider, detected or not.
public struct WrProviderRow<Trailing: View>: View {
    private let name: String
    private let isSelected: Bool
    private let isAvailable: Bool
    private let status: WrPill
    private let action: () -> Void
    @ViewBuilder private let trailing: Trailing

    /// - Parameter isAvailable: false greys out the choice; the trailing action stays usable,
    ///   for "How to install".
    public init(
        _ name: String,
        isSelected: Bool,
        isAvailable: Bool = true,
        status: WrPill,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.name = name
        self.isSelected = isSelected
        self.isAvailable = isAvailable
        self.status = status
        self.action = action
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s150) {
            Button(action: action) {
                HStack(spacing: WrTheme.Space.s150) {
                    WrRadio(isOn: isSelected)
                    Text(verbatim: name)
                        .wrTextStyle(.labelMedium)
                        .foregroundStyle(isSelected ? WrTheme.Colors.textPrimary : WrTheme.Colors.textSecondary)
                    status
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isAvailable)

            trailing
        }
        .padding(.horizontal, WrTheme.Space.s200)
        .padding(.vertical, WrTheme.Space.s150)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// `v4/WorkspaceRow`.
public struct WrWorkspaceRow: View {
    private let name: String
    private let meta: Text
    private let badge: WrPill?
    private let action: () -> Void
    @State private var isHovered = false

    public init(_ name: String, meta: Text, badge: WrPill? = nil, action: @escaping () -> Void) {
        self.name = name
        self.meta = meta
        self.badge = badge
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: WrTheme.Space.s150) {
                Text(verbatim: String(name.prefix(1)).uppercased())
                    .wrTextStyle(.labelMedium)
                    .foregroundStyle(WrTheme.Colors.textOnAccent)
                    .frame(width: 32, height: 32)
                    .background(WrTheme.Colors.accent, in: RoundedRectangle(cornerRadius: WrTheme.Radius.md))

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name)
                        .wrTextStyle(.labelMedium)
                        .foregroundStyle(WrTheme.Colors.textPrimary)
                    meta
                        .wrTextStyle(.bodySmall)
                        .foregroundStyle(WrTheme.Colors.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                badge

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WrTheme.Colors.iconTertiary)
            }
            .padding(.horizontal, WrTheme.Space.s200)
            .padding(.vertical, WrTheme.Space.s150)
            .background(isHovered ? WrTheme.Colors.bgHover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// `v4/EmptyState`.
public struct WrEmptyState<Actions: View>: View {
    private let systemImage: String
    private let title: LocalizedStringKey
    private let description: LocalizedStringKey?
    @ViewBuilder private let actions: Actions

    public init(
        systemImage: String,
        title: LocalizedStringKey,
        description: LocalizedStringKey? = nil,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.description = description
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: WrTheme.Space.s100) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(WrTheme.Colors.iconSecondary)
                .frame(width: 48, height: 48)
                .background(WrTheme.Colors.bgHover, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
                .padding(.bottom, WrTheme.Space.s100)
            Text(title)
                .wrTextStyle(.headingSmall)
                .foregroundStyle(WrTheme.Colors.textPrimary)
            if let description {
                Text(description)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
            }
            HStack(spacing: WrTheme.Space.s100) {
                actions
            }
            .padding(.top, WrTheme.Space.s100)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, WrTheme.Space.s600)
        .padding(.horizontal, WrTheme.Space.s300)
        .frame(maxWidth: .infinity)
    }
}

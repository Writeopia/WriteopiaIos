import SwiftUI
import WrTheme

// MARK: - Space card

/// `v4/SpaceCard`: one of the two spaces of "Choose your space". When the pointer is over a
/// card it's highlighted and its action turns primary; the screen dims the other card.
public struct WrSpaceCard: View {
    public enum Tone: Sendable {
        /// Private space: neutral icon tile.
        case neutral
        /// Open space: accent icon tile.
        case accent
    }

    /// How much of the card is drawn, so both spaces fit on one screen whatever its size.
    public enum Density: Sendable {
        /// Everything: the models, the benefits, the action and its footnote (Mac, iPad).
        case regular
        /// The title block and the action, without the models and the benefits.
        case compact
        /// One row: the icon, the eyebrow and status, the title and the description, and a
        /// chevron; the whole row is the action (iPhone).
        case row
    }

    private let eyebrow: LocalizedStringKey
    private let title: LocalizedStringKey
    private let description: LocalizedStringKey
    private let systemImage: String
    private let tone: Tone
    private let status: WrPill
    private let models: [String]
    private let benefits: [LocalizedStringKey]
    private let actionTitle: LocalizedStringKey
    private let footnote: LocalizedStringKey
    private let isHighlighted: Bool
    private let isDimmed: Bool
    private let density: Density
    private let spreadsHeight: Bool
    private let actionIdentifier: String
    #if os(iOS)
    /// When the finger went down on the card, to tell a tap from a hold.
    @State private var pressedAt: Date?
    #if os(iOS)
    /// Starts the preview once a press has lasted `holdDuration`.
    @State private var holdTask: Task<Void, Never>?
    @State private var isPreviewing = false
    #endif
    #endif
    private let onHover: (Bool) -> Void
    private let action: () -> Void

    public init(
        eyebrow: LocalizedStringKey,
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        systemImage: String,
        tone: Tone,
        status: WrPill,
        models: [String],
        benefits: [LocalizedStringKey],
        actionTitle: LocalizedStringKey,
        footnote: LocalizedStringKey,
        isHighlighted: Bool,
        isDimmed: Bool,
        density: Density = .regular,
        spreadsHeight: Bool = false,
        actionIdentifier: String,
        onHover: @escaping (Bool) -> Void = { _ in },
        action: @escaping () -> Void
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.description = description
        self.systemImage = systemImage
        self.tone = tone
        self.status = status
        self.models = models
        self.benefits = benefits
        self.actionTitle = actionTitle
        self.footnote = footnote
        self.isHighlighted = isHighlighted
        self.isDimmed = isDimmed
        self.density = density
        self.spreadsHeight = spreadsHeight
        self.actionIdentifier = actionIdentifier
        self.onHover = onHover
        self.action = action
    }

    public var body: some View {
        #if os(iOS)
        // Touch: the whole card is a button. A tap enters. Holding it down does what the pointer
        // does on the Mac (highlight it, dim the other, light or darken the room) for as long as
        // the finger stays; lifting it after a hold only ends the preview, and scrolling away
        // cancels, like any button. VoiceOver's activation has no press, so it enters.
        Button(action: tapped) {
            card
        }
        .buttonStyle(SpaceCardPressStyle(onPress: pressChanged))
        .onHover(perform: onHover)
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
        .accessibilityLabel(Text(actionTitle))
        .accessibilityHint(Text(description))
        .accessibilityIdentifier(actionIdentifier)
        #else
        card
            .contentShape(shape)
            .onTapGesture(perform: action)
            .onHover(perform: onHover)
            .accessibilityElement(children: .contain)
        #endif
    }

    private var isCompact: Bool { density != .regular }

    @ViewBuilder
    private var card: some View {
        if density == .row {
            framed(rowContent, padding: WrTheme.Space.s300)
        } else {
            framed(stackedContent, padding: isCompact ? WrTheme.Space.s300 : WrTheme.Space.s400)
        }
    }

    private var iconTile: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(tone == .accent ? WrTheme.Colors.accent : WrTheme.Colors.iconPrimary)
            .frame(width: 40, height: 40)
            .background(tone == .accent ? WrTheme.Colors.accentSubtle : WrTheme.Colors.bgHover, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
    }

    private var eyebrowColor: Color {
        tone == .accent ? WrTheme.Colors.accent : WrTheme.Colors.textTertiary
    }

    /// The iPhone's card: one row, read at a glance, both spaces on the first screen.
    private var rowContent: some View {
        HStack(alignment: .center, spacing: WrTheme.Space.s200) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: WrTheme.Space.s200) {
                    iconTile
                    VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
                        Text(eyebrow)
                            .textCase(.uppercase)
                            .wrTextStyle(.overline)
                            .foregroundStyle(eyebrowColor)
                        Text(title)
                            .wrTextStyle(.headingSmall)
                            .foregroundStyle(WrTheme.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(description)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
                    .padding(.top, WrTheme.Space.s200)
                // The footnote only where it fits whole beside the status; never cut.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: WrTheme.Space.s100) {
                        status
                        Text(footnote)
                            .wrTextStyle(.bodySmall)
                            .foregroundStyle(WrTheme.Colors.textTertiary)
                            .fixedSize()
                    }
                    status
                }
                .padding(.top, WrTheme.Space.s200)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isHighlighted ? WrTheme.Colors.accent : WrTheme.Colors.iconSecondary)
                .accessibilityHidden(true)
        }
        // Rows side by side share a height: the chevrons sit at the same place in both.
        .frame(maxHeight: .infinity)
        .multilineTextAlignment(.leading)
    }

    private func framed(_ content: some View, padding: CGFloat) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(WrTheme.Colors.bgRaised, in: shape)
            .overlay {
                shape.strokeBorder(isHighlighted ? WrTheme.Colors.accent : WrTheme.Colors.borderDefault, lineWidth: isHighlighted ? 2 : 1)
            }
            .wrElevation(isHighlighted ? .dialog : .raised)
            .opacity(isDimmed ? 0.6 : 1)
            .animation(.easeInOut(duration: 0.2), value: isHighlighted)
            .animation(.easeInOut(duration: 0.2), value: isDimmed)
    }

    private var stackedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                iconTile
                Spacer()
                status
            }

            WrTitleBlock(
                eyebrow: eyebrow,
                title: title,
                subtitle: description,
                eyebrowColor: eyebrowColor,
                titleStyle: isCompact ? .headingMedium : .headingLarge
            )
            .padding(.top, isCompact ? WrTheme.Space.s200 : WrTheme.Space.s300)

            // A card made taller than its content (iPad upright) shares the extra height
            // between its sections instead of leaving it all above the action.
            if spreadsHeight { Spacer(minLength: 0) }

            if !models.isEmpty && !isCompact {
                Text("AI models")
                    .textCase(.uppercase)
                    .wrTextStyle(.overline)
                    .foregroundStyle(WrTheme.Colors.textTertiary)
                    .padding(.top, WrTheme.Space.s300)
                HStack(spacing: WrTheme.Space.s100) {
                    ForEach(models, id: \.self) { WrChip($0) }
                }
                .padding(.top, WrTheme.Space.s100)
            }

            // On a phone the description says enough; the list would push the second space
            // off the screen.
            if spreadsHeight { Spacer(minLength: 0) }

            if !isCompact, !benefits.isEmpty {
                WrDivider()
                    .padding(.vertical, WrTheme.Space.s300)

                VStack(alignment: .leading, spacing: spreadsHeight ? WrTheme.Space.s150 : 10) {
                    ForEach(Array(benefits.enumerated()), id: \.offset) { WrCheckItem($0.element) }
                }
            }

            Spacer(minLength: isCompact ? WrTheme.Space.s300 : WrTheme.Space.s400)

            actionButton

            Text(footnote)
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.top, WrTheme.Space.s100)
        }
    }

    #if os(iOS)
    /// Longer than this, a press is a hold (the preview), not a tap.
    private static let holdDuration: TimeInterval = 0.4

    /// A quick tap only enters, with the standard transition: the preview (the lantern and,
    /// on the private space, the dark room) starts once the press has become a hold.
    private func pressChanged(_ isPressed: Bool) {
        holdTask?.cancel()
        holdTask = nil
        if isPressed {
            pressedAt = .now
            holdTask = Task {
                try? await Task.sleep(for: .seconds(Self.holdDuration))
                guard !Task.isCancelled else { return }
                isPreviewing = true
                onHover(true)
            }
        } else if isPreviewing {
            isPreviewing = false
            onHover(false)
        }
    }

    private func tapped() {
        let held = pressedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        pressedAt = nil
        guard held < Self.holdDuration else { return }
        action()
    }
    #endif

    /// The action at the foot of the card. Inside the card's own button on iOS it is only drawn
    /// (a button in a button would take the touch from the card).
    @ViewBuilder
    private var actionButton: some View {
        #if os(iOS)
        WrButton(actionTitle, kind: isHighlighted ? .primary : .secondary, fillsWidth: true, action: action)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
        WrButton(actionTitle, kind: isHighlighted ? .primary : .secondary, fillsWidth: true, action: action)
            .accessibilityIdentifier(actionIdentifier)
        #endif
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WrTheme.Radius.xl)
    }
}

#if os(iOS)
/// Reports when a space card is held down, so the screen reacts like the pointer over it on the
/// Mac; draws nothing of its own.
private struct SpaceCardPressStyle: ButtonStyle {
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in onPress(isPressed) }
    }
}
#endif

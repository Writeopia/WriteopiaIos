import SwiftUI
import WrDesign
import WrInterview
import WrTheme

// The pieces every AI interview screen is drawn with, like `AssistantUi.kt` of the Compose app:
// the header, the typed line, the question with its options, the dots while the AI thinks. The
// workspace and presentation assistants are both drawn with them. `prefix` is the start of their
// accessibility identifiers ("workspaceAssistant", "presentationAssistant").

let typingInterval = Duration.milliseconds(18)

public struct AssistantHeader: View {
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) {
        self.title = title
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s150) {
            Image(systemName: "sparkles")
                .font(.system(size: WrTheme.Size.iconSm))
                .foregroundStyle(WrTheme.Colors.ai)
                .frame(width: WrTheme.Size.controlMd, height: WrTheme.Size.controlMd)
                .background(WrTheme.Colors.aiSubtle, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .textCase(.uppercase)
                .wrTextStyle(.overline)
                .foregroundStyle(WrTheme.Colors.ai)
        }
    }
}

/// `text` written out a character at a time, like someone typing; `onDone` once it is all there.
/// Screen readers get the whole text at once.
public struct TypedText: View {
    let text: String
    let style: WrTextStyle
    var onDone: () -> Void
    @State private var shown = 0

    public init(text: String, style: WrTextStyle, onDone: @escaping () -> Void = {}) {
        self.text = text
        self.style = style
        self.onDone = onDone
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            // The whole text, invisible, holds the final height so nothing below jumps as it types.
            Text(text).hidden()
            Text(String(text.prefix(shown)))
                .foregroundStyle(WrTheme.Colors.textPrimary)
        }
        .wrTextStyle(style)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
        .task(id: text) {
            shown = 0
            while shown < text.count {
                try? await Task.sleep(for: typingInterval)
                if Task.isCancelled { return }
                shown += 1
            }
            onDone()
        }
    }
}

/// Fades and slides in once `visible`.
public struct Revealed<Content: View>: View {
    let visible: Bool
    let content: Content

    public init(visible: Bool, @ViewBuilder content: () -> Content) {
        self.visible = visible
        self.content = content()
    }

    public var body: some View {
        if visible {
            VStack(alignment: .leading, spacing: WrTheme.Space.s150) {
                content
            }
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }
}

/// One answer to pick: a bordered row, the accent when hovered or chosen.
public struct AnswerOption: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    public init(title: String, systemImage: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: WrTheme.Space.s150) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: WrTheme.Size.iconSm))
                        .foregroundStyle(WrTheme.Colors.iconSecondary)
                }
                Text(title)
                    .wrTextStyle(.labelLarge)
                    .foregroundStyle(WrTheme.Colors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WrTheme.Colors.iconTertiary)
            }
            .padding(.horizontal, WrTheme.Space.s200)
            .padding(.vertical, WrTheme.Space.s150)
            .frame(minHeight: 44)
            .background(
                isSelected ? WrTheme.Colors.accentSubtle : WrTheme.Colors.bgRaised,
                in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg)
            )
            .overlay {
                RoundedRectangle(cornerRadius: WrTheme.Radius.lg)
                    .strokeBorder(borderColor, lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    private var borderColor: Color {
        if isSelected { return WrTheme.Colors.accent }
        return isHovered ? WrTheme.Colors.borderStrong : WrTheme.Colors.borderDefault
    }
}

/// The free-text answer: `minLines` tall (three by default), growing with the text.
public struct DescriptionField: View {
    @Binding var text: String
    let placeholder: LocalizedStringKey
    let identifier: String
    let minLines: Int
    @FocusState private var isFocused: Bool

    public init(
        text: Binding<String>,
        placeholder: LocalizedStringKey = "Tell me in your own words",
        identifier: String = "workspaceAssistant.description",
        minLines: Int = 3
    ) {
        _text = text
        self.placeholder = placeholder
        self.identifier = identifier
        self.minLines = minLines
    }

    public var body: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .lineLimit(minLines...max(minLines, 8))
            .textFieldStyle(.plain)
            .wrTextStyle(.bodyLarge)
            .foregroundStyle(WrTheme.Colors.textPrimary)
            .focused($isFocused)
            .padding(WrTheme.Space.s150)
            .background(WrTheme.Colors.bgRaised, in: RoundedRectangle(cornerRadius: WrTheme.Radius.md))
            .overlay {
                RoundedRectangle(cornerRadius: WrTheme.Radius.md)
                    .strokeBorder(isFocused ? WrTheme.Colors.accent : WrTheme.Colors.borderDefault, lineWidth: isFocused ? 1.5 : 1)
            }
            .accessibilityIdentifier(identifier)
            .onAppear { isFocused = true }
    }
}

/// Three dots rising in turn while the AI works, with what it is doing.
public struct ThinkingDots: View {
    private let label: Text
    private let identifier: String

    public init(_ label: LocalizedStringKey = "Thinking…", identifier: String = "workspaceAssistant.thinking") {
        self.label = Text(label)
        self.identifier = identifier
    }

    /// A label already in the person's language, such as the stage of a job.
    public init(verbatim label: String, identifier: String) {
        self.label = Text(verbatim: label)
        self.identifier = identifier
    }

    public var body: some View {
        HStack(spacing: WrTheme.Space.s100) {
            TimelineView(.animation) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: WrTheme.Space.s100) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(WrTheme.Colors.ai)
                            .frame(width: 8, height: 8)
                            .opacity(Self.opacity(time: time, index: index))
                    }
                }
            }
            label
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .padding(.leading, WrTheme.Space.s50)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    /// From 0.25 to 1 and back each second, each dot 0.16 s after the one before.
    private static func opacity(time: TimeInterval, index: Int) -> Double {
        let phase = (time - Double(index) * 0.16).truncatingRemainder(dividingBy: 1.0)
        let rising = phase < 0.5 ? phase / 0.5 : (1 - phase) / 0.5
        return 0.25 + 0.75 * max(0, rising)
    }
}

/// A question of the AI: its options, then the free-text option. A question with no options
/// (the presentation assistant's first) shows the text box at once.
public struct InterviewAsking: View {
    let question: InterviewQuestion
    let prefix: String
    let placeholder: LocalizedStringKey
    let refusal: (String) -> String?
    let onAnswer: (String) -> Void
    @State private var typed = false
    @State private var describing: Bool
    @State private var description = ""

    public init(
        question: InterviewQuestion,
        prefix: String,
        placeholder: LocalizedStringKey = "Tell me in your own words",
        refusal: @escaping (String) -> String? = { _ in nil },
        onAnswer: @escaping (String) -> Void
    ) {
        self.question = question
        self.prefix = prefix
        self.placeholder = placeholder
        self.refusal = refusal
        self.onAnswer = onAnswer
        _describing = State(initialValue: question.options.isEmpty)
    }

    public var body: some View {
        TypedText(text: question.text, style: .headingMedium) {
            withAnimation(.easeOut(duration: 0.22)) { typed = true }
        }

        Revealed(visible: typed) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                AnswerOption(title: option, isSelected: false) { onAnswer(option) }
                    .accessibilityIdentifier("\(prefix).option.\(index)")
            }

            if !question.options.isEmpty {
                AnswerOption(title: String(localized: "I would like to describe it"), systemImage: "pencil", isSelected: describing) {
                    withAnimation(.easeOut(duration: 0.15)) { describing = true }
                }
                .accessibilityIdentifier("\(prefix).describe")
            }

            if describing {
                DescriptionField(
                    text: $description,
                    placeholder: placeholder,
                    identifier: "\(prefix).description",
                    minLines: question.options.isEmpty ? 5 : 3
                )
                let refused = refusal(description)
                if let refused { WrErrorText(refused) }
                WrButton("Send", kind: .primary, size: .large, fillsWidth: true) {
                    onAnswer(description)
                }
                .disabled(refused != nil || description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("\(prefix).send")
            }
        }
    }
}

/// Why the AI could not answer, with a way to try again and, optionally, another way out.
public struct InterviewFailed: View {
    let message: String
    let secondaryTitle: LocalizedStringKey?
    let onRetry: () -> Void
    let onSecondary: () -> Void

    public init(
        message: String,
        secondaryTitle: LocalizedStringKey? = nil,
        onRetry: @escaping () -> Void,
        onSecondary: @escaping () -> Void = {}
    ) {
        self.message = message
        self.secondaryTitle = secondaryTitle
        self.onRetry = onRetry
        self.onSecondary = onSecondary
    }

    public var body: some View {
        WrErrorText(message)
        VStack(spacing: WrTheme.Space.s100) {
            WrButton("Try again", kind: .primary, size: .large, fillsWidth: true, action: onRetry)
            if let secondaryTitle {
                WrButton(secondaryTitle, kind: .ghost, size: .large, fillsWidth: true, action: onSecondary)
            }
        }
    }
}

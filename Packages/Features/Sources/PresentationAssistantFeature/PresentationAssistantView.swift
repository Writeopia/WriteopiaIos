import AssistantUI
import SwiftUI
import WrDesign
import WrInterview
import WrModels
import WrNetwork
import WrPresentations
import WrTheme

/// What the documents menu needs to open the presentation assistant: the AI interview and the
/// making of the presentation. Only in an online workspace.
public struct PresentationAssistantDependencies {
    public let interview: any PresentationInterviewAPI
    public let generator: any BriefPresentationGenerating

    public init(interview: any PresentationInterviewAPI, generator: any BriefPresentationGenerating) {
        self.interview = interview
        self.generator = generator
    }

    public init(client: APIClient, generator: any BriefPresentationGenerating) {
        self.init(interview: PresentationInterviewService(client: client), generator: generator)
    }
}

/// "+ → Presentation": the person explains the presentation they want, the AI asks what it still
/// needs, sums it up and makes it. Drawn like the workspace assistant, in a card on a large screen
/// and on the whole screen on a phone; `onClose` leaves it.
public struct PresentationAssistantView: View {
    private let viewModel: PresentationAssistantViewModel
    private let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var failedToOpen = false

    public init(
        viewModel: PresentationAssistantViewModel,
        onClose: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        Group {
            if case .ready = viewModel.state {
                // The brief takes the whole height, so a long one reads without scrolling the screen.
                card.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView { card }
            }
        }
        .background(WrTheme.Colors.bgCanvas)
        .task(id: viewModel.ai) { await viewModel.prepare() }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                WrButton("Back", systemImage: "chevron.left", kind: .ghost) {
                    viewModel.leave()
                    onClose()
                }
                .accessibilityIdentifier("presentationAssistant.back")
                Spacer()
                PresentationAiChoice(
                    options: viewModel.hasStarted ? [viewModel.ai] : viewModel.ais,
                    selection: Binding(get: { viewModel.ai }, set: { viewModel.ai = $0 })
                )
            }
            .padding(.horizontal, WrTheme.Space.s200)
            .padding(.vertical, WrTheme.Space.s100)
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
            AssistantHeader("Presentation assistant")
            content
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(WrTheme.Space.s300)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case let .setup(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .wrTextStyle(.bodyLarge)
                .foregroundStyle(WrTheme.Colors.textPrimary)

        case let .asking(question, number):
            InterviewAsking(
                question: question,
                prefix: "presentationAssistant",
                placeholder: number == 1
                    ? "For example: ten slides on our quarterly results for the board, clean and confident"
                    : "Tell me in your own words",
                refusal: viewModel.refusal
            ) { answer in
                Task { await viewModel.answer(answer) }
            }
            .id("\(number).\(question.text)")

        case .thinking:
            ThinkingDots(identifier: "presentationAssistant.thinking")

        case let .failed(message):
            InterviewFailed(
                message: message ?? String(localized: "The assistant couldn't answer. Check your connection and try again."),
                secondaryTitle: "Start over",
                onRetry: { Task { await viewModel.retry() } },
                onSecondary: viewModel.startOver
            )

        case let .ready(brief):
            BriefForm(
                brief: brief,
                onCreate: { edited in Task { await viewModel.create(edited) } },
                onStartOver: viewModel.startOver
            )

        case let .generating(brief, stage):
            TypedText(text: brief.title, style: .headingLarge)
            Text("Making your presentation")
                .wrTextStyle(.bodyMedium)
                .foregroundStyle(WrTheme.Colors.textSecondary)
            ThinkingDots(verbatim: stage, identifier: "presentationAssistant.generating")

        case let .generationFailed(brief, message):
            InterviewFailed(
                message: message,
                secondaryTitle: "Start over",
                onRetry: { Task { await viewModel.create(brief) } },
                onSecondary: viewModel.startOver
            )

        case let .done(presentation):
            TypedText(text: String(localized: "Your presentation is ready"), style: .headingLarge)
            Text(presentation.title)
                .wrTextStyle(.labelLarge)
                .foregroundStyle(WrTheme.Colors.textPrimary)
            Group {
                if failedToOpen {
                    Text("The presentation could not be opened. Please try again.")
                } else if let note = presentation.note {
                    Text(note)
                }
            }
            .wrTextStyle(.bodyMedium)
            .foregroundStyle(WrTheme.Colors.textSecondary)
            VStack(spacing: WrTheme.Space.s100) {
                WrButton("Open presentation", systemImage: "arrow.up.right.square", kind: .primary, size: .large, fillsWidth: true) {
                    Task { await open(presentation) }
                }
                .accessibilityIdentifier("presentationAssistant.open")
                WrButton("Done", kind: .ghost, size: .large, fillsWidth: true, action: onClose)
                    .accessibilityIdentifier("presentationAssistant.done")
            }
            .task(id: presentation.id) {
                // Opened once, like the other apps; the buttons stay to open it again.
                if !presentation.isOpen { await open(presentation) }
            }
        }
    }
}

extension PresentationAssistantView {
    private func open(_ presentation: MadePresentation) async {
        let url = await presentation.link()
        failedToOpen = url == nil
        if let url { openURL(url) }
    }
}

/// The presentation the AI understood: its title and what it will cover, to change, then create.
private struct BriefForm: View {
    let onCreate: (PresentationBrief) -> Void
    let onStartOver: () -> Void
    @State private var typed = false
    @State private var title: String
    @State private var brief: String
    @State private var invalid = false

    init(brief: PresentationBrief, onCreate: @escaping (PresentationBrief) -> Void, onStartOver: @escaping () -> Void) {
        self.onCreate = onCreate
        self.onStartOver = onStartOver
        _title = State(initialValue: brief.title)
        _brief = State(initialValue: brief.brief)
    }

    var body: some View {
        TypedText(text: String(localized: "Here is the presentation I will make"), style: .headingLarge) {
            withAnimation(.easeOut(duration: 0.22)) { typed = true }
        }

        Revealed(visible: typed) {
            Text("Change the title or the description if you like, then create it.")
                .wrTextStyle(.bodyMedium)
                .foregroundStyle(WrTheme.Colors.textSecondary)

            WrTextField("Title", text: $title)
                .accessibilityIdentifier("presentationAssistant.title")
                .onChange(of: title) { invalid = false }

            Text("What it will cover")
                .wrTextStyle(.labelMedium)
                .foregroundStyle(WrTheme.Colors.textSecondary)
            BriefEditor(text: $brief)
                .onChange(of: brief) { invalid = false }

            if invalid {
                WrErrorText(String(localized: "Write a title and a description"))
            }

            WrButton("Create presentation", kind: .primary, size: .large, fillsWidth: true) {
                let edited = PresentationBrief(title: title, brief: brief)
                if edited.isValid { onCreate(edited) } else { invalid = true }
            }
            .accessibilityIdentifier("presentationAssistant.create")
            WrButton("Start over", kind: .ghost, size: .large, fillsWidth: true, action: onStartOver)
                .accessibilityIdentifier("presentationAssistant.startOver")
        }
    }
}

/// The brief: as tall as the screen leaves it, scrolling inside when it is longer.
private struct BriefEditor: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .wrTextStyle(.bodyLarge)
            .foregroundStyle(WrTheme.Colors.textPrimary)
            .focused($isFocused)
            .padding(WrTheme.Space.s100)
            .frame(minHeight: 120, maxHeight: .infinity)
            .background(WrTheme.Colors.bgRaised, in: RoundedRectangle(cornerRadius: WrTheme.Radius.md))
            .overlay {
                RoundedRectangle(cornerRadius: WrTheme.Radius.md)
                    .strokeBorder(isFocused ? WrTheme.Colors.accent : WrTheme.Colors.borderDefault, lineWidth: isFocused ? 1.5 : 1)
            }
            .accessibilityLabel(Text("What it will cover"))
            .accessibilityIdentifier("presentationAssistant.brief")
    }
}

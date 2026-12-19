import SwiftUI
import WrDesign
import WrTheme

/// The workspace assistant, like `WorkspaceAssistantScreen` of the Compose app: an AI that writes to
/// the person, one line at a time, to understand how the new workspace will be used, then proposes
/// its folders and templates. Only the content of the card: the screen around it (the card on a
/// large screen, the whole screen on a phone, the way back) is the host's. `onExit` is called once
/// the person skipped or created the workspace.
public struct WorkspaceAssistantView: View {
    private let viewModel: WorkspaceAssistantViewModel
    private let onExit: (WorkspaceAssistantExit) -> Void

    public init(viewModel: WorkspaceAssistantViewModel, onExit: @escaping (WorkspaceAssistantExit) -> Void) {
        self.viewModel = viewModel
        self.onExit = onExit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
            AssistantHeader()

            switch viewModel.state {
            case .loading, .thinking:
                ThinkingDots()

            case .welcome:
                Welcome(
                    onCreate: { viewModel.start(firstQuestion: Self.firstQuestion) },
                    onSkip: viewModel.skip
                )

            case let .asking(question, number):
                Asking(question: question) { answer in
                    Task { await viewModel.answer(answer) }
                }
                // A new question starts typed out again, with its own free text.
                .id("\(number).\(question.text)")

            case .failed:
                Failed(
                    onRetry: { Task { await viewModel.retry() } },
                    onSkip: viewModel.skip
                )

            case let .proposal(proposal):
                ProposalView(
                    proposal: proposal,
                    onCreate: { name in Task { await viewModel.create(name: name) } },
                    onRemoveFolder: viewModel.removeFolder,
                    onRemoveDocument: viewModel.removeDocument,
                    onStartOver: viewModel.startOver
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await viewModel.load() }
        .onChange(of: viewModel.exit) { _, exit in
            if let exit { onExit(exit) }
        }
    }

    /// The app's own first question, in the person's language, asked without the AI.
    static var firstQuestion: InterviewQuestion {
        InterviewQuestion(
            text: String(localized: "What are you using Writeopia for?"),
            options: [
                String(localized: "Work. For my company"),
                String(localized: "General personal use"),
                String(localized: "Diary"),
            ]
        )
    }
}

private let typingInterval = Duration.milliseconds(18)

private struct AssistantHeader: View {
    var body: some View {
        HStack(spacing: WrTheme.Space.s150) {
            Image(systemName: "sparkles")
                .font(.system(size: WrTheme.Size.iconSm))
                .foregroundStyle(WrTheme.Colors.ai)
                .frame(width: WrTheme.Size.controlMd, height: WrTheme.Size.controlMd)
                .background(WrTheme.Colors.aiSubtle, in: Circle())
                .accessibilityHidden(true)
            Text("Workspace assistant")
                .textCase(.uppercase)
                .wrTextStyle(.overline)
                .foregroundStyle(WrTheme.Colors.ai)
        }
    }
}

/// `text` written out a character at a time, like someone typing; `onDone` once it is all there.
/// Screen readers get the whole text at once.
private struct TypedText: View {
    let text: String
    let style: WrTextStyle
    var onDone: () -> Void = {}
    @State private var shown = 0

    var body: some View {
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
private struct Revealed<Content: View>: View {
    let visible: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if visible {
            VStack(alignment: .leading, spacing: WrTheme.Space.s150) {
                content
            }
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }
}

private struct Welcome: View {
    let onCreate: () -> Void
    let onSkip: () -> Void
    @State private var typed = false

    var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s150) {
            TypedText(text: String(localized: "Hi, let's create your workspace"), style: .headingLarge) {
                withAnimation(.easeOut(duration: 0.22)) { typed = true }
            }
            Revealed(visible: typed) {
                Text("I'll ask a few quick questions to understand how you'll use it.")
                    .wrTextStyle(.bodyMedium)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
            }
        }

        Revealed(visible: typed) {
            WrButton("Create", kind: .primary, size: .large, fillsWidth: true, action: onCreate)
                .accessibilityIdentifier("workspaceAssistant.create")
            WrButton("Skip", kind: .ghost, size: .large, fillsWidth: true, action: onSkip)
                .accessibilityIdentifier("workspaceAssistant.skip")
        }
    }
}

private struct Asking: View {
    let question: InterviewQuestion
    let onAnswer: (String) -> Void
    @State private var typed = false
    @State private var describing = false
    @State private var description = ""

    var body: some View {
        TypedText(text: question.text, style: .headingMedium) {
            withAnimation(.easeOut(duration: 0.22)) { typed = true }
        }

        Revealed(visible: typed) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                AnswerOption(title: option, isSelected: false) { onAnswer(option) }
                    .accessibilityIdentifier("workspaceAssistant.option.\(index)")
            }

            AnswerOption(title: String(localized: "I would like to describe it"), systemImage: "pencil", isSelected: describing) {
                withAnimation(.easeOut(duration: 0.15)) { describing = true }
            }
            .accessibilityIdentifier("workspaceAssistant.describe")

            if describing {
                DescriptionField(text: $description)
                WrButton("Send", kind: .primary, size: .large, fillsWidth: true) {
                    onAnswer(description)
                }
                .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("workspaceAssistant.send")
            }
        }
    }
}

/// One answer to pick: a bordered row, the accent when hovered or chosen.
private struct AnswerOption: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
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

/// The free-text answer: three lines tall, growing with the text.
private struct DescriptionField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Tell me in your own words", text: $text, axis: .vertical)
            .lineLimit(3...8)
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
            .accessibilityIdentifier("workspaceAssistant.description")
            .onAppear { isFocused = true }
    }
}

/// Three dots rising in turn while the AI decides what comes next.
private struct ThinkingDots: View {
    var body: some View {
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
            Text("Thinking…")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textTertiary)
                .padding(.leading, WrTheme.Space.s50)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("workspaceAssistant.thinking")
    }

    /// From 0.25 to 1 and back each second, each dot 0.16 s after the one before.
    private static func opacity(time: TimeInterval, index: Int) -> Double {
        let phase = (time - Double(index) * 0.16).truncatingRemainder(dividingBy: 1.0)
        let rising = phase < 0.5 ? phase / 0.5 : (1 - phase) / 0.5
        return 0.25 + 0.75 * max(0, rising)
    }
}

private struct Failed: View {
    let onRetry: () -> Void
    let onSkip: () -> Void

    var body: some View {
        WrErrorText(String(localized: "The assistant couldn't answer. Check your connection and try again."))
        VStack(spacing: WrTheme.Space.s100) {
            WrButton("Try again", kind: .primary, size: .large, fillsWidth: true, action: onRetry)
            WrButton("Skip", kind: .ghost, size: .large, fillsWidth: true, action: onSkip)
        }
    }
}

private struct ProposalView: View {
    let proposal: WorkspaceAssistantState.Proposal
    let onCreate: (String) -> Void
    let onRemoveFolder: ([Int]) -> Void
    let onRemoveDocument: ([Int], Int) -> Void
    let onStartOver: () -> Void
    @State private var typed = false
    @State private var name: String
    @State private var invalidName = false

    init(
        proposal: WorkspaceAssistantState.Proposal,
        onCreate: @escaping (String) -> Void,
        onRemoveFolder: @escaping ([Int]) -> Void,
        onRemoveDocument: @escaping ([Int], Int) -> Void,
        onStartOver: @escaping () -> Void
    ) {
        self.proposal = proposal
        self.onCreate = onCreate
        self.onRemoveFolder = onRemoveFolder
        self.onRemoveDocument = onRemoveDocument
        self.onStartOver = onStartOver
        _name = State(initialValue: proposal.suggestedName)
    }

    var body: some View {
        TypedText(text: String(localized: "Here's the workspace I'd create"), style: .headingLarge) {
            withAnimation(.easeOut(duration: 0.22)) { typed = true }
        }

        Revealed(visible: typed) {
            Text("You can rename, move or delete any of it later.")
                .wrTextStyle(.bodyMedium)
                .foregroundStyle(WrTheme.Colors.textSecondary)

            StructurePreview(
                structure: proposal.structure,
                onRemoveFolder: proposal.isCreating ? nil : onRemoveFolder,
                onRemoveDocument: proposal.isCreating ? nil : onRemoveDocument
            )

            VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
                Text("Workspace name")
                    .wrTextStyle(.labelMedium)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                WrTextField("Workspace name", text: $name, systemImage: nil)
                    .onSubmit(create)
                    .submitLabel(.done)
                    .onChange(of: name) { invalidName = false }
                    .accessibilityIdentifier("workspaceAssistant.name")
            }
            if invalidName {
                WrErrorText(String(localized: "Use 3 to 30 characters."))
            }
            if proposal.createFailed {
                WrErrorText(String(localized: "Could not create the workspace"))
            }

            WrButton("Create workspace", kind: .primary, size: .large, fillsWidth: true, isLoading: proposal.isCreating, action: create)
                .accessibilityIdentifier("workspaceAssistant.createWorkspace")
            Button("Start over", action: onStartOver)
                .buttonStyle(.plain)
                .wrTextStyle(.labelSmall)
                .foregroundStyle(WrTheme.Colors.textLink)
                .disabled(proposal.isCreating)
                .frame(maxWidth: .infinity)
        }
    }

    private func create() {
        guard !proposal.isCreating else { return }
        if WorkspaceAssistantViewModel.isValidName(name) {
            invalidName = false
            onCreate(name)
        } else {
            invalidName = true
        }
    }
}

/// The workspace about to be made, as it will look in the side menu: the folders the AI proposed,
/// the templates inside them, and the Tutorials folder the backend adds.
private struct StructurePreview: View {
    let structure: WorkspaceStructure
    let onRemoveFolder: (([Int]) -> Void)?
    let onRemoveDocument: (([Int], Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(PreviewItem.rows(of: structure)) { row in
                PreviewRow(
                    systemImage: row.document == nil ? "folder" : "doc.text",
                    title: row.title,
                    depth: row.depth,
                    removeLabel: row.document == nil ? "Remove folder" : "Remove document",
                    onRemove: removal(for: row)
                )
            }
            // Always made by the backend, so it can't be removed here.
            PreviewRow(
                systemImage: "folder",
                title: tutorialsFolder,
                depth: 0,
                detail: String(localized: "How to use Writeopia")
            )
        }
        .padding(.vertical, WrTheme.Space.s100)
        .padding(.horizontal, WrTheme.Space.s150)
        .background(WrTheme.Colors.bgSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
        .accessibilityIdentifier("workspaceAssistant.structure")
    }

    private func removal(for row: PreviewItem) -> (() -> Void)? {
        if let document = row.document {
            return onRemoveDocument.map { remove in { remove(row.path, document) } }
        }
        return onRemoveFolder.map { remove in { remove(row.path) } }
    }
}

private struct PreviewRow: View {
    let systemImage: String
    let title: String
    let depth: Int
    var detail: String?
    var removeLabel: LocalizedStringKey = ""
    var onRemove: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: WrTheme.Space.s100) {
            Image(systemName: systemImage)
                .font(.system(size: WrTheme.Size.iconSm - 2))
                .foregroundStyle(WrTheme.Colors.iconSecondary)
                .frame(width: WrTheme.Size.iconSm)
            Text(title)
                .wrTextStyle(.labelMedium)
                .foregroundStyle(WrTheme.Colors.textPrimary)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let onRemove, showsRemove {
                Button(action: onRemove) {
                    Image(systemName: "trash")
                        .font(.system(size: WrTheme.Size.iconSm - 2))
                        .foregroundStyle(WrTheme.Colors.iconSecondary)
                        .padding(WrTheme.Space.s50)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(removeLabel)
            }
        }
        .padding(.leading, WrTheme.Space.s100 + WrTheme.Space.s300 * CGFloat(depth))
        .padding(.trailing, WrTheme.Space.s50)
        .frame(minHeight: 32)
        .background(
            isHovered && onRemove != nil ? WrTheme.Colors.bgHover : .clear,
            in: RoundedRectangle(cornerRadius: WrTheme.Radius.md)
        )
        .onHover { isHovered = $0 }
    }

    /// Touch screens have no hover: there the trash is always shown.
    private var showsRemove: Bool {
        #if os(macOS)
        isHovered
        #else
        true
        #endif
    }
}

/// The name the backend gives the folder of tutorials (`WorkspaceStructureRules.TUTORIALS_FOLDER`).
private let tutorialsFolder = "Tutorials"

/// A line of the preview. `path` locates its folder, or for a document the folder holding it
/// (empty outside any folder), `document` being then its index there; nil for a folder.
struct PreviewItem: Identifiable, Equatable {
    let title: String
    let depth: Int
    let path: [Int]
    var document: Int?

    var id: String { path.map(String.init).joined(separator: ".") + (document.map { "#\($0)" } ?? "") }

    /// The tree flattened in the order of a side menu: each folder, then its folders, then its documents.
    static func rows(of structure: WorkspaceStructure) -> [PreviewItem] {
        var rows: [PreviewItem] = []

        func add(_ folder: FolderTemplate, path: [Int]) {
            let depth = path.count - 1
            rows.append(PreviewItem(title: folder.name, depth: depth, path: path))
            for (i, child) in folder.folders.enumerated() { add(child, path: path + [i]) }
            for (i, document) in folder.documents.enumerated() {
                rows.append(PreviewItem(title: document.title, depth: depth + 1, path: path, document: i))
            }
        }

        for (i, folder) in structure.folders.enumerated() { add(folder, path: [i]) }
        for (i, document) in structure.documents.enumerated() {
            rows.append(PreviewItem(title: document.title, depth: 0, path: [], document: i))
        }
        return rows
    }
}

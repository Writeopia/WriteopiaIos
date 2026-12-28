#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WrAI
import WrDesign
import WrInterview
import WrLocalPresentations

/// "+ → Presentation on this Mac": asks what to present, makes it with the local model, and lists
/// the ones made before.
struct LocalPresentationsSheet: View {
    let library: LocalPresentations
    /// Nil while no local model is set up.
    let ai: (any StructuredGenerating)?
    /// Where a new presentation goes.
    let folderId: String
    /// What the sheet was opened for.
    let place: LocalPresentationsPlace

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var request = PresentationRequest(source: "")
    /// The questions of the model, once the person said what the presentation is about.
    @State private var questions: InterviewFlow<PresentationRequest>?
    /// The presentation being edited.
    @State private var editing: String?
    /// The presentation being made, until the browser shows it.
    @State private var making: String?
    @State private var error: String?
    @State private var deleting: LocalPresentation?

    init(library: LocalPresentations, ai: (any StructuredGenerating)?, folderId: String, place: LocalPresentationsPlace) {
        self.library = library
        self.ai = ai
        self.folderId = folderId
        self.place = place
        if case .editing(let id) = place { _editing = State(initialValue: id) }
        if case .waiting(let id) = place { _making = State(initialValue: id) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let editing {
                    LocalPresentationEditor(library: library, id: editing, ai: ai)
                } else if let making {
                    LocalPresentationWaiting(library: library, id: making) {
                        if let ai { library.resume(making, ai: ai) { openURL($0) } }
                    }
                } else if let questions {
                    LocalPresentationQuestions(request: request, flow: questions, onCreate: create)
                } else {
                    start
                }
            }
            .navigationTitle("Presentation on this Mac")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Closing while it is made leaves it going, in the AI tasks.
                    if editing != nil, place == .new {
                        Button("Back") { editing = nil }
                    } else if editing != nil || questions == nil || making != nil {
                        Button("Close") { dismiss() }
                    } else {
                        Button("Back") { questions = nil }
                    }
                }
                if let editing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Open in the browser") { open(editing) }
                    }
                } else if questions == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Continue", action: ask)
                            .disabled(ai == nil || !request.isValid)
                            .accessibilityIdentifier("localPresentation.continue")
                    }
                }
            }
        }
        .task { await ai?.prewarm() }
        .onChange(of: library.shown) { _, shown in
            if let making, shown.contains(making) { dismiss() }
        }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .confirmationDialog(
            "Delete this presentation?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { presentation in
            Button("Delete", role: .destructive) { attempt { try library.delete(presentation.id) } }
        } message: { presentation in
            Text("\"\(presentation.title)\" will be deleted.")
        }
    }

    /// What to present, and the presentations made before.
    private var start: some View {
        WrSheetList {
            if ai == nil {
                Section {
                    Label("Set up the local AI in Settings to create presentations on this Mac.", systemImage: "exclamationmark.triangle")
                }
            } else {
                form
            }
            if !library.presentations.isEmpty {
                Section("On this Mac") {
                    ForEach(library.presentations) { row($0) }
                }
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        Section {
            TextEditor(text: $request.source)
                .font(.body)
                .frame(height: 130)
                .accessibilityLabel("What is the presentation about?")
                .accessibilityIdentifier("localPresentation.source")
        } header: {
            Text("What is the presentation about?")
        } footer: {
            if request.isTooLong {
                Text("This text is too long for the local AI. Shorten it.").foregroundStyle(.red)
            } else {
                Text("Describe it, or paste the text to present. It is made with your local AI and stays on this Mac.")
            }
        }
        Section {
            Picker("Theme", selection: $request.theme) {
                Text("Automatic").tag(String?.none)
                ForEach(library.themes) { Text($0.id.capitalized).tag(String?.some($0.id)) }
            }
        }
    }

    private func row(_ presentation: LocalPresentation) -> some View {
        let isWorking = library.isWorking(on: presentation.id)
        return HStack {
            VStack(alignment: .leading) {
                Text(presentation.title).lineLimit(1)
                Group {
                    if isWorking {
                        Text("Being written…")
                    } else if presentation.isFinished {
                        Text(presentation.createdAt, format: .relative(presentation: .named))
                    } else {
                        Text("Not finished")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if isWorking {
                ProgressView().controlSize(.small)
            } else if !presentation.isFinished, let ai {
                Button("Continue") { library.resume(presentation.id, ai: ai) { openURL($0) } }
            }
            if presentation.deck != nil {
                Button("Edit") { editing = presentation.id }
                    .accessibilityIdentifier("localPresentation.edit")
                Button("Open") { open(presentation.id) }
            }
            Menu {
                Button("Export as HTML…") { export(presentation) }.disabled(!presentation.isFinished)
                Button("Delete", role: .destructive) { deleting = presentation }
            } label: {
                Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func ask() {
        guard let ai, request.isValid else { return }
        questions = LocalPresentationInterview(ai: ai).flow(for: request)
    }

    private func create(_ request: PresentationRequest) {
        guard let ai, request.isValid else { return }
        attempt {
            making = try library.create(request, folderId: folderId, ai: ai) { openURL($0) }
        }
    }

    private func open(_ id: String) {
        Task {
            do { openURL(try await library.url(for: id)) } catch { self.error = error.localizedDescription }
        }
    }

    private func export(_ presentation: LocalPresentation) {
        attempt { try library.exportAskingWhere(presentation) }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }
}

extension LocalPresentations {
    /// Asks where to save the presentation as one HTML file.
    func exportAskingWhere(_ presentation: LocalPresentation) throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = presentation.title
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try export(presentation.id).write(to: url, options: .atomic)
    }
}
#endif

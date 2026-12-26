#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WrAI
import WrDesign
import WrLocalPresentations

/// "+ → Presentation on this Mac": asks what to present, makes it with the local model, and lists
/// the ones made before.
struct LocalPresentationsSheet: View {
    let library: LocalPresentations
    /// Nil while no local model is set up.
    let ai: (any StructuredGenerating)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var request = PresentationRequest(source: "", slideCount: 8)
    @State private var error: String?
    @State private var deleting: LocalPresentation?

    var body: some View {
        NavigationStack {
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
            .navigationTitle("Presentation on this Mac")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(ai == nil || !request.isValid)
                        .accessibilityIdentifier("localPresentation.create")
                }
            }
        }
        .task { await ai?.prewarm() }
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
            Stepper("Slides: \(request.slideCount)", value: $request.slideCount, in: PresentationRequest.slideCounts)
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
                        Text("Being created…")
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
                Button("Open") { open(presentation) }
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

    private func create() {
        guard let ai, request.isValid else { return }
        attempt {
            try library.create(request, ai: ai) { openURL($0) }
            // The AI tasks show how it goes, and the browser opens with the outline.
            dismiss()
        }
    }

    private func open(_ presentation: LocalPresentation) {
        Task {
            do { openURL(try await library.url(for: presentation.id)) } catch { self.error = error.localizedDescription }
        }
    }

    private func export(_ presentation: LocalPresentation) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = presentation.title
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt { try library.export(presentation.id).write(to: url, options: .atomic) }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }
}
#endif

#if os(macOS)
import AppKit
import PresentationAssistantFeature
import SwiftUI
import UniformTypeIdentifiers
import WrAI
import WrDesign
import WrLocalPresentations

/// A presentation made on this Mac, from its card: its editor, or how its making goes.
struct LocalPresentationsSheet: View {
    let library: LocalPresentations
    /// Nil while no local model is set up.
    let ai: (any StructuredGenerating)?
    let place: LocalPresentationsPlace

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                switch place {
                case .editing(let id):
                    LocalPresentationEditor(library: library, id: id, ai: ai)
                case .waiting(let id):
                    LocalPresentationWaiting(library: library, id: id) {
                        if let ai { library.resume(id, ai: ai) { openURL($0) } }
                    }
                }
            }
            .navigationTitle("Presentation")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Closing while it is made leaves it going, in the AI tasks.
                    Button("Close") { dismiss() }
                }
                if case .editing(let id) = place {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Open in the browser") { open(id) }
                    }
                }
            }
        }
        .onChange(of: library.shown) { _, shown in
            if case .waiting(let id) = place, shown.contains(id) { dismiss() }
        }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func open(_ id: String) {
        Task {
            do { openURL(try await library.url(for: id)) } catch { self.error = error.localizedDescription }
        }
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

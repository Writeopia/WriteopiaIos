import SwiftUI
import WrAI
import WrLocalPresentations

/// What the sheet of the presentations made on this Mac opens on.
enum LocalPresentationsPlace: Identifiable, Equatable {
    case new
    case editing(String)
    /// How the making of one goes, or why it stopped.
    case waiting(String)

    var id: String {
        switch self {
        case .new: "new"
        case .editing(let id): "editing-\(id)"
        case .waiting(let id): "waiting-\(id)"
        }
    }
}

/// What can be done with a presentation made on this Mac from its card.
struct LocalPresentationActions {
    var open: (LocalPresentation) -> Void
    var edit: (LocalPresentation) -> Void
    /// Nil while no local model is set up.
    var resume: ((LocalPresentation) -> Void)?
    var export: (LocalPresentation) -> Void
    /// Asks first.
    var delete: (LocalPresentation) -> Void
}

struct LocalPresentationActionButtons: View {
    let presentation: LocalPresentation
    let isBeingWritten: Bool
    let actions: LocalPresentationActions

    var body: some View {
        if presentation.deck != nil {
            Button("Open in the browser", systemImage: "safari") { actions.open(presentation) }
            Button("Edit", systemImage: "pencil") { actions.edit(presentation) }
        }
        if !presentation.isFinished, !isBeingWritten, let resume = actions.resume {
            Button("Continue", systemImage: "play") { resume(presentation) }
        }
        if presentation.isFinished {
            Button("Export as HTML…", systemImage: "square.and.arrow.down") { actions.export(presentation) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(presentation) }
    }
}

/// The sheet of the presentations made on this Mac, and the question before deleting one.
struct LocalPresentationsHost: ViewModifier {
    @Binding var place: LocalPresentationsPlace?
    @Binding var deleting: LocalPresentation?
    let library: LocalPresentations?
    let ai: (any StructuredGenerating)?
    /// Where a new one goes.
    let folderId: String
    let onDelete: (String) -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .sheet(item: $place) { place in
                if let library {
                    LocalPresentationsSheet(library: library, ai: ai, folderId: folderId, place: place)
                        .wrSheetSize(width: 580, height: 640)
                }
            }
            .confirmationDialog(
                "Delete this presentation?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { presentation in
                Button("Delete", role: .destructive) { onDelete(presentation.id) }
            } message: { presentation in
                Text("\"\(presentation.title)\" will be deleted.")
            }
        #else
        content
        #endif
    }
}

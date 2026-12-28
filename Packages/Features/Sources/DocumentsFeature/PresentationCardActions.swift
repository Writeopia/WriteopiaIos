import PresentationsFeature
import SwiftUI
import WrAI
import WrLocalPresentations
import WrModels
import WrPresentations

/// What can be done with a presentation from its card: its "more" menu and its context menu show
/// the same actions. `edit` is nil where the texts can't be edited (offline).
struct PresentationActions {
    var open: (WebPresentation) -> Void
    var edit: ((WebPresentation) -> Void)?
    var share: (WebPresentation) -> Void
    /// Asks first.
    var delete: (WebPresentation) -> Void
}

/// Open, edit, share and delete, like the Compose app's menu.
struct PresentationActionButtons: View {
    let presentation: WebPresentation
    let actions: PresentationActions

    var body: some View {
        Button("Open in the browser", systemImage: "safari") { actions.open(presentation) }
        if let edit = actions.edit {
            Button("Edit", systemImage: "pencil") { edit(presentation) }
        }
        Button("Share", systemImage: "square.and.arrow.up") { actions.share(presentation) }
        Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(presentation) }
    }
}

extension View {
    /// The actions of a presentation, on the right-click / long press of its card.
    @ViewBuilder
    func presentationContextMenu(
        _ item: FolderItem,
        actions: PresentationActions,
        localActions: LocalPresentationActions
    ) -> some View {
        if case .presentation(let presentation) = item {
            contextMenu { PresentationActionButtons(presentation: presentation, actions: actions) }
        } else if case .localPresentation(let presentation, let isBeingWritten) = item {
            contextMenu {
                LocalPresentationActionButtons(presentation: presentation, isBeingWritten: isBeingWritten, actions: localActions)
            }
        } else {
            self
        }
    }
}

/// Follows the presentations changed from this app (by Claude Code or in a menu), shares one, and
/// asks before deleting one.
struct PresentationChanges: ViewModifier {
    let viewModel: FolderContentsViewModel
    @Binding var deleting: WebPresentation?
    @Binding var sharing: ShareViewModel?
    /// The presentation whose texts are being edited, with the API that edits them.
    @Binding var editing: WebPresentation?
    let editor: WebPresentationEditing?
    let aiTasks: AiTasks

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .webPresentationsChanged)) { _ in
                Task { await viewModel.refreshPresentations() }
            }
            .confirmationDialog(
                "Delete this presentation?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { presentation in
                Button("Delete", role: .destructive) {
                    Task { await viewModel.deletePresentations(ids: [presentation.id]) }
                }
            } message: { presentation in
                Text("\"\(presentation.title)\" will be deleted, and its link will stop working for everyone who has it.")
            }
            .sheet(item: $sharing) { ShareSheet(viewModel: $0) }
            .sheet(item: $editing) { presentation in
                if let editor {
                    PresentationEditView(presentation: presentation, api: editor, aiTasks: aiTasks)
                }
            }
    }
}

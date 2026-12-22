import PresentationsFeature
import SwiftUI
import WrAI
import WrModels
import WrPresentations
#if canImport(UIKit)
import UIKit
#endif

/// What can be done with a presentation from its card: its "more" menu and its context menu show
/// the same actions. `edit` is nil where the texts can't be edited (offline).
struct PresentationActions {
    var open: (WebPresentation) -> Void
    var edit: ((WebPresentation) -> Void)?
    /// Asks before the change.
    var change: (WebPresentation, PresentationChange.Kind) -> Void
}

/// Something that changes who can open a presentation, waiting for the person to confirm it.
struct PresentationChange {
    enum Kind { case publish, unpublish, delete }

    let kind: Kind
    let presentation: WebPresentation
}

/// Open, publish (or copy the public link and unpublish), edit and delete, like the Compose app's menu.
struct PresentationActionButtons: View {
    let presentation: WebPresentation
    let actions: PresentationActions

    var body: some View {
        Button("Open in the browser", systemImage: "safari") { actions.open(presentation) }
        if let edit = actions.edit {
            Button("Edit", systemImage: "pencil") { edit(presentation) }
        }
        if presentation.isPublished {
            Button("Copy link", systemImage: "link") {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(presentation.url, forType: .string)
                #else
                UIPasteboard.general.string = presentation.url
                #endif
            }
            Button("Unpublish", systemImage: "lock") { actions.change(presentation, .unpublish) }
        } else {
            Button("Publish to web", systemImage: "globe") { actions.change(presentation, .publish) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { actions.change(presentation, .delete) }
    }
}

extension View {
    /// The actions of a presentation, on the right-click / long press of its card.
    @ViewBuilder
    func presentationContextMenu(_ item: FolderItem, actions: PresentationActions) -> some View {
        if case .presentation(let presentation) = item {
            contextMenu { PresentationActionButtons(presentation: presentation, actions: actions) }
        } else {
            self
        }
    }
}

/// Follows the presentations changed from this app (by Claude Code or in a menu), and asks before
/// publishing, unpublishing or deleting one.
struct PresentationChanges: ViewModifier {
    let viewModel: FolderContentsViewModel
    @Binding var pending: PresentationChange?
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
                title,
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { change in
                confirmButton(change)
            } message: { change in
                message(change)
            }
            .sheet(item: $editing) { presentation in
                if let editor {
                    PresentationEditView(presentation: presentation, api: editor, aiTasks: aiTasks)
                }
            }
    }

    private var title: LocalizedStringKey {
        switch pending?.kind {
        case .publish: "Publish this presentation?"
        case .unpublish: "Unpublish this presentation?"
        case .delete, nil: "Delete this presentation?"
        }
    }

    @ViewBuilder
    private func confirmButton(_ change: PresentationChange) -> some View {
        let id = change.presentation.id
        switch change.kind {
        case .publish:
            Button("Publish") { Task { await viewModel.setPublished(id: id, published: true) } }
        case .unpublish:
            Button("Unpublish") { Task { await viewModel.setPublished(id: id, published: false) } }
        case .delete:
            Button("Delete", role: .destructive) { Task { await viewModel.deletePresentations(ids: [id]) } }
        }
    }

    private func message(_ change: PresentationChange) -> Text {
        let title = change.presentation.title
        return switch change.kind {
        case .publish:
            Text("Anyone with the link of \"\(title)\" will be able to open it.")
        case .unpublish:
            Text("The link of \"\(title)\" will stop working. Only the members of the workspace will be able to open it.")
        case .delete where change.presentation.isPublished:
            Text("\"\(title)\" will be deleted, and its link will stop working for everyone who has it.")
        case .delete:
            Text("\"\(title)\" will be deleted.")
        }
    }
}

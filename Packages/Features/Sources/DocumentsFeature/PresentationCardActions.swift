import PresentationsFeature
import SwiftUI
import WrAI
import WrModels
import WrPresentations
#if canImport(UIKit)
import UIKit
#endif

/// What can be done with a published presentation from its card: its "more" menu and its
/// context menu show the same actions. `edit` is nil where the texts can't be edited (offline).
struct PresentationActions {
    var open: (WebPresentation) -> Void
    var edit: ((WebPresentation) -> Void)?
    var unpublish: (WebPresentation) -> Void
}

/// Open, copy the link, edit and unpublish, in the order of the Compose app's menu.
struct PresentationActionButtons: View {
    let presentation: WebPresentation
    let actions: PresentationActions

    var body: some View {
        Button("Open in the browser", systemImage: "safari") { actions.open(presentation) }
        Button("Copy link", systemImage: "link") {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(presentation.url, forType: .string)
            #else
            UIPasteboard.general.string = presentation.url
            #endif
        }
        if let edit = actions.edit {
            Button("Edit", systemImage: "pencil") { edit(presentation) }
        }
        Button("Unpublish", systemImage: "trash", role: .destructive) { actions.unpublish(presentation) }
    }
}

extension View {
    /// The actions of a published presentation, on the right-click / long press of its card.
    @ViewBuilder
    func presentationContextMenu(_ item: FolderItem, actions: PresentationActions) -> some View {
        if case .presentation(let presentation) = item {
            contextMenu { PresentationActionButtons(presentation: presentation, actions: actions) }
        } else {
            self
        }
    }
}

/// Follows the presentations published or unpublished from this app (by Claude Code or in a
/// menu), and asks before taking one down.
struct PresentationUnpublishing: ViewModifier {
    let viewModel: FolderContentsViewModel
    @Binding var unpublishing: WebPresentation?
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
                "Unpublish this presentation?",
                isPresented: Binding(get: { unpublishing != nil }, set: { if !$0 { unpublishing = nil } }),
                titleVisibility: .visible,
                presenting: unpublishing
            ) { presentation in
                Button("Unpublish", role: .destructive) {
                    Task { await viewModel.unpublish(ids: [presentation.id]) }
                }
            } message: { presentation in
                Text("The link of \"\(presentation.title)\" will stop working for everyone who has it.")
            }
            .sheet(item: $editing) { presentation in
                if let editor {
                    PresentationEditView(presentation: presentation, api: editor, aiTasks: aiTasks)
                }
            }
    }
}

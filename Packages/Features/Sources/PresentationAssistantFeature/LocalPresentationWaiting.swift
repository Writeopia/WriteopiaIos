#if os(macOS)
import AssistantUI
import SwiftUI
import WrDesign
import WrLocalPresentations
import WrTheme

/// Waits for the presentation until a browser shows it, and says when it can't be made.
package struct LocalPresentationWaiting: View {
    private let library: LocalPresentations
    private let id: String
    private let onRetry: () -> Void

    package init(library: LocalPresentations, id: String, onRetry: @escaping () -> Void) {
        self.library = library
        self.id = id
        self.onRetry = onRetry
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
            if library[id]?.deck != nil, library.failures[id] == nil {
                ThinkingDots("Opening the presentation in the browser", identifier: "localPresentation.opening")
                if !library.isWorking(on: id) {
                    // Everything is written and no browser came: its page may have been closed.
                    WrButton("Open presentation", systemImage: "arrow.up.right.square", kind: .ghost, size: .large, fillsWidth: true, action: onRetry)
                }
            } else if library.isWorking(on: id) {
                ThinkingDots("Planning the presentation", identifier: "localPresentation.planning")
            } else {
                InterviewFailed(
                    message: library.failures[id] ?? String(localized: "The presentation was stopped."),
                    onRetry: onRetry
                )
            }
        }
        .padding(WrTheme.Space.s300)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif

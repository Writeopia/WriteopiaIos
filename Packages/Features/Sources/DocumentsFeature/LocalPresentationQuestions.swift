#if os(macOS)
import AssistantUI
import SwiftUI
import WrDesign
import WrInterview
import WrLocalPresentations
import WrTheme

/// The questions of the local model before it makes the presentation. `onCreate` gets the request
/// with what was answered, once the model knows enough.
struct LocalPresentationQuestions: View {
    let request: PresentationRequest
    let flow: InterviewFlow<PresentationRequest>
    let onCreate: (PresentationRequest) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
                content
            }
            .padding(WrTheme.Space.s300)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            await flow.resume(InterviewProgress(answers: [
                InterviewAnswer(question: String(localized: "What is the presentation about?"), answer: request.source),
            ]))
        }
        .onChange(of: flow.step) { _, step in
            if case .concluded(let request) = step { onCreate(request) }
        }
        .onDisappear { flow.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        switch flow.step {
        case let .asking(question, number):
            InterviewAsking(question: question, prefix: "localPresentation", placeholder: "Tell me in your own words") { answer in
                Task { await flow.answer(answer) }
            }
            .id("\(number).\(question.text)")
        case .failed(let message):
            InterviewFailed(
                message: message ?? String(localized: "The local AI couldn't answer. Please try again."),
                onRetry: { Task { await flow.retry() } }
            )
        case .idle, .thinking, .concluded:
            ThinkingDots(identifier: "localPresentation.thinking")
        }
    }
}

/// Waits for the presentation until a browser shows it, and says when it can't be made.
struct LocalPresentationWaiting: View {
    let library: LocalPresentations
    let id: String
    let onRetry: () -> Void

    var body: some View {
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

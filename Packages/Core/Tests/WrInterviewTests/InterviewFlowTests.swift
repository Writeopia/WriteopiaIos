import Foundation
import Testing
@testable import WrInterview

/// The backend of the tests: answers in order, and records what it was asked.
private final class ScriptedNext {
    var turns: [Result<InterviewTurn<String>, Error>]
    var asked: [[InterviewAnswer]] = []

    init(_ turns: [Result<InterviewTurn<String>, Error>]) {
        self.turns = turns
    }

    func next(_ answers: [InterviewAnswer]) async throws -> InterviewTurn<String> {
        asked.append(answers)
        guard !turns.isEmpty else { throw URLError(.notConnectedToInternet) }
        return try turns.removeFirst().get()
    }
}

private let first = InterviewQuestion(text: "What do you want?", options: [])
private let second = InterviewQuestion(text: "Who for?", options: ["Team", "Board"])

@Suite struct InterviewFlowTests {
    @Test func theFirstQuestionIsTheAppsOwnThenTheAiAsksUntilItConcludes() async {
        let backend = ScriptedNext([.success(.question(second)), .success(.conclusion("the brief"))])
        var saved: [InterviewProgress<String>] = []
        let flow = InterviewFlow<String>(next: backend.next, onProgress: { saved.append($0) })

        flow.start(first)
        #expect(flow.step == .asking(first, number: 1))
        #expect(backend.asked.isEmpty, "no AI call for the first question")

        await flow.answer("  A talk  ")
        #expect(flow.step == .asking(second, number: 2))
        await flow.answer("Board")

        #expect(flow.step == .concluded("the brief"))
        #expect(backend.asked.last == [
            InterviewAnswer(question: "What do you want?", answer: "A talk"),
            InterviewAnswer(question: "Who for?", answer: "Board"),
        ])
        #expect(saved.last?.result == "the brief")
    }

    @Test func emptyAndTooLongAnswersAreIgnored() async {
        let backend = ScriptedNext([])
        let flow = InterviewFlow<String>(next: backend.next)
        flow.start(first)

        await flow.answer("   ")
        await flow.answer(String(repeating: "x", count: InterviewFlow<String>.maxAnswerLength + 1))

        #expect(flow.step == .asking(first, number: 1))
        #expect(backend.asked.isEmpty)
    }

    @Test func aFailureKeepsTheBackendsReasonAndCanBeRetried() async {
        let backend = ScriptedNext([.failure(InterviewError(message: "Needs premium")), .success(.question(second))])
        let flow = InterviewFlow<String>(next: backend.next)
        flow.start(first)

        await flow.answer("A talk")
        #expect(flow.step == .failed(message: "Needs premium"))

        await flow.retry()
        #expect(flow.step == .asking(second, number: 2))
        #expect(backend.asked[0] == backend.asked[1], "the same answers again")
    }

    @Test func aSavedInterviewResumesWhereItWas() async {
        let backend = ScriptedNext([.success(.question(second))])
        let flow = InterviewFlow<String>(next: backend.next)

        // Left after an answer, before the AI answered: it asks again.
        await flow.resume(InterviewProgress(answers: [InterviewAnswer(question: "What do you want?", answer: "A talk")]))
        #expect(flow.step == .asking(second, number: 2))

        await flow.resume(InterviewProgress(result: "done"))
        #expect(flow.step == .concluded("done"))
    }

    @Test func theConclusionCanBeEditedAndResetForgetsEverything() async {
        let backend = ScriptedNext([.success(.conclusion("draft"))])
        let flow = InterviewFlow<String>(next: backend.next)
        flow.start(first)
        await flow.answer("A talk")

        flow.updateResult("edited")
        #expect(flow.step == .concluded("edited"))
        #expect(flow.progress.result == "edited")

        flow.reset()
        #expect(flow.step == .idle)
        #expect(flow.progress == InterviewProgress())
    }
}

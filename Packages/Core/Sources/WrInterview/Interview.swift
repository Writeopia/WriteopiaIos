import Foundation
import Observation

// The question logic shared by the AI interviews of the app, like `application/core/ai_interview`
// of the Compose app (`InterviewFlow.kt`): the workspace assistant and the presentation assistant
// are both built on it. Only the first question is the app's own; every later one comes from the
// backend, which ends with a result of its own kind.

/// One question of an interview and what the person answered (`InterviewAnswer` in Kotlin).
public struct InterviewAnswer: Codable, Equatable, Sendable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

/// A question of the interview and its options, the free-text option aside (the screen adds it).
/// A question with no options is answered in words only.
public struct InterviewQuestion: Codable, Equatable, Sendable {
    public let text: String
    public let options: [String]

    public init(text: String, options: [String]) {
        self.text = text
        self.options = options
    }
}

/// What the AI does after an answer: one more question, or the result it concluded with.
public enum InterviewTurn<Result: Equatable>: Equatable {
    case question(InterviewQuestion)
    case conclusion(Result)
}

/// Where an interview is.
public enum InterviewStep<Result: Equatable>: Equatable {
    /// Not started.
    case idle
    /// A question waiting for an answer; `number` counts from 1.
    case asking(InterviewQuestion, number: Int)
    /// The AI is deciding what comes next.
    case thinking
    /// The AI could not answer; `message` is the backend's reason when it gave one.
    case failed(message: String?)
    /// The AI concluded.
    case concluded(Result)
}

/// The interview as it stands: what to keep to resume it later.
public struct InterviewProgress<Result: Equatable>: Equatable {
    public var answers: [InterviewAnswer]
    /// The question waiting for an answer.
    public var pendingQuestion: InterviewQuestion?
    /// What the AI concluded with, once it did.
    public var result: Result?

    public init(answers: [InterviewAnswer] = [], pendingQuestion: InterviewQuestion? = nil, result: Result? = nil) {
        self.answers = answers
        self.pendingQuestion = pendingQuestion
        self.result = result
    }
}

/// The question logic: every answer goes to the AI with the ones before it, and the AI asks the
/// next question or concludes. `onProgress` is told every change, to keep the interview.
@Observable
public final class InterviewFlow<Result: Equatable> {
    /// The longest answer the backends take (MAX_TEXT_LENGTH of both interviews).
    public static var maxAnswerLength: Int { 2000 }

    public private(set) var step: InterviewStep<Result> = .idle
    public private(set) var progress = InterviewProgress<Result>()

    private let maxLength: Int
    private let next: ([InterviewAnswer]) async throws -> InterviewTurn<Result>
    private let onProgress: (InterviewProgress<Result>) -> Void
    /// Bumped whenever the interview is left or begun again, so an answer of the AI that arrives
    /// afterwards is dropped.
    private var generation = 0

    /// `maxLength` is for a screen that checks the answers itself.
    public init(
        maxLength: Int = InterviewFlow.maxAnswerLength,
        next: @escaping ([InterviewAnswer]) async throws -> InterviewTurn<Result>,
        onProgress: @escaping (InterviewProgress<Result>) -> Void = { _ in }
    ) {
        self.maxLength = maxLength
        self.next = next
        self.onProgress = onProgress
    }

    /// Continues `saved`: at its question, at its result, or asking the AI again when it was
    /// left after an answer, before the AI's reply.
    public func resume(_ saved: InterviewProgress<Result>) async {
        generation += 1
        progress = saved
        if let pending = saved.pendingQuestion {
            step = .asking(pending, number: saved.answers.count + 1)
        } else if let result = saved.result {
            step = .concluded(result)
        } else if !saved.answers.isEmpty {
            await askNext()
        } else {
            step = .idle
        }
    }

    /// Begins with `firstQuestion`, the app's own: no wait.
    public func start(_ firstQuestion: InterviewQuestion) {
        guard step == .idle else { return }
        save(InterviewProgress(pendingQuestion: firstQuestion))
        step = .asking(firstQuestion, number: 1)
    }

    /// An option, or the text the person wrote; empty or too long is ignored.
    public func answer(_ text: String) async {
        guard case .asking = step, let question = progress.pendingQuestion else { return }
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, answer.count <= maxLength else { return }

        var updated = progress
        updated.answers.append(InterviewAnswer(question: question.text, answer: answer))
        updated.pendingQuestion = nil
        save(updated)
        await askNext()
    }

    public func retry() async {
        guard case .failed = step else { return }
        await askNext()
    }

    /// Changes what the AI concluded with (the person edited it).
    public func updateResult(_ result: Result) {
        guard case .concluded = step else { return }
        var updated = progress
        updated.result = result
        save(updated)
        step = .concluded(result)
    }

    /// Forgets everything: the interview can start again.
    public func reset() {
        generation += 1
        save(InterviewProgress())
        step = .idle
    }

    /// Stops waiting for the AI, keeping the interview as it is.
    public func cancel() {
        generation += 1
    }

    private func askNext() async {
        generation += 1
        let asked = generation
        step = .thinking

        let turn: InterviewTurn<Result>
        do {
            turn = try await next(progress.answers)
        } catch {
            if asked == generation { step = .failed(message: (error as? InterviewError)?.message) }
            return
        }
        guard asked == generation else { return }

        var updated = progress
        switch turn {
        case let .question(question):
            updated.pendingQuestion = question
            save(updated)
            step = .asking(question, number: updated.answers.count + 1)
        case let .conclusion(result):
            updated.pendingQuestion = nil
            updated.result = result
            save(updated)
            step = .concluded(result)
        }
    }

    private func save(_ updated: InterviewProgress<Result>) {
        progress = updated
        onProgress(updated)
    }
}

/// A reason the backend gave for not answering, shown as it is ("This feature needs a premium
/// account"); any other error shows the screen's own text.
public struct InterviewError: LocalizedError, Equatable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

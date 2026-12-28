import Foundation
import WrAI

extension StructuredGenerating {
    /// Asks, and once more with what was wrong when `read` refuses the answer.
    func ask<Answer>(
        _ system: String,
        _ prompt: String,
        schema: JSONSchema,
        maxTokens: Int,
        read: (_ answer: Data, _ isLastTry: Bool) throws -> Answer
    ) async throws -> Answer {
        func attempt(_ prompt: String, isLastTry: Bool) async throws -> Answer {
            try Task.checkCancellation()
            let answer = try await generate(StructuredRequest(system: system, prompt: prompt, schema: schema, maxTokens: maxTokens))
            try Task.checkCancellation()
            return try read(answer, isLastTry)
        }
        do {
            return try await attempt(prompt, isLastTry: false)
        } catch let error as StructuredAnswerError {
            return try await attempt("\(prompt)\n\nYour last answer was refused: \(error.reason)", isLastTry: true)
        }
    }
}

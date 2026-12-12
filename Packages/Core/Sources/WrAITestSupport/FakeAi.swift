import WrAI
import WrModels

/// An AI that answers what the test tells it, and records what it was asked. Shared by the
/// tests of the features that use AI.
public final class FakeAi: AiStreaming {
    public init() {}

    public var answers: [String] = []
    public var error: Error?
    /// What the judge answers for a free command; nil for an AI without a judge.
    public var intent: AiCommandIntent?
    public private(set) var requests: [(AiCommand, String)] = []
    public private(set) var commandRequests: [AiCommandRequest] = []

    public func stream(_ command: AiCommand, prompt: String) -> AsyncThrowingStream<String, Error> {
        requests.append((command, prompt))
        return answersStream()
    }

    public func commandIntent(_ request: AiCommandRequest) async throws -> AiCommandIntent? { intent }

    public func streamCommand(_ request: AiCommandRequest) -> AsyncThrowingStream<String, Error> {
        commandRequests.append(request)
        return answersStream()
    }

    private func answersStream() -> AsyncThrowingStream<String, Error> {
        let answers = answers
        let error = error
        return AsyncThrowingStream { continuation in
            for answer in answers { continuation.yield(answer) }
            continuation.finish(throwing: error)
        }
    }
}

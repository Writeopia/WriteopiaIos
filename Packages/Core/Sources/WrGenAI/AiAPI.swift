import Foundation
import WrAI
import WrModels
import WrNetwork

public final class AiAPI: AiStreaming {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func usage() async throws -> AiUsage {
        try await client.get("api/ai/usage")
    }

    private struct GenerateBody: Encodable {
        let prompt: String
        let stream: Bool
    }

    private struct Chunk: Decodable {
        let response: String?
        let done: Bool?
        let error: String?
    }

    public func stream(_ command: AiCommand, prompt: String) -> AsyncThrowingStream<String, Error> {
        streamEvents(command.path, body: GenerateBody(prompt: prompt, stream: true))
    }

    /// Asks the backend (Jev) what a free command does with the text. Throws when the backend
    /// could not decide, so the caller falls back to adding the answer.
    public func commandIntent(_ request: AiCommandRequest) async throws -> AiCommandIntent? {
        var body = request
        body.intent = nil
        body.stream = false
        let response: AiCommandIntentResponse = try await client.send(.post, "api/ai/command-intent", body: body)
        guard let intent = response.intent else {
            throw AiStreamError(message: response.error ?? "The AI could not decide what to do")
        }
        return intent
    }

    public func streamCommand(_ request: AiCommandRequest) -> AsyncThrowingStream<String, Error> {
        var body = request
        body.stream = true
        return streamEvents("api/ai/command", body: body)
    }

    /// The Server-Sent Events answer of `path`: each element is the whole answer so far.
    private func streamEvents<Body: Encodable>(_ path: String, body: Body) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let lines = try await client.streamLines(.post, path, body: body)
                    for try await line in lines {
                        // Server-Sent Events: "data: {"response": "...", "done": false}"
                        guard line.hasPrefix("data:") else { continue }
                        let json = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
                        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(json.utf8)) else { continue }

                        if let error = chunk.error, !error.isEmpty {
                            throw AiStreamError(message: error)
                        }
                        if let response = chunk.response {
                            continuation.yield(response)
                        }
                        if chunk.done == true { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private extension AiCommand {
    /// The endpoint of the backend that answers the command.
    var path: String {
        switch self {
        case .prompt: "api/ai/generate"
        case .summary: "api/ai/summary"
        case .actionPoints: "api/ai/action-points"
        case .faq: "api/ai/faq"
        case .tags: "api/ai/tags"
        }
    }
}

import Foundation
import WrAI

/// JSON answers from a model running in Ollama or llmman.
public final class OllamaStructured: StructuredGenerating {
    private let api: OllamaAPI
    private let model: String

    public init(api: OllamaAPI, model: String) {
        self.api = api
        self.model = model
    }

    public func generate(_ request: StructuredRequest) async throws -> Data {
        try await api.chat(model: model, request: request)
    }

    public func prewarm() async {
        try? await api.load(model: model)
    }
}

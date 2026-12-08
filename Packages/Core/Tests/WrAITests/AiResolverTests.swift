import Testing
@testable import WrAI

@Suite struct AiResolverTests {
    private final class FakeAi: AiStreaming {
        func stream(_ command: AiCommand, prompt: String) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish() }
        }
    }

    private let appleIntelligence = FakeAi()
    private let cloud = FakeAi()
    private let ollama = FakeAi()

    private func resolve(
        _ chosen: AiProvider,
        apple: Bool,
        cloud cloudReady: Bool,
        ollama hasOllama: Bool
    ) -> (provider: AiProvider, client: AiStreaming)? {
        AiResolver(
            appleIntelligence: appleIntelligence,
            cloud: cloud,
            ollama: hasOllama ? ollama : nil,
            appleIntelligenceReady: apple,
            cloudReady: cloudReady
        ).resolve(chosen)
    }

    /// The provider that answers for each choice and availability; nil when none can.
    @Test(arguments: [
        // Apple Intelligence falls back to the cloud, never to Ollama.
        (AiProvider.appleIntelligence, true, true, true, AiProvider?.some(.appleIntelligence)),
        (.appleIntelligence, false, true, true, .cloud),
        (.appleIntelligence, false, false, true, nil),
        // The cloud falls back to Apple Intelligence, never to Ollama.
        (.cloud, true, true, true, .cloud),
        (.cloud, true, false, true, .appleIntelligence),
        (.cloud, false, false, true, nil),
        // Ollama falls back to Apple Intelligence, then to the cloud.
        (.ollama, true, true, true, .ollama),
        (.ollama, true, true, false, .appleIntelligence),
        (.ollama, false, true, false, .cloud),
        (.ollama, false, false, false, nil),
    ])
    func picksTheProviderOrItsFallback(
        chosen: AiProvider,
        apple: Bool,
        cloudReady: Bool,
        hasOllama: Bool,
        expected: AiProvider?
    ) {
        let resolved = resolve(chosen, apple: apple, cloud: cloudReady, ollama: hasOllama)

        #expect(resolved?.provider == expected)
    }

    @Test func givesTheClientOfTheProviderThatAnswers() {
        #expect(resolve(.appleIntelligence, apple: true, cloud: true, ollama: true)?.client === appleIntelligence)
        #expect(resolve(.appleIntelligence, apple: false, cloud: true, ollama: true)?.client === cloud)
        #expect(resolve(.ollama, apple: true, cloud: true, ollama: true)?.client === ollama)
    }
}

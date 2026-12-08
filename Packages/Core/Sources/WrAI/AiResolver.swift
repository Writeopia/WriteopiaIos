/// Picks the AI that answers: the provider chosen, or the one it falls back to when that one
/// can't answer right now. Pure, so the choice is tested without a session or a device model.
public struct AiResolver {
    /// Apple Intelligence; used only when `appleIntelligenceReady`.
    public let appleIntelligence: AiStreaming
    /// The Writeopia backend; used only when `cloudReady`.
    public let cloud: AiStreaming
    /// The model served by Ollama or llmman; nil when none is set up.
    public let ollama: AiStreaming?
    /// Whether the on-device model is available on this device.
    public let appleIntelligenceReady: Bool
    /// Whether there is a session and a workspace of the open space.
    public let cloudReady: Bool

    public init(
        appleIntelligence: AiStreaming,
        cloud: AiStreaming,
        ollama: AiStreaming?,
        appleIntelligenceReady: Bool,
        cloudReady: Bool
    ) {
        self.appleIntelligence = appleIntelligence
        self.cloud = cloud
        self.ollama = ollama
        self.appleIntelligenceReady = appleIntelligenceReady
        self.cloudReady = cloudReady
    }

    /// The AI that answers for `chosen`, with the provider it belongs to; nil when none can.
    /// Apple Intelligence and the cloud fall back to each other; Ollama falls back to Apple
    /// Intelligence, then to the cloud.
    public func resolve(_ chosen: AiProvider) -> (provider: AiProvider, client: AiStreaming)? {
        let order: [AiProvider] = switch chosen {
        case .appleIntelligence: [.appleIntelligence, .cloud]
        case .cloud: [.cloud, .appleIntelligence]
        case .ollama: [.ollama, .appleIntelligence, .cloud]
        }
        for provider in order {
            if let client = client(of: provider) { return (provider, client) }
        }
        return nil
    }

    private func client(of provider: AiProvider) -> AiStreaming? {
        switch provider {
        case .appleIntelligence: appleIntelligenceReady ? appleIntelligence : nil
        case .cloud: cloudReady ? cloud : nil
        case .ollama: ollama
        }
    }
}

import Foundation

/// The shape of a JSON answer. The properties of an object keep their order: the model writes them
/// in that order, so what comes first can guide what follows.
public indirect enum JSONSchema: Equatable, Sendable {
    case string
    case integer
    case choice([String])
    case array(of: JSONSchema, count: ClosedRange<Int>)
    case object([Property])

    public struct Property: Equatable, Sendable {
        public let name: String
        public let schema: JSONSchema

        public init(_ name: String, _ schema: JSONSchema) {
            self.name = name
            self.schema = schema
        }
    }

    /// As a JSON Schema document. Written by hand because `JSONEncoder` doesn't keep the order.
    public var json: String {
        switch self {
        case .string:
            return #"{"type":"string"}"#
        case .integer:
            return #"{"type":"integer"}"#
        case .choice(let values):
            return #"{"type":"string","enum":["# + values.map(Self.quoted).joined(separator: ",") + "]}"
        case let .array(item, count):
            return #"{"type":"array","minItems":\#(count.lowerBound),"maxItems":\#(count.upperBound),"items":\#(item.json)}"#
        case .object(let properties):
            let all = properties.map { "\(Self.quoted($0.name)):\($0.schema.json)" }.joined(separator: ",")
            let names = properties.map { Self.quoted($0.name) }.joined(separator: ",")
            return #"{"type":"object","properties":{\#(all)},"required":[\#(names)]}"#
        }
    }

    /// `text` as a JSON string, with its quotes.
    public static func quoted(_ text: String) -> String {
        // Encoding a String can't fail.
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

public struct StructuredRequest: Equatable, Sendable {
    public let system: String
    /// What stays the same between calls goes first, so the model doesn't read it again.
    public let prompt: String
    public let schema: JSONSchema
    public let maxTokens: Int

    public init(system: String, prompt: String, schema: JSONSchema, maxTokens: Int) {
        self.system = system
        self.prompt = prompt
        self.schema = schema
        self.maxTokens = maxTokens
    }
}

/// The model answered, but not with what was asked: worth asking again. Any other error means the
/// model can't be reached or can't run.
public struct StructuredAnswerError: Error, Equatable {
    public let reason: String

    public init(_ reason: String) { self.reason = reason }
}

/// An AI that answers with JSON of a given shape.
public protocol StructuredGenerating: AnyObject {
    func generate(_ request: StructuredRequest) async throws -> Data
    /// Loads the model, for a request that is likely to come.
    func prewarm() async
}

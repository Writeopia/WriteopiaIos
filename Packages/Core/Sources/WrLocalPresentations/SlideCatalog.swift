import Foundation
import WrAI

/// What the bundled framework can draw (`catalog.json`). The prompts and the shapes of the answers
/// are made from it, so a new layout of the framework needs no change here.
public struct SlideCatalog: Decodable, Equatable, Sendable {
    public static let titleKey = "title"

    public struct Layout: Decodable, Equatable, Sendable {
        public enum Position: String, Decodable, Sendable { case first, middle, last }

        public let id: String
        public let use: String
        public let position: Position
        public let image: Bool
        public let fields: [Field]
    }

    public struct Field: Decodable, Equatable, Sendable {
        public struct Part: Decodable, Equatable, Sendable {
            public let key: String
            public let words: Int
            public let maxChars: Int
        }

        public let key: String
        public let words: Int?
        public let maxChars: Int?
        /// The least and the most items, for a field that repeats.
        public let `repeat`: [Int]?
        /// The texts of each item, when it has several.
        public let parts: [Part]?

        var count: ClosedRange<Int>? {
            guard let `repeat`, `repeat`.count == 2, `repeat`[0] <= `repeat`[1] else { return nil }
            return `repeat`[0]...`repeat`[1]
        }
    }

    public struct Theme: Decodable, Equatable, Sendable, Identifiable {
        public let id: String
        public let use: String
    }

    public let format: Int
    public let frameworkVersion: String
    public let layouts: [Layout]
    public let themes: [Theme]
    public let transitions: [String]

    func layouts(at position: Layout.Position) -> [Layout] {
        layouts.filter { $0.position == position }
    }
}

extension SlideCatalog.Layout {
    /// The title comes from the outline; the model writes the rest.
    private var written: [SlideCatalog.Field] { fields.filter { $0.key != SlideCatalog.titleKey } }

    var titleLimit: Int { fields.first { $0.key == SlideCatalog.titleKey }?.maxChars ?? 60 }

    var schema: JSONSchema {
        .object(written.map { field in
            let item: JSONSchema = field.parts.map { parts in
                .object(parts.map { .init($0.name, .string) })
            } ?? .string
            return .init(field.key, field.count.map { .array(of: item, count: $0) } ?? item)
        })
    }

    /// How long each text may be, in words for the model.
    var instructions: String {
        written.map { field in
            let count = field.count.map { "\($0.lowerBound) to \($0.upperBound) items, each " } ?? ""
            let size = field.parts.map { parts in
                parts.map { "\"\($0.name)\" at most \($0.words) words" }.joined(separator: " and ")
            } ?? "at most \(field.words ?? 12) words"
            return "- \"\(field.key)\": \(count)\(size)"
        }.joined(separator: "\n")
    }

    /// The texts in `answer`, keyed as the framework wants them (`point1`, `step2Label`), and what
    /// is wrong with them. Throws when the answer doesn't have the shape of `schema`.
    func fields(from answer: Data) throws -> (fields: [Slide.Field], tooLong: [String]) {
        guard let object = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else {
            throw StructuredAnswerError("The answer was not a JSON object.")
        }
        var fields: [Slide.Field] = []
        var tooLong: [String] = []

        func add(_ value: Any?, key: String, limit: Int?) throws {
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                throw StructuredAnswerError("\"\(key)\" was empty.")
            }
            let limit = limit ?? 90
            if text.count > limit { tooLong.append("\"\(key)\" had \(text.count) characters; at most \(limit) fit.") }
            fields.append(.init(key, text.shortened(to: limit)))
        }
        func addItem(_ value: Any?, _ field: SlideCatalog.Field, key: String) throws {
            guard let parts = field.parts else { return try add(value, key: key, limit: field.maxChars) }
            let item = value as? [String: Any]
            for part in parts { try add(item?[part.name], key: key + part.key, limit: part.maxChars) }
        }

        for field in written {
            guard let count = field.count else {
                try addItem(object[field.key], field, key: field.key)
                continue
            }
            guard let items = object[field.key] as? [Any], items.count >= count.lowerBound else {
                throw StructuredAnswerError("\"\(field.key)\" needs at least \(count.lowerBound) items.")
            }
            for (index, item) in items.prefix(count.upperBound).enumerated() {
                try addItem(item, field, key: "\(field.key)\(index + 1)")
            }
        }
        return (fields, tooLong)
    }
}

private extension SlideCatalog.Field.Part {
    /// The property of the answer: `Label` → `label`.
    var name: String { key.prefix(1).lowercased() + key.dropFirst() }
}

extension String {
    /// At most `limit` characters, ending at a word, with "…" when something was left out.
    func shortened(to limit: Int) -> String {
        guard count > limit else { return self }
        let start = prefix(limit - 1)
        // Languages written without spaces have no word to end at.
        let end = start.lastIndex(where: \.isWhitespace).flatMap {
            start.distance(from: start.startIndex, to: $0) > limit / 2 ? $0 : nil
        } ?? start.endIndex
        return start[..<end].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}

import Foundation
import WrAI

/// What the bundled framework can draw (`catalog.json`). The prompts and the shapes of the answers
/// are made from it, so a new layout of the framework needs no change here.
public struct SlideCatalog: Decodable, Equatable, Sendable {
    public static let titleKey = "title"

    public struct Layout: Decodable, Equatable, Sendable {
        public enum Position: String, Decodable, Sendable, CaseIterable { case first, middle, last }

        public let id: String
        public let use: String
        public let position: Position
        public let image: Bool
        /// Fits any content, so it can replace a layout that repeats or that can't be written.
        public let general: Bool?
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
        /// Must come from the person's own text, or the model would make it up.
        public let fromSource: SourceKind?
        /// The slide works without it.
        public let optional: Bool?
        /// The least and the most items, for a field that repeats.
        public let `repeat`: [Int]?
        /// The texts of each item, when it has several.
        public let parts: [Part]?

        var count: ClosedRange<Int>? {
            guard let `repeat`, `repeat`.count == 2, `repeat`[0] <= `repeat`[1] else { return nil }
            return `repeat`[0]...`repeat`[1]
        }
    }

    public enum SourceKind: String, Decodable, Sendable {
        /// A figure.
        case number
        /// Exact words.
        case words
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

    /// The layouts for a position that `source` has what they need for.
    func layouts(at position: Layout.Position, for source: SourceText) -> [Layout] {
        layouts.filter { layout in
            layout.position == position
                && layout.fields.allSatisfy { $0.optional == true || $0.fromSource.map(source.offers) ?? true }
        }
    }

    /// A layout for any content, other than `others` when there is one.
    func general(besides others: String?...) -> Layout? {
        let general = layouts.filter { $0.general == true && $0.position == .middle }
        return general.first { !others.contains($0.id) } ?? general.first
    }
}

extension SlideCatalog.Layout {
    /// The title comes from the outline; the model writes the rest.
    private var written: [SlideCatalog.Field] { fields.filter { $0.key != SlideCatalog.titleKey } }

    var titleLimit: Int { fields.first { $0.key == SlideCatalog.titleKey }?.maxChars ?? 60 }

    /// How many characters fit in the text with this key (`title`, `point2`, `step1Label`).
    func limit(of key: String) -> Int? {
        for field in fields {
            guard field.count != nil else {
                if field.key == key { return field.maxChars }
                continue
            }
            guard key.hasPrefix(field.key) else { continue }
            let rest = key.dropFirst(field.key.count)
            guard rest.first?.isNumber == true else { continue }
            let part = rest.drop(while: \.isNumber)
            return field.parts.map { parts in parts.first { $0.key == part }?.maxChars } ?? field.maxChars
        }
        return nil
    }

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
            let origin = switch field.fromSource {
            case .number: ", only the figure with its unit or currency sign, copied from the source"
            case .words: field.optional == true
                ? ", copied from the source, or \"none\" when it isn't there" : ", copied from the source word for word"
            case nil: ""
            }
            let size = field.parts.map { parts in
                parts.map { "\"\($0.name)\" at most \($0.words) words" }.joined(separator: " and ")
            } ?? "at most \(field.words ?? 12) words"
            return "- \"\(field.key)\": \(count)\(size)\(origin)"
        }.joined(separator: "\n")
    }

    /// The texts in `answer`, keyed as the framework wants them (`point1`, `step2Label`), and what
    /// is wrong with them. Throws when the answer doesn't have the shape of `schema`.
    func fields(from answer: Data, source: SourceText) throws -> (fields: [Slide.Field], tooLong: [String]) {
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
                if let kind = field.fromSource, !source.has(object[field.key] as? String ?? "", kind) {
                    if field.optional == true { continue }
                    throw StructuredAnswerError("\"\(field.key)\" was not in the source. Copy it from there.")
                }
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

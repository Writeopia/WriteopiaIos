import Foundation
import WrAI
import WrModels
import WrPersistenceCore

/// Writes an index of some documents: a new document with one card per document (a
/// `documentCard` step, which opens it when clicked), like `DocumentsIndexer` of the Compose app.
///
/// The AI groups the documents into sections, writes a short introduction and a short paragraph
/// about each document, shown under its card; the cards are made here, so a document can't be
/// left out nor linked twice. When no AI answers, or its answer can't be read, the index is still
/// written: one card per document, by title.
struct DocumentsIndexer {
    let repository: DocumentsRepository
    let aiClient: AiStreaming?

    enum IndexError: Error, Equatable {
        case noDocuments

        var userMessage: String {
            switch self {
            case .noDocuments: String(localized: "There are no documents to index.")
            }
        }
    }

    /// Indexes the documents right inside `folderId` (not those of its subfolders), writing the
    /// index in that folder.
    func indexFolder(_ folderId: String, folderTitle: String?) async throws -> WrDocument {
        let ids = try await repository.folderContents(folderId: folderId).documents
            .filter { !$0.deleted && $0.parentId == folderId }
            .map(\.id)
        let title = folderTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await index(ids: ids, into: folderId, folderTitle: title?.isEmpty == false ? title : nil)
    }

    /// Indexes the documents of `ids`, writing the index in `parentId`.
    func indexDocuments(_ ids: [String], into parentId: String) async throws -> WrDocument {
        try await index(ids: ids, into: parentId, folderTitle: nil)
    }

    private func index(ids: [String], into parentId: String, folderTitle: String?) async throws -> WrDocument {
        var documents: [WrDocument] = []
        for id in ids {
            if let document = try? await repository.document(id: id), !document.deleted {
                documents.append(document)
            }
        }
        guard !documents.isEmpty else { throw IndexError.noDocuments }

        let entries = documents.map { IndexEntry(document: $0) }
        let plan = await askAi(documents: documents, folderTitle: folderTitle) ?? IndexPlan.plain(entries)
        let fallbackTitle = folderTitle.map { String(localized: "Index: \($0)") } ?? String(localized: "Index")
        let index = IndexDocument.build(plan: plan, entries: entries, fallbackTitle: fallbackTitle, parentId: parentId)

        try Task.checkCancellation()
        try await repository.save(index)
        return index
    }

    /// The AI's grouping of `documents`, or nil when no AI answered something readable. A prompt
    /// too long for the model (the on-device one holds about 4096 tokens) is tried again with
    /// shorter excerpts.
    private func askAi(documents: [WrDocument], folderTitle: String?) async -> IndexPlan? {
        guard let aiClient else { return nil }

        for budget in [IndexEntry.promptBudget, IndexEntry.compactPromptBudget] {
            let length = IndexEntry.excerptLength(count: documents.count, budget: budget)
            let entries = documents.map { IndexEntry(document: $0, excerptLength: length) }
            let prompt = IndexPrompt.build(entries, folderTitle: folderTitle)
            do {
                var answer = ""
                for try await partial in aiClient.stream(.prompt, prompt: prompt) {
                    answer = partial
                }
                if Task.isCancelled { return nil }
                return IndexPlan.parse(answer, count: entries.count)
            } catch {
                if Task.isCancelled { return nil }
                continue
            }
        }
        return nil
    }
}

/// A document to index: what the AI reads of it, and what its card shows.
struct IndexEntry: Equatable {
    let id: String
    let title: String
    let excerpt: String

    static let maxExcerpt = 1_200
    static let minExcerpt = 200
    /// All the excerpts together stay near this size, so a big folder still fits a prompt.
    static let promptBudget = 40_000
    /// The budget of the second try, for a model with a small context like the on-device one.
    static let compactPromptBudget = 3_000

    /// How much of each of `count` documents the AI reads to describe it. The compact budget
    /// goes below the minimum, down to the titles alone.
    static func excerptLength(count: Int, budget: Int = promptBudget) -> Int {
        let share = budget / max(count, 1)
        let floor = budget < promptBudget ? 0 : minExcerpt
        return min(max(share, floor), maxExcerpt)
    }

    init(id: String, title: String, excerpt: String) {
        self.id = id
        self.title = title
        self.excerpt = excerpt
    }

    init(document: WrDocument, excerptLength: Int = IndexEntry.maxExcerpt) {
        let text = document.content
            .sorted { $0.position < $1.position }
            .filter { $0.type.number != StoryType.title.number }
            .compactMap { step -> String? in
                let text = step.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : text
            }
            .joined(separator: " ")
        let title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)

        self.init(
            id: document.id,
            title: title.isEmpty ? String(localized: "Untitled") : title,
            excerpt: String(text.prefix(excerptLength))
        )
    }
}

/// How the index is laid out: its title, an introduction, and the documents of each section.
struct IndexPlan: Equatable {
    /// `documents` are indexes into the list of entries.
    struct Section: Equatable {
        let heading: String?
        let documents: [Int]
    }

    let title: String?
    let intro: String?
    /// The sections in order; a section without heading shows its cards alone.
    let sections: [Section]
    /// What the AI wrote about each document, shown under its card, by index into the entries.
    var descriptions: [Int: String] = [:]

    static let maxTitle = 80
    static let maxHeading = 80
    static let maxIntro = 600
    static let maxDescription = 400

    /// One section with every document, by title: the index written without the AI.
    static func plain(_ entries: [IndexEntry]) -> IndexPlan {
        IndexPlan(
            title: nil,
            intro: nil,
            sections: [Section(heading: nil, documents: entries.indices.sorted { entries[$0].title.lowercased() < entries[$1].title.lowercased() })]
        )
    }

    /// Reads the AI's answer for `count` documents, numbered from 1 in the prompt. Unknown
    /// numbers and repeats are dropped, and the documents the AI forgot go to a last section, so
    /// every document gets exactly one card. Nil when the answer holds no usable JSON.
    static func parse(_ answer: String, count: Int) -> IndexPlan? {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end,
              let data = String(answer[start...end]).data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed])) as? [String: Any]
        else { return nil }

        var placed = Set<Int>()
        var descriptions: [Int: String] = [:]
        var sections: [Section] = []

        for case let section as [String: Any] in (root["sections"] as? [Any]) ?? [] {
            var documents: [Int] = []
            for document in (section["documents"] as? [Any]) ?? [] {
                // A document comes as {"number": 1, "description": "..."}, or as its number alone.
                let described = document as? [String: Any]
                guard let number = Self.number(described?["number"] ?? document) else { continue }
                let index = number - 1
                guard (0..<count).contains(index), placed.insert(index).inserted else { continue }

                if let description = described.flatMap({ Self.text($0["description"], max: maxDescription) }) {
                    descriptions[index] = description
                }
                documents.append(index)
            }
            if !documents.isEmpty {
                sections.append(Section(heading: text(section["heading"], max: maxHeading), documents: documents))
            }
        }

        guard !sections.isEmpty else { return nil }

        let forgotten = (0..<count).filter { !placed.contains($0) }
        if !forgotten.isEmpty {
            sections.append(Section(heading: String(localized: "Other documents"), documents: forgotten))
        }

        return IndexPlan(
            title: text(root["title"], max: maxTitle),
            intro: text(root["intro"], max: maxIntro),
            sections: sections,
            descriptions: descriptions
        )
    }

    /// A text of the answer on one line, without a Markdown heading mark, at most `max` long.
    private static func text(_ value: Any?, max: Int) -> String? {
        guard let string = value as? String else { return nil }
        let line = string
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let unmarked = String(line.drop { $0 == "#" || $0 == " " })
        let result = String(unmarked.prefix(max))
        return result.isEmpty ? nil : result
    }

    // Models write the numbers as numbers or as strings ("3"), both are taken.
    private static func number(_ value: Any?) -> Int? {
        if let string = value as? String { return Int(string.trimmingCharacters(in: .whitespaces)) }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double == double.rounded() ? number.intValue : nil
    }
}

/// The request to the AI: the documents numbered from 1, and the JSON it must answer.
enum IndexPrompt {
    static func build(_ entries: [IndexEntry], folderTitle: String?) -> String {
        var prompt = "You are organizing an index of \(entries.count) documents"
        if let folderTitle { prompt += " from the folder \"\(folderTitle)\"" }
        prompt += ".\n"
        prompt += "Group the documents into sections by topic, at most 8 sections, in a sensible "
            + "reading order. Every document must appear in exactly one section. Give each "
            + "section a short heading. For every document, write a description of one or two "
            + "sentences saying what it is about and what the reader finds in it, taken from "
            + "its content and not only its title. Write a title for the index and an "
            + "introduction of one or two sentences describing what the documents cover "
            + "together. Detect the language of the documents and write the title, the "
            + "headings, the descriptions and the introduction in it.\n"
        prompt += "Answer only with JSON, no other text, in this form: "
            + "{\"title\": \"...\", \"intro\": \"...\", \"sections\": [{\"heading\": \"...\", "
            + "\"documents\": [{\"number\": 1, \"description\": \"...\"}, "
            + "{\"number\": 3, \"description\": \"...\"}]}]}. "
            + "The documents are referred to by their numbers.\n"
        prompt += "\nDocuments:\n"
        for (index, entry) in entries.enumerated() {
            prompt += "\(index + 1). \(entry.title)\n"
            if !entry.excerpt.isEmpty { prompt += "   \(entry.excerpt)\n" }
        }
        return prompt
    }
}

/// Turns an `IndexPlan` into the index document.
enum IndexDocument {
    static func build(
        plan: IndexPlan,
        entries: [IndexEntry],
        fallbackTitle: String,
        parentId: String,
        now: Int64 = Date.nowMillis
    ) -> WrDocument {
        let title = plan.title ?? fallbackTitle
        var steps: [StoryStep] = []

        func add(_ type: StoryType, _ text: String, tags: [TagInfo] = [], link: DocumentLink? = nil) {
            steps.append(
                StoryStep(type: type, text: text, tags: tags, position: Rank.at(steps.count), documentLink: link, lastUpdatedAt: now)
            )
        }

        add(.title, title)
        if let intro = plan.intro { add(.text, intro) }

        for section in plan.sections {
            if let heading = section.heading { add(.text, heading, tags: [TagInfo(tag: "H2")]) }
            for index in section.documents {
                let entry = entries[index]
                add(.documentCard, entry.title, link: DocumentLink(id: entry.id, title: entry.title))
                if let description = plan.descriptions[index] { add(.text, description) }
            }
        }

        return WrDocument(
            id: UUID().uuidString,
            title: title,
            workspaceId: "",
            content: steps,
            createdAt: now,
            lastUpdatedAt: now,
            parentId: parentId
        )
    }
}

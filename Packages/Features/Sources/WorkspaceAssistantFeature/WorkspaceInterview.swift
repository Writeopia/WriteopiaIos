import Foundation

// The messages of `POST /api/ai/workspace-interview/next` and `/workspace`, the same as
// `io.writeopia.app.dto.ai.WorkspaceInterview` of the Compose app. Lists the backend leaves out
// read as empty.

/// One question of the workspace interview and what the person answered.
public struct InterviewAnswer: Codable, Equatable, Sendable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

/// The interview so far, and the person's languages (BCP 47, preferred first) so the AI asks in them.
struct WorkspaceInterviewRequest: Encodable {
    let answers: [InterviewAnswer]
    let languages: [String]
}

/// What the AI does next: one more [question] with its [options] (the app adds the free-text option
/// itself), or, once it knows enough, the [structure] it proposes and a name for it.
public struct WorkspaceInterviewResponse: Codable, Equatable, Sendable {
    public var question: String?
    public var options: [String]
    public var structure: WorkspaceStructure?
    public var workspaceName: String?
    public var error: String?

    public init(
        question: String? = nil,
        options: [String] = [],
        structure: WorkspaceStructure? = nil,
        workspaceName: String? = nil,
        error: String? = nil
    ) {
        self.question = question
        self.options = options
        self.structure = structure
        self.workspaceName = workspaceName
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        question = try container.decodeIfPresent(String.self, forKey: .question)
        options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
        structure = try container.decodeIfPresent(WorkspaceStructure.self, forKey: .structure)
        workspaceName = try container.decodeIfPresent(String.self, forKey: .workspaceName)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }
}

/// The folders and documents of a new workspace, as the AI proposed them. The backend always adds a
/// "Tutorials" folder of its own beside them.
public struct WorkspaceStructure: Codable, Equatable, Sendable {
    public var folders: [FolderTemplate]
    public var documents: [DocumentTemplate]

    public init(folders: [FolderTemplate] = [], documents: [DocumentTemplate] = []) {
        self.folders = folders
        self.documents = documents
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folders = try container.decodeIfPresent([FolderTemplate].self, forKey: .folders) ?? []
        documents = try container.decodeIfPresent([DocumentTemplate].self, forKey: .documents) ?? []
    }
}

/// A folder with the folders and documents inside it.
public struct FolderTemplate: Codable, Equatable, Sendable {
    public var name: String
    public var folders: [FolderTemplate]
    public var documents: [DocumentTemplate]

    public init(_ name: String, folders: [FolderTemplate] = [], documents: [DocumentTemplate] = []) {
        self.name = name
        self.folders = folders
        self.documents = documents
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        folders = try container.decodeIfPresent([FolderTemplate].self, forKey: .folders) ?? []
        documents = try container.decodeIfPresent([DocumentTemplate].self, forKey: .documents) ?? []
    }
}

/// A document to start from (a template): its title and its first lines.
public struct DocumentTemplate: Codable, Equatable, Sendable {
    public var title: String
    public var blocks: [TemplateBlock]

    public init(_ title: String, blocks: [TemplateBlock] = []) {
        self.title = title
        self.blocks = blocks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        blocks = try container.decodeIfPresent([TemplateBlock].self, forKey: .blocks) ?? []
    }
}

/// One line of a template: `type` is `heading`, `text`, `bullet` or `check`.
public struct TemplateBlock: Codable, Equatable, Sendable {
    public var type: String
    public var text: String

    public init(type: String = "text", text: String = "") {
        self.type = type
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? "text"
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

struct CreateWorkspaceFromInterviewRequest: Encodable {
    let name: String
    let structure: WorkspaceStructure
}

struct CreateWorkspaceFromInterviewResponse: Decodable {
    let workspaceId: String?
}

// MARK: - Kept on the device

public enum InterviewStatus: String, Codable, Sendable {
    case inProgress = "IN_PROGRESS"
    case skipped = "SKIPPED"
    case completed = "COMPLETED"
}

/// A question of the interview and its options, the free-text option aside (the screen adds it).
public struct InterviewQuestion: Codable, Equatable, Sendable {
    public let text: String
    public let options: [String]

    public init(text: String, options: [String]) {
        self.text = text
        self.options = options
    }
}

/// The workspace interview as kept on the device: the questions answered so far, the question
/// waiting for an answer, and once the AI concluded, the structure it proposed and the name it
/// suggested.
public struct WorkspaceInterviewState: Codable, Equatable, Sendable {
    public var status: InterviewStatus = .inProgress
    public var answers: [InterviewAnswer] = []
    public var pendingQuestion: InterviewQuestion?
    public var structure: WorkspaceStructure?
    public var workspaceName: String?
    public var updatedAt: Date = .distantPast

    public init(
        status: InterviewStatus = .inProgress,
        answers: [InterviewAnswer] = [],
        pendingQuestion: InterviewQuestion? = nil,
        structure: WorkspaceStructure? = nil,
        workspaceName: String? = nil,
        updatedAt: Date = .distantPast
    ) {
        self.status = status
        self.answers = answers
        self.pendingQuestion = pendingQuestion
        self.structure = structure
        self.workspaceName = workspaceName
        self.updatedAt = updatedAt
    }
}
